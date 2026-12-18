import Foundation
import SwiftData
import OfflineEngineKit
import OSLog

/// Reprocess Minutes: re-runs the minutes passes over a completed meeting's saved transcript, showing drafts as
/// they arrive and putting the saved minutes back if the run does not finish.
extension AnalysisCoordinator {
    public func reprocessMinutes(meetingID: UUID, model: VidurModel) async throws {
        let meeting = try fetchMeeting(meetingID)
        let turns = savedTurns(for: meeting)
        let previousAnalysis = meeting.offlineAnalysisData
        guard meeting.status == .completed, !turns.isEmpty else {
            throw OfflineError.unavailable("A saved transcript is required to reprocess minutes.")
        }
        let modelProfile = try requiredProfiles(model: model, speakersOnly: false)[2]
        guard await models.readiness(modelProfile) == .ready else {
            throw OfflineError.unavailable("Download or repair the Minutes & Vidur model in Settings, then try again.")
        }
        OfflineProcessingGate.begin()
        defer { OfflineProcessingGate.end() }
        let wake = ScreenWakeLock.shared.hold()
        defer { wake.release() }
        MinutesReprocessing.shared.begin(meetingID)
        defer { MinutesReprocessing.shared.end(meetingID) }
        // Drafts replace the saved minutes while the passes run; these are put back if the run does not finish.
        let saved = SavedMinutes(meeting)
        let drafts = ReprocessDrafts(lastWritten: previousAnalysis)
        let started = Date()
        let corrections = Self.unreviewedCorrections(from: previousAnalysis, segments: meeting.orderedTranscriptSegments)
        let result: MeetingAnalysisCheckpoint
        do {
            result = try await reprocessor.reprocessTranscript(
                meetingID: meetingID, turns: turns, meetingDate: meeting.scheduledStartTime ?? meeting.createdAt,
                timezone: meeting.analysisTimezone ?? TimeZone.current.identifier, model: model,
                participants: meeting.namedAttendees.map(\.name), agenda: meeting.agendaText,
                corrections: corrections,
                draftReady: { [weak self] draft, step in
                    await self?.commitReprocessDraft(draft, step: step, meetingID: meetingID, turns: turns,
                                                     drafts: drafts, started: started)
                })
            try Task.checkCancellation()
        } catch {
            restoreMinutes(saved, meetingID: meetingID, drafts: drafts)
            throw error
        }
        let current = try fetchMeeting(meetingID)
        // Only this run's own drafts may have changed the minutes; an edit by the person wins and stops the run.
        guard current.status == .completed, current.offlineAnalysisData == drafts.lastWritten,
              savedTurns(for: current) == turns else {
            throw OfflineError.unavailable("The meeting changed while reprocessing. Open it again to retry.")
        }
        let fields = minutesFields(result, for: current)
        let analysisData = try JSONEncoder().encode(fields.reduced.checkpoint)
        let store = records
        let previousRecord = store.record(for: meetingID)
        var updatedRecord = previousRecord
        if !previousRecord.deciderIDs.isEmpty {
            // Deciders were attached to the decisions saved before the drafts, not to a draft's decisions.
            updatedRecord.remapDeciders(oldDecisions: saved.decisions, newDecisions: fields.decisions)
        }
        let decidersChanged = updatedRecord.deciderIDs != previousRecord.deciderIDs
        try context.save()
        if decidersChanged { try store.update(meetingID) { $0.deciderIDs = updatedRecord.deciderIDs } }
        applyMinutes(overview: fields.overview, points: fields.points, decisions: fields.decisions,
                     analysisData: analysisData, to: current)
        do {
            try context.save()
        } catch {
            context.rollback()
            if decidersChanged { try? store.update(meetingID) { $0.deciderIDs = previousRecord.deciderIDs } }
            restoreMinutes(saved, meetingID: meetingID, drafts: drafts)
            throw error
        }
    }

    /// Shows a reprocess draft in place of the saved minutes. Status and review state stay as they are; a draft
    /// is skipped once the person changed the meeting, so their edit is never overwritten.
    private func commitReprocessDraft(_ draft: MeetingAnalysisCheckpoint, step: MinutesDraftStep, meetingID: UUID,
                                      turns: [AnalysisTurn], drafts: ReprocessDrafts, started: Date) {
        ScreenWakeLock.shared.reassert()
        guard !Task.isCancelled, let meeting = try? fetchMeeting(meetingID), meeting.status == .completed,
              meeting.offlineAnalysisData == drafts.lastWritten, savedTurns(for: meeting) == turns else { return }
        let fields = minutesFields(draft, for: meeting)
        guard let analysisData = try? JSONEncoder().encode(fields.reduced.checkpoint) else { return }
        writeMinutes(overview: fields.overview, points: fields.points, decisions: fields.decisions,
                     analysisData: analysisData, to: meeting)
        context.saveLogged("analysis.reprocessDraft")
        drafts.lastWritten = analysisData
        drafts.wroteAny = true
        Logger(subsystem: AppLog.subsystem, category: "Analysis").notice(
            "Reprocess draft step=\(step.rawValue, privacy: .public) after_ms=\(Int(Date().timeIntervalSince(started) * 1_000), privacy: .public)")
    }

    /// Puts back the minutes saved before a reprocess that did not finish, unless the person changed them since.
    private func restoreMinutes(_ saved: SavedMinutes, meetingID: UUID, drafts: ReprocessDrafts) {
        guard drafts.wroteAny, let meeting = try? fetchMeeting(meetingID),
              meeting.offlineAnalysisData == drafts.lastWritten else { return }
        meeting.offlineAnalysisData = saved.analysisData
        if let summary = meeting.summary, !summary.isDeleted, summary.modelContext != nil {
            if saved.hadSummary {
                summary.executiveSummary = saved.overview
                summary.keyPoints = saved.points
                summary.keyDecisions = saved.decisions
                summary.generatedAt = saved.generatedAt
            } else {
                meeting.summary = nil
                context.delete(summary)
            }
        }
        context.saveLogged("analysis.reprocessRestored")
        drafts.lastWritten = saved.analysisData
        drafts.wroteAny = false
    }

    private func savedTurns(for meeting: Meeting) -> [AnalysisTurn] {
        return meeting.orderedTranscriptSegments.compactMap { segment -> AnalysisTurn? in
            guard !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return AnalysisTurn(id: segment.id.uuidString, text: segment.text, start: segment.startTime,
                end: segment.endTime, speaker: segment.speaker?.recordingVoiceLabel ?? segment.speaker?.name)
        }
    }
}

/// The minutes a meeting had before Reprocess Minutes started writing drafts.
private struct SavedMinutes {
    let hadSummary: Bool
    let overview: String
    let points: [String]
    let decisions: [String]
    let generatedAt: Date
    let analysisData: Data?

    @MainActor
    init(_ meeting: Meeting) {
        let summary = meeting.summary.flatMap { $0.isDeleted ? nil : $0 }
        hadSummary = summary != nil
        overview = summary?.executiveSummary ?? ""
        points = summary?.keyPoints ?? []
        decisions = summary?.keyDecisions ?? []
        generatedAt = summary?.generatedAt ?? Date()
        analysisData = meeting.offlineAnalysisData
    }
}

/// What one reprocess run last wrote, so it can tell its own drafts from the person's edits.
@MainActor
private final class ReprocessDrafts {
    var lastWritten: Data?
    var wroteAny = false

    init(lastWritten: Data?) { self.lastWritten = lastWritten }
}

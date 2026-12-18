import Foundation
import SwiftData
import OfflineEngineKit
import OSLog
import AVFoundation

/// The single production path for preparation, readiness, execution, checkpoint
/// commits, and final SwiftData commits. SwiftData values never leave MainActor.
@MainActor
public final class AnalysisCoordinator {
    private let context: ModelContext
    private let jobs: AnalysisJobStore
    private let pipeline: any AnalysisPipelineRunning
    private let models: OfflineModelStore
    /// Saved people, decisions and shares that minutes commits keep in step.
    private let records: MeetingRecordStore
    /// Re-runs minutes from a saved transcript; not part of `AnalysisPipelineRunning`, so test fakes need not provide it.
    private let reprocessor: MeetingAnalysisPipeline
    /// Remembered voices used to name speakers automatically.
    private let voiceProfiles: VoiceProfileStore
    private let profilesProvider: @Sendable () throws -> [ModelProfile]

    public init(context: ModelContext, jobs: AnalysisJobStore = .shared,
                pipeline: any AnalysisPipelineRunning = MeetingAnalysisPipeline.shared,
                models: OfflineModelStore = .shared,
                records: MeetingRecordStore = .shared,
                reprocessor: MeetingAnalysisPipeline = .shared,
                voiceProfiles: VoiceProfileStore = .shared,
                profilesProvider: @escaping @Sendable () throws -> [ModelProfile] = { try OfflineModelStore.profiles() }) {
        self.context = context
        self.jobs = jobs
        self.pipeline = pipeline
        self.models = models
        self.records = records
        self.reprocessor = reprocessor
        self.voiceProfiles = voiceProfiles
        self.profilesProvider = profilesProvider
    }

    @discardableResult
    public func prepare(meetingID: UUID, languageCode: String?, model: VidurModel,
                        speakersOnly: Bool = false) async throws -> AnalysisJobRecord {
        let meeting = try fetchMeeting(meetingID)
        let profiles = try requiredProfiles(model: model, speakersOnly: speakersOnly)
        guard let audio = meeting.resolvedAudioFileURL, audio.isFileURL,
              FileManager.default.fileExists(atPath: audio.path) else {
            let failure = AnalysisFailure.stable(.sourceUnavailable)
            try await persistPreparationFailure(meeting: meeting, profiles: profiles, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        let audioFile: AVAudioFile
        do { audioFile = try AVAudioFile(forReading: audio) }
        catch {
            let failure = AnalysisFailure.stable(.audioUnreadable)
            try await persistPreparationFailure(meeting: meeting, profiles: profiles, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        guard audioFile.fileFormat.sampleRate > 0, audioFile.length > 0 else {
            let failure = AnalysisFailure.stable(.audioUnreadable)
            try await persistPreparationFailure(meeting: meeting, profiles: profiles, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        let fingerprint: String
        do {
            fingerprint = try sourceFingerprint(audio: audio, meetingDate: meeting.scheduledStartTime ?? meeting.createdAt,
                                                timezone: meeting.analysisTimezone ?? TimeZone.current.identifier,
                                                languageCode: languageCode, profiles: profiles)
        } catch {
            let failure = AnalysisFailure.stable(.audioUnreadable)
            try await persistPreparationFailure(meeting: meeting, profiles: profiles, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        if var existing = try await jobs.get(meetingID), existing.sourceFingerprint == fingerprint,
           existing.checkpointVersion == MeetingAnalysisPipeline.checkpointFormatVersion {
            existing.requiredModels = profiles.map(AnalysisModelRequirement.init)
            return try await jobs.upsert(existing)
        }
        let record = AnalysisJobRecord(meetingID: meetingID, sourceFingerprint: fingerprint,
            checkpointVersion: MeetingAnalysisPipeline.checkpointFormatVersion,
            requiredModels: profiles.map(AnalysisModelRequirement.init))
        meeting.setAudioFileURL(audio)
        meeting.duration = Double(audioFile.length) / audioFile.fileFormat.sampleRate
        meeting.status = .processing
        meeting.analysisPhase = .ready
        if meeting.analysisTimezone == nil { meeting.analysisTimezone = TimeZone.current.identifier }
        try context.save()
        return try await jobs.upsert(record)
    }

    public func snapshot(meetingID: UUID) async throws -> AnalysisJobRecord? {
        try await jobs.get(meetingID)
    }

    public func modelStatus(meetingID: UUID, model: VidurModel,
                            speakersOnly: Bool = false) async throws -> [AnalysisModelStatus] {
        let profiles = try requiredProfiles(model: model, speakersOnly: speakersOnly)
        var result: [AnalysisModelStatus] = []
        for profile in profiles {
            result.append(AnalysisModelStatus(profile: profile, readiness: await models.readiness(profile)))
        }
        return result
    }

    public func markModelsRequired(meetingID: UUID) async throws {
        try await jobs.setState(meetingID, state: .needsModels, stage: .preparing)
    }

    public func downloadAndVerify(meetingID: UUID, model: VidurModel, speakersOnly: Bool = false,
                                  progress: @Sendable @escaping (String, Double) -> Void,
                                  stateChanged: (@MainActor @Sendable (AnalysisJobState) -> Void)? = nil) async throws {
        try await jobs.setState(meetingID, state: .downloading, stage: .preparing)
        stateChanged?(.downloading)
        for status in try await modelStatus(meetingID: meetingID, model: model, speakersOnly: speakersOnly) where status.readiness != .ready {
            switch status.readiness {
            case .corrupt, .incompatible:
                try await models.repair(status.profile) { value in progress(status.profile.id, value) }
            default:
                try await models.install(status.profile) { value in progress(status.profile.id, value) }
            }
        }
        try await jobs.setState(meetingID, state: .verifying, stage: .preparing)
        stateChanged?(.verifying)
        let states = try await modelStatus(meetingID: meetingID, model: model, speakersOnly: speakersOnly)
        if let bad = states.first(where: { $0.readiness != .ready }) {
            let failure = AnalysisFailure.stable(.modelCorrupt, modelName: bad.profile.name)
            try await jobs.setState(meetingID, state: .failed, stage: .preparing, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        try await jobs.setState(meetingID, state: .queued, stage: .preparing)
        stateChanged?(.queued)
    }

    public func enqueue(meetingID: UUID, languageCode: String?, model: VidurModel) async throws {
        let record = try await prepare(meetingID: meetingID, languageCode: languageCode, model: model)
        _ = try await jobs.enqueue(record)
    }

    public func run(meetingID: UUID, languageCode: String?, model: VidurModel,
                    owner: AnalysisExecutionOwner, stopAfterSpeakers: Bool = false,
                    progress: (@MainActor @Sendable (MeetingAnalysisStage) -> Void)? = nil) async throws -> AnalysisJobRecord {
        _ = try await prepare(meetingID: meetingID, languageCode: languageCode, model: model,
                              speakersOnly: stopAfterSpeakers)
        let statuses = try await modelStatus(meetingID: meetingID, model: model, speakersOnly: stopAfterSpeakers)
        if statuses.contains(where: { $0.readiness != .ready }) {
            try await jobs.setState(meetingID, state: .needsModels, stage: .preparing)
            throw AnalysisCoordinatorError.modelsRequired(statuses)
        }
        let lease: AnalysisJobLease
        do { lease = try await jobs.claim(meetingID, owner: owner) }
        catch AnalysisJobStoreError.leaseConflict {
            throw AnalysisCoordinatorError.failed(.stable(.leaseConflict))
        }
        // From here on every exit must release or fail the lease, or the job looks busy until it goes stale.
        let meeting: Meeting
        do { meeting = try fetchMeeting(meetingID) } catch {
            let failure = mapFailure(error)
            try? await jobs.fail(lease, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        guard let audio = meeting.resolvedAudioFileURL else {
            let failure = AnalysisFailure.stable(.sourceUnavailable)
            try? await jobs.fail(lease, failure: failure)
            throw AnalysisCoordinatorError.failed(failure)
        }
        let existing = meeting.transcriptSegments.sorted { $0.startTime < $1.startTime }
        let reviewedTurns: [AnalysisTurn] = existing.contains(where: \.isEdited) ? existing.map {
            AnalysisTurn(id: $0.id.uuidString, text: $0.text, start: $0.startTime,
                         end: $0.endTime, speaker: $0.speaker?.recordingVoiceLabel ?? $0.speaker?.name)
        } : []
        let liveEvidence = meeting.liveCaptionEvidenceData
            .flatMap { try? JSONDecoder().decode([LiveTranscriptSegment].self, from: $0) } ?? []
        let liveCaptionEvidence = liveEvidence.enumerated().map { index, phrase in
            AnalysisTurn(id: "live-caption-\(index)", text: phrase.text,
                         start: phrase.startTime, end: phrase.endTime, speaker: nil)
        }
        let pendingCorrections = reviewedTurns.isEmpty ? nil : Self.unreviewedCorrections(
            from: meeting.offlineAnalysisData, segments: existing)
        do {
            let runStarted = Date()
            OfflineProcessingGate.begin()
            defer { OfflineProcessingGate.end() }
            // A locked screen moves the run to the background, where the model passes are skipped.
            let wake = ScreenWakeLock.shared.hold()
            defer { wake.release() }
            // Drafts carry the same corrections the final commit keeps for an edited transcript.
            let keepsReviewedCorrections = !reviewedTurns.isEmpty
            var result = try await pipeline.run(meetingID: meetingID, audio: audio,
                meetingDate: meeting.scheduledStartTime ?? meeting.createdAt,
                timezone: meeting.analysisTimezone ?? TimeZone.current.identifier,
                languageCode: languageCode, model: model, stopAfterSpeakers: stopAfterSpeakers,
                reviewedTurns: reviewedTurns,
                participants: meeting.namedAttendees.map(\.name),
                agenda: meeting.agendaText, liveCaptionEvidence: liveCaptionEvidence,
                progress: { [weak self] stage in
                    await self?.reached(stage, meetingID: meetingID, lease: lease, progress: progress)
                },
                draftReady: { [weak self] draft, step in
                    var draft = draft
                    if keepsReviewedCorrections { draft.transcriptCorrections = pendingCorrections }
                    await self?.commitDraftMinutes(draft, step: step, meetingID: meetingID, runStarted: runStarted)
                })
            try Task.checkCancellation()
            if !reviewedTurns.isEmpty {
                result.transcriptCorrections = pendingCorrections
            }
            if reviewedTurns.isEmpty {
                // Known voices are named before the transcript is rebuilt, so the names carry through.
                await SpeakerVoiceNaming.apply(result, to: meeting, context: context, store: voiceProfiles, records: records,
                                               pipeline: reprocessor)
                replaceTranscript(of: meeting, with: result.turns)
            }
            let warning = await pipeline.speakerWarning()
            if stopAfterSpeakers {
                if result.transcriptCorrections?.isEmpty == false {
                    meeting.offlineAnalysisData = try JSONEncoder().encode(result.withoutVoiceEmbeddings())
                }
                meeting.analysisPhase = .speakerReview
                try context.save()
                try await jobs.transition(lease, state: .speakerReview, stage: .speakers, warning: warning)
                try await jobs.release(lease)
                return try await requiredSnapshot(meetingID)
            }
            // Voice embeddings stay in the voice store, not in the meeting's saved analysis.
            try commitMinutes(result.withoutVoiceEmbeddings(), to: meeting)
            try context.save()
            let reuse = await pipeline.analysisReuseCounts()
            let fallback = await pipeline.analysisFallbackSummary()
            let transcriptReuse = TranscriptReuseRegistry.shared.summary(for: meetingID)
            let stages = await pipeline.stageTimings()
            let backgrounded = !ComputeEnvironment.gpuAvailable
            Logger(subsystem: AppLog.subsystem, category: "Analysis").notice(
                "Analysis stages \(stages.logDescription, privacy: .public) ended_in_background=\(backgrounded, privacy: .public)")
            Logger(subsystem: AppLog.subsystem, category: "Analysis").notice(
                "Analysis timing total_ms=\(Int(Date().timeIntervalSince(runStarted) * 1_000), privacy: .public) audio_s=\(Int(transcriptReuse?.totalSeconds ?? 0), privacy: .public) transcript_reused_s=\(Int(transcriptReuse?.reusedSeconds ?? 0), privacy: .public) minutes_chunks_reused=\(reuse.reused, privacy: .public) minutes_chunks_analyzed=\(reuse.analyzed, privacy: .public) fallback_chunks=\(fallback.chunks, privacy: .public) fallback_reason=\(fallback.reason ?? "none", privacy: .public)")
            try await jobs.complete(lease, warning: warning)
            return try await requiredSnapshot(meetingID)
        } catch is CancellationError {
            try? await commitTranscriptCheckpoint(meetingID: meetingID)
            meeting.analysisPhase = .paused
            context.saveLogged("analysis.paused")
            try? await jobs.pause(lease)
            throw CancellationError()
        } catch {
            try? await commitTranscriptCheckpoint(meetingID: meetingID)
            let failure = mapFailure(error)
            meeting.analysisPhase = .failed
            context.saveLogged("analysis.failed")
            try? await jobs.fail(lease, failure: failure)
            // OfflineError text is authored by the engine (no transcript content).
            let engineReason = (error as? OfflineError)?.errorDescription ?? String(describing: type(of: error))
            Logger(subsystem: AppLog.subsystem, category: "Analysis")
                .error("Meeting analysis failed with code \(failure.code.rawValue, privacy: .public) reason=\(engineReason, privacy: .public)")
            throw AnalysisCoordinatorError.failed(failure)
        }
    }

    /// Shows the minutes a pass has produced so far. The meeting stays in processing, so a pause or failure
    /// behaves as before and the final commit still decides the agenda and the review state.
    private func commitDraftMinutes(_ draft: MeetingAnalysisCheckpoint, step: MinutesDraftStep, meetingID: UUID,
                                    runStarted: Date) {
        ScreenWakeLock.shared.reassert()
        guard !Task.isCancelled, let meeting = try? fetchMeeting(meetingID),
              meeting.status == .processing else { return }
        let fields = minutesFields(draft.withoutVoiceEmbeddings(), for: meeting)
        guard let analysisData = try? JSONEncoder().encode(fields.reduced.checkpoint) else { return }
        writeMinutes(overview: fields.overview, points: fields.points, decisions: fields.decisions,
                     analysisData: analysisData, to: meeting)
        context.saveLogged("analysis.draftMinutes")
        Logger(subsystem: AppLog.subsystem, category: "Analysis").notice(
            "Draft minutes step=\(step.rawValue, privacy: .public) after_ms=\(Int(Date().timeIntervalSince(runStarted) * 1_000), privacy: .public)")
    }

    private func reached(_ stage: MeetingAnalysisStage, meetingID: UUID, lease: AnalysisJobLease,
                         progress: (@MainActor @Sendable (MeetingAnalysisStage) -> Void)?) async {
        ScreenWakeLock.shared.reassert()
        progress?(stage)
        let mapped: AnalysisStage
        switch stage {
        case .transcription: mapped = .transcription
        case .speakers:
            mapped = .speakers
            try? await commitTranscriptCheckpoint(meetingID: meetingID)
        case .analysis: mapped = .analysis
        case .completed: mapped = .saving
        }
        let warning = stage == .analysis ? await pipeline.speakerWarning() : nil
        try? await jobs.transition(lease, state: .running, stage: mapped, warning: warning)
        if let meeting = try? fetchMeeting(meetingID) {
            meeting.analysisState = stage.rawValue
            context.saveLogged("analysis.stage")
        }
    }

    private func commitTranscriptCheckpoint(meetingID: UUID) async throws {
        guard let checkpoint = await pipeline.savedCheckpoint(meetingID: meetingID), !checkpoint.turns.isEmpty else { return }
        let meeting = try fetchMeeting(meetingID)
        guard !meeting.transcriptSegments.contains(where: \.isEdited) else { return }
        replaceTranscript(of: meeting, with: checkpoint.turns)
        try context.save()
    }

    /// True when the one-time prompt-example repair has not run yet.
    public static var needsPromptExampleRepair: Bool {
        !UserDefaults.standard.bool(forKey: promptExampleRepairKey)
    }
    private static let promptExampleRepairKey = PersistenceKeys.promptExampleRepair

    /// Earlier prompt versions let the model copy an example decision ("The Pune vendor is
    /// engaged") into real minutes. Re-sanitizes each saved chunk result against its own
    /// transcript and refreshes the minutes text of meetings where something was removed.
    ///
    /// Runs at most once: the flag is set before any work, so a failure can never turn into
    /// a crash on every launch. Only stored text changes; no summary object is deleted or
    /// created, and a meeting's review, finalized or shared state is left as it is.
    public func repairPromptExampleLeaks() {
        guard Self.needsPromptExampleRepair else { return }
        UserDefaults.standard.set(true, forKey: Self.promptExampleRepairKey)
        guard let meetings = try? context.fetch(FetchDescriptor<Meeting>()) else { return }
        func itemCount(_ result: LocalAnalysisResult) -> Int {
            result.discussion.count + result.decisions.count + result.tasks.count + result.openIssues.count
        }
        var changedAny = false
        for meeting in meetings where !meeting.isDeleted {
            guard let data = meeting.offlineAnalysisData,
                  var checkpoint = try? JSONDecoder().decode(MeetingAnalysisCheckpoint.self, from: data),
                  checkpoint.stage == .completed else { continue }
            let byID = Dictionary(checkpoint.turns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var changed = false
            for index in checkpoint.analysis.indices {
                var chunk = checkpoint.turns
                if let plan = checkpoint.chunkTurnIDs, index < plan.count {
                    let planned = plan[index].compactMap { byID[$0] }
                    if !planned.isEmpty { chunk = planned }
                }
                let clean = checkpoint.analysis[index].sanitized(against: chunk)
                if itemCount(clean) != itemCount(checkpoint.analysis[index]) {
                    checkpoint.analysis[index] = clean
                    changed = true
                }
            }
            guard changed else { continue }
            let previousDerivedAgenda = PlannedAgenda.derivedAgenda(meeting)
            checkpoint.minutes = nil
            let fields = minutesFields(checkpoint, for: meeting)
            guard let encoded = try? JSONEncoder().encode(fields.reduced.checkpoint) else { continue }
            meeting.offlineAnalysisData = encoded
            if let summary = meeting.summary, !summary.isDeleted, summary.modelContext != nil {
                summary.executiveSummary = fields.overview
                summary.keyPoints = fields.points
                summary.keyDecisions = fields.decisions
            }
            // An agenda the minutes filled in is refreshed; an agenda the person wrote is kept.
            let currentAgenda = PlannedAgenda.normalized(meeting.agendaText ?? "")
            if let previousDerivedAgenda, PlannedAgenda.normalized(previousDerivedAgenda) == currentAgenda,
               !fields.topicAgenda.isEmpty {
                meeting.agendaText = fields.topicAgenda
            }
            changedAny = true
        }
        if changedAny { context.saveLogged("analysis.minutesFields") }
    }

    /// The minutes text derived from a completed checkpoint, shared by the final pass and repairs.
    private static func unreviewedCorrections(from data: Data?, segments: [TranscriptSegment]) -> [TranscriptCorrection]? {
        let edited = segments.filter(\.isEdited)
        let checkpoint = data.flatMap { try? JSONDecoder().decode(MeetingAnalysisCheckpoint.self, from: $0) }
        return checkpoint?.transcriptCorrections?.filter { correction in
                !edited.contains {
                    abs($0.startTime - correction.start) < 0.01 && abs($0.endTime - correction.end) < 0.01
                }
            }
    }

    private func minutesFields(_ result: MeetingAnalysisCheckpoint, for meeting: Meeting)
        -> (reduced: ReducedMeetingAnalysis, overview: String, points: [String], decisions: [String], topicAgenda: String) {
        let speakerNames = MeetingSpeakerNames(meeting: meeting, store: records).assignedLabels
        let zone = TimeZone(identifier: meeting.analysisTimezone ?? "") ?? TimeZone.current
        let reduced = MeetingAnalysisReducer.reduce(result, participants: meeting.namedAttendees.map(\.name),
                                                    speakerNames: speakerNames,
                                                    meetingDate: meeting.scheduledStartTime ?? meeting.createdAt,
                                                    timeZone: zone)
        let minutes = reduced.minutes
        var pointSource: [String] = []
        for topic in minutes.topics { pointSource.append(contentsOf: topic.discussion) }
        let structuredEvidence = minutes.topics.flatMap(\.evidence)
        pointSource.append(contentsOf: reduced.discussion.filter { point in
            !point.evidence.contains { item in
                structuredEvidence.contains { $0.turnID == item.turnID && $0.quote == item.quote }
            }
        }.map(\.text))
        var decisionSource = minutes.resolutions.map(\.text)
        if decisionSource.isEmpty { decisionSource = reduced.decisions.map(\.text) }
        let overview = minutes.topics.isEmpty || minutes.executiveSummary.isEmpty
            ? reduced.executiveSummary : minutes.executiveSummary
        let topicAgenda = minutes.topics.isEmpty ? reduced.agendaTopics.joined(separator: "\n") : minutes.agendaText
        return (reduced, overview, uniqueTexts(pointSource), uniqueTexts(decisionSource), topicAgenda)
    }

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

    private func commitMinutes(_ result: MeetingAnalysisCheckpoint, to meeting: Meeting) throws {
        // Names the user gave attendees let the reducer attach an owner to requests
        // ("Parth, can you ...") and to first-person promises. Generic labels never count.
        // Topic bullets are rephrased English; a model discussion point never replaces them.
        let fields = minutesFields(result, for: meeting)
        let analysisData = try JSONEncoder().encode(fields.reduced.checkpoint)
        applyMinutes(overview: fields.overview, points: fields.points, decisions: fields.decisions,
                     analysisData: analysisData, to: meeting)
        // An empty or placeholder agenda is filled with the topics heard in the meeting; the user can edit it later.
        let currentAgenda = (meeting.agendaText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let topicAgenda = fields.topicAgenda
        let seriesMeetings = meeting.seriesID == nil ? [] : ((try? context.fetch(FetchDescriptor<Meeting>())) ?? [])
        let copiedAgenda = PlannedAgenda.isCopiedFromSeries(meeting, among: seriesMeetings)
        if !topicAgenda.isEmpty, currentAgenda.isEmpty || isPlaceholderAgenda(currentAgenda) || copiedAgenda {
            meeting.agendaText = topicAgenda
        } else if copiedAgenda {
            meeting.agendaText = nil
        }
    }

    private func applyMinutes(overview: String, points: [String], decisions: [String],
                              analysisData: Data, to meeting: Meeting) {
        writeMinutes(overview: overview, points: points, decisions: decisions, analysisData: analysisData, to: meeting)
        meeting.status = .completed
        meeting.analysisPhase = .completed
        meeting.minutesNeedFinalization = true
    }

    /// Writes the minutes text and analysis without changing the meeting's status; drafts stop here.
    private func writeMinutes(overview: String, points: [String], decisions: [String],
                              analysisData: Data, to meeting: Meeting) {
        // The existing summary is updated in place. Deleting it and attaching a new one in
        // the same change tripped a SwiftData assertion on launch-time repairs.
        if let summary = meeting.summary, !summary.isDeleted, summary.modelContext != nil {
            summary.executiveSummary = overview
            summary.keyPoints = points
            summary.keyDecisions = decisions
            summary.generatedAt = Date()
        } else {
            meeting.summary = Summary(executiveSummary: overview,
                keyPoints: points, keyDecisions: decisions, meeting: meeting)
        }
        // Tasks stay review suggestions (never auto-accepted); owner and context are preassigned in the checkpoint.
        // Suggested attendees live in `minutes.suggestedAttendees` and are never added automatically.
        meeting.offlineAnalysisData = analysisData
    }

    /// True when the agenda is one of the built-in template agendas the user never edited.
    private func isPlaceholderAgenda(_ agenda: String) -> Bool {
        let key = normalizedAgendaKey(agenda)
        for template in MeetingTemplateType.allCases where normalizedAgendaKey(template.defaultAgenda) == key {
            return true
        }
        return false
    }

    private func normalizedAgendaKey(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private func replaceTranscript(of meeting: Meeting, with turns: [AnalysisTurn]) {
        // Voice naming lives in MeetingRecordStore; the editor maps each diarization
        // label back to the person it was assigned to instead of recreating "Speaker N".
        MeetingPeopleEditor.replaceTranscript(of: meeting, with: turns, context: context,
                                              store: records)
    }

    private func fetchMeeting(_ id: UUID) throws -> Meeting {
        var descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let meeting = try context.fetch(descriptor).first else { throw MeetingError.meetingNotFound }
        return meeting
    }

    private func requiredProfiles(model: VidurModel, speakersOnly: Bool) throws -> [ModelProfile] {
        let profiles = try profilesProvider()
        return try ["whisper-large", "diarization", model.rawValue]
            .prefix(speakersOnly ? 2 : 3).map { id in
                guard let profile = profiles.first(where: { $0.id == id }) else {
                    throw AnalysisCoordinatorError.failed(.stable(.modelAbsent))
                }
                return profile
            }
    }

    private func persistPreparationFailure(meeting: Meeting, profiles: [ModelProfile],
                                           failure: AnalysisFailure) async throws {
        var record = AnalysisJobRecord(meetingID: meeting.id, sourceFingerprint: "unavailable",
            checkpointVersion: MeetingAnalysisPipeline.checkpointFormatVersion,
            state: .failed, requiredModels: profiles.map(AnalysisModelRequirement.init))
        record.failure = failure
        meeting.analysisPhase = .failed
        try context.save()
        _ = try await jobs.upsert(record)
    }

    private func sourceFingerprint(audio: URL, meetingDate: Date, timezone: String,
                                   languageCode: String?, profiles: [ModelProfile]) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: audio.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? -1
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let source = "\(size)|\(modified)|\(meetingDate.timeIntervalSinceReferenceDate)|\(timezone)|\(languageCode ?? "auto")|\(profiles.map { "\($0.id):\($0.revision)" }.joined(separator: ","))|\(MeetingAnalysisPipeline.checkpointFormatVersion)"
        return Data(source.utf8).sha256Hex
    }

    private func requiredSnapshot(_ meetingID: UUID) async throws -> AnalysisJobRecord {
        guard let snapshot = try await jobs.get(meetingID) else { throw AnalysisJobStoreError.missingJob }
        return snapshot
    }

    private func mapFailure(_ error: Error) -> AnalysisFailure {
        if let coordinator = error as? AnalysisCoordinatorError,
           case .failed(let failure) = coordinator { return failure }
        if let storeError = error as? AnalysisJobStoreError {
            switch storeError {
            case .corrupt: return .stable(.jobStoreCorrupt)
            case .leaseConflict: return .stable(.leaseConflict)
            // The run lost its claim or its job record; a retry starts cleanly from the checkpoint.
            case .leaseLost, .missingJob: return .stable(.processingFailed)
            }
        }
        if (error as? MeetingError) == .meetingNotFound { return .stable(.sourceUnavailable) }
        // Typed engine errors only: matching message text would break silently when wording changes.
        if let offline = error as? OfflineError {
            switch offline {
            case .memoryBudget, .tooWarm: return .stable(.resourceConstrained)
            case .noSpeech: return .stable(.noSpeech)
            case .checkpointInvalid: return .stable(.checkpointCorrupt)
            case .unavailable: return .stable(.processingFailed)
            }
        }
        return .stable(.processingFailed)
    }

    private func uniqueTexts(_ texts: [String]) -> [String] {
        var seen = Set<String>()
        return texts.filter { seen.insert($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted }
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

/// The part of `AnalysisCoordinator` that the processing screen drives. Tests substitute a fake runner,
/// so Debug and Release builds run the same view-model path.
@MainActor
public protocol MeetingAnalysisRunning: AnyObject {
    func run(meetingID: UUID, languageCode: String?, model: VidurModel, owner: AnalysisExecutionOwner,
             stopAfterSpeakers: Bool,
             progress: (@MainActor @Sendable (MeetingAnalysisStage) -> Void)?) async throws -> AnalysisJobRecord
    func snapshot(meetingID: UUID) async throws -> AnalysisJobRecord?
}

extension AnalysisCoordinator: MeetingAnalysisRunning {}

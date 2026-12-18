import Foundation
import OfflineEngineKit

/// A model profile paired with whether it is installed and usable on this device.
public struct AnalysisModelStatus: Sendable, Equatable, Identifiable {
    public var id: String { profile.id }
    public let profile: ModelProfile
    public let readiness: ModelReadiness
}

/// The on-device analysis pipeline as `AnalysisCoordinator` sees it, so tests can swap in a fake.
public protocol AnalysisPipelineRunning: Sendable {
    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
             model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
             progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint
    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
             model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
             participants: [String], agenda: String?,
             progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint
    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
             model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
             participants: [String], agenda: String?, liveCaptionEvidence: [AnalysisTurn],
             progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint
    /// Like the run above, and also hands over the checkpoint after each minutes pass so a draft can be shown.
    func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
             model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
             participants: [String], agenda: String?, liveCaptionEvidence: [AnalysisTurn],
             progress: @Sendable (MeetingAnalysisStage) async -> Void,
             draftReady: @Sendable (MeetingAnalysisCheckpoint, MinutesDraftStep) async -> Void)
        async throws -> MeetingAnalysisCheckpoint
    func savedCheckpoint(meetingID: UUID) async -> MeetingAnalysisCheckpoint?
    func speakerWarning() async -> String?
    func analysisReuseCounts() async -> (reused: Int, analyzed: Int)
    func analysisFallbackSummary() async -> (chunks: Int, reason: String?)
    func stageTimings() async -> AnalysisStageTimings
}

extension AnalysisPipelineRunning {
    public func stageTimings() async -> AnalysisStageTimings { AnalysisStageTimings() }
    public func analysisReuseCounts() async -> (reused: Int, analyzed: Int) { (0, 0) }
    public func analysisFallbackSummary() async -> (chunks: Int, reason: String?) { (0, nil) }

    /// Conformers without draft minutes run as before; the minutes then appear once, at the end.
    public func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
                    model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
                    participants: [String], agenda: String?, liveCaptionEvidence: [AnalysisTurn],
                    progress: @Sendable (MeetingAnalysisStage) async -> Void,
                    draftReady: @Sendable (MeetingAnalysisCheckpoint, MinutesDraftStep) async -> Void)
        async throws -> MeetingAnalysisCheckpoint {
        try await run(meetingID: meetingID, audio: audio, meetingDate: meetingDate, timezone: timezone,
                      languageCode: languageCode, model: model, stopAfterSpeakers: stopAfterSpeakers,
                      reviewedTurns: reviewedTurns, participants: participants, agenda: agenda,
                      liveCaptionEvidence: liveCaptionEvidence, progress: progress)
    }

    public func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
                    model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
                    participants: [String], agenda: String?, liveCaptionEvidence: [AnalysisTurn],
                    progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint {
        try await run(meetingID: meetingID, audio: audio, meetingDate: meetingDate, timezone: timezone,
                      languageCode: languageCode, model: model, stopAfterSpeakers: stopAfterSpeakers,
                      reviewedTurns: reviewedTurns, participants: participants, agenda: agenda, progress: progress)
    }

    /// Conformers that predate participant/agenda context still work; the
    /// extra context only improves owner resolution in the real pipeline.
    public func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
                    model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
                    participants: [String], agenda: String?,
                    progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint {
        try await run(meetingID: meetingID, audio: audio, meetingDate: meetingDate, timezone: timezone,
                      languageCode: languageCode, model: model, stopAfterSpeakers: stopAfterSpeakers,
                      reviewedTurns: reviewedTurns, progress: progress)
    }
}

extension MeetingAnalysisPipeline: AnalysisPipelineRunning {
    public func run(meetingID: UUID, audio: URL, meetingDate: Date, timezone: String, languageCode: String?,
                    model: VidurModel, stopAfterSpeakers: Bool, reviewedTurns: [AnalysisTurn],
                    progress: @Sendable (MeetingAnalysisStage) async -> Void) async throws -> MeetingAnalysisCheckpoint {
        try await run(meetingID: meetingID, audio: audio, meetingDate: meetingDate, timezone: timezone,
                      languageCode: languageCode, model: model, stopAfterSpeakers: stopAfterSpeakers,
                      reviewedTurns: reviewedTurns, participants: [], agenda: nil, progress: progress)
    }
    public func speakerWarning() async -> String? { lastSpeakerWarning }
    public func stageTimings() async -> AnalysisStageTimings { lastStageTimings }
    public func analysisReuseCounts() async -> (reused: Int, analyzed: Int) { lastAnalysisReuse }
    public func analysisFallbackSummary() async -> (chunks: Int, reason: String?) {
        (lastAnalysisFallbackChunks, lastAnalysisFallbackReason)
    }
}

/// Errors from `AnalysisCoordinator`: a stable failure, or models that must be downloaded or repaired first.
public enum AnalysisCoordinatorError: LocalizedError {
    case failed(AnalysisFailure)
    case modelsRequired([AnalysisModelStatus])

    public var errorDescription: String? {
        switch self {
        case .failed(let failure): return failure.message
        case .modelsRequired: return String(localized: "Required on-device models must be downloaded or repaired before processing can continue.")
        }
    }
}

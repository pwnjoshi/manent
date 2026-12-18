import Foundation

/// Domain lifecycle derived from the existing Meeting graph and review sidecar.
public enum MeetingLifecycleState: String, Codable, CaseIterable, Sendable {
    case scheduled
    case readyToRecord
    case recording
    case saved
    case needsModels
    case queued
    case processing
    case failed
    case speakerReview
    case draftReview
    case finalized
}

/// Canonical screen for a meeting UUID. Several processing states intentionally
/// share one screen, which renders the exact persisted sub-state.
public enum MeetingDestination: String, Codable, Sendable, Equatable {
    case plan
    case captureSetup
    case recording
    case processing
    case reviewChecklist
    case finalMinutes
}

/// The meeting facts the lifecycle resolver needs, copied out so the rule can be tested without SwiftData.
public struct MeetingLifecycleInput: Sendable, Equatable {
    public var status: MeetingStatus
    public var scheduledStartTime: Date?
    public var hasAudio: Bool
    public var hasTranscript: Bool
    public var hasSummary: Bool
    public var hasTypedNotesSource: Bool
    public var analysisState: String?
    public var minutesNeedFinalization: Bool?
    public var currentFingerprint: String?
    public var finalizedFingerprint: String?
    public var now: Date

    public init(status: MeetingStatus, scheduledStartTime: Date? = nil, hasAudio: Bool = false,
                hasTranscript: Bool = false, hasSummary: Bool = false, hasTypedNotesSource: Bool = false,
                analysisState: String? = nil, minutesNeedFinalization: Bool? = nil,
                currentFingerprint: String? = nil, finalizedFingerprint: String? = nil, now: Date = Date()) {
        self.status = status
        self.scheduledStartTime = scheduledStartTime
        self.hasAudio = hasAudio
        self.hasTranscript = hasTranscript
        self.hasSummary = hasSummary
        self.hasTypedNotesSource = hasTypedNotesSource
        self.analysisState = analysisState
        self.minutesNeedFinalization = minutesNeedFinalization
        self.currentFingerprint = currentFingerprint
        self.finalizedFingerprint = finalizedFingerprint
        self.now = now
    }
}

/// A meeting's lifecycle state and the screen to open; `isLegacyFinalized` marks minutes finalized before review tracking.
public struct MeetingLifecycleResolution: Sendable, Equatable {
    public let state: MeetingLifecycleState
    public let destination: MeetingDestination
    public let isLegacyFinalized: Bool

    public init(state: MeetingLifecycleState, destination: MeetingDestination, isLegacyFinalized: Bool = false) {
        self.state = state
        self.destination = destination
        self.isLegacyFinalized = isLegacyFinalized
    }
}

/// Works out a meeting's lifecycle state and destination screen from its status, analysis state and review record.
public enum MeetingLifecycleResolver {
    /// Pure resolver. It performs no persistence, navigation, or service lookup.
    public static func resolve(_ input: MeetingLifecycleInput) -> MeetingLifecycleResolution {
        if input.status == .scheduled {
            if let start = input.scheduledStartTime, start > input.now {
                return MeetingLifecycleResolution(state: .scheduled, destination: .plan)
            }
            return MeetingLifecycleResolution(state: .readyToRecord, destination: .captureSetup)
        }
        if input.status == .recording {
            return MeetingLifecycleResolution(state: .recording, destination: .recording)
        }

        switch MeetingAnalysisPhase(storedValue: input.analysisState) {
        case .needsModels, .modelsRequired, .downloading, .verifying:
            return MeetingLifecycleResolution(state: .needsModels, destination: .processing)
        case .queued, .ready:
            return MeetingLifecycleResolution(state: .queued, destination: .processing)
        case .failed, .paused:
            return MeetingLifecycleResolution(state: .failed, destination: .processing)
        case .speakerReview:
            return MeetingLifecycleResolution(state: .speakerReview, destination: .processing)
        case .preparing, .transcription, .speakers, .analysis, .saving, .processing:
            return MeetingLifecycleResolution(state: .processing, destination: .processing)
        case .completed, nil:
            break
        }

        let hasReviewableDocument = input.hasSummary && (input.hasTranscript || input.hasTypedNotesSource)
        if hasReviewableDocument {
            if let finalized = input.finalizedFingerprint {
                let isCurrent = input.currentFingerprint == finalized
                return MeetingLifecycleResolution(
                    state: isCurrent ? .finalized : .draftReview,
                    destination: isCurrent ? .finalMinutes : .reviewChecklist
                )
            }
            if input.minutesNeedFinalization == true {
                return MeetingLifecycleResolution(state: .draftReview, destination: .reviewChecklist)
            }
            // Completed records from versions before ReviewStateStore were final.
            return MeetingLifecycleResolution(state: .finalized, destination: .finalMinutes, isLegacyFinalized: true)
        }

        if input.status == .processing || input.hasAudio || input.hasTranscript {
            return MeetingLifecycleResolution(state: .saved, destination: .processing)
        }
        return MeetingLifecycleResolution(state: .draftReview, destination: .reviewChecklist)
    }

    @MainActor
    public static func resolve(meeting: Meeting, reviewState: ReviewStateRecord?, now: Date = Date(),
                               records: MeetingRecordStore = .shared) -> MeetingLifecycleResolution {
        let content = MinutesReviewContentSnapshot.make(from: meeting, records: records)
        return resolve(MeetingLifecycleInput(
            status: meeting.status,
            scheduledStartTime: meeting.scheduledStartTime,
            hasAudio: meeting.resolvedAudioFileURL != nil,
            hasTranscript: !meeting.transcriptSegments.isEmpty,
            hasSummary: meeting.summary != nil,
            hasTypedNotesSource: content.source == .typedNotes,
            analysisState: meeting.analysisState,
            minutesNeedFinalization: meeting.minutesNeedFinalization,
            currentFingerprint: content.fingerprint,
            finalizedFingerprint: reviewState?.finalizationFingerprint,
            now: now
        ))
    }

    @MainActor
    public static func reviewDisplayStatus(meeting: Meeting, reviewState: ReviewStateRecord?,
                                           records: MeetingRecordStore = .shared) -> String? {
        let resolution = resolve(meeting: meeting, reviewState: reviewState, records: records)
        guard resolution.state == .draftReview || resolution.state == .finalized else { return nil }
        if resolution.state == .finalized { return "Finalized" }
        let content = MinutesReviewContentSnapshot.make(from: meeting, records: records)
        let acknowledgements = reviewState?.acknowledgements(validFor: content.fingerprint) ?? []
        let checklist = MinutesReviewChecklist.evaluate(
            content: content,
            acknowledgements: acknowledgements
        )
        return checklist.canFinalize ? "Ready to finalize" : "Draft"
    }
}

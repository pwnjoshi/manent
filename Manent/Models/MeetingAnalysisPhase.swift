import Foundation

/// Where offline analysis of a meeting stands. `Meeting.analysisState` stores the raw value, and existing
/// installs already hold these strings, so a raw value must never change.
public enum MeetingAnalysisPhase: String, CaseIterable, Sendable {
    /// Recorded and waiting to be processed.
    case ready
    case queued
    case preparing
    case transcription
    case speakers
    /// Voices were detected and wait for the person to name them.
    case speakerReview
    case analysis
    case saving
    case processing
    case completed
    case paused
    case failed
    /// Older values from model downloads; the lifecycle still routes them to the processing screen.
    case needsModels, modelsRequired, downloading, verifying

    /// Reads a stored value, ignoring case and surrounding spaces; nil when empty or unknown.
    public init?(storedValue: String?) {
        guard let value = storedValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let phase = Self.allCases.first(where: { $0.rawValue.lowercased() == value }) else { return nil }
        self = phase
    }
}

extension Meeting {
    /// Typed view of `analysisState`; nil when it is unset or holds a value this version does not know.
    public var analysisPhase: MeetingAnalysisPhase? {
        get { MeetingAnalysisPhase(storedValue: analysisState) }
        set { analysisState = newValue?.rawValue }
    }
}

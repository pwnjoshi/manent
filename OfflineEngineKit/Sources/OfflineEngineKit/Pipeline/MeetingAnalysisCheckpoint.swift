import Foundation

public enum VidurModel: String, CaseIterable, Sendable {
    /// The only analysis and answer model. The 4B option was retired: the app stays on one
    /// 1.7B download and gets its accuracy from the deterministic rules around it.
    case fast = "qwen-1.7b"

    public static let preferenceKey = "Manent.vidurModel"
    /// Model downloads the app no longer offers. `OfflineModelStore` deletes their files once.
    public static let retiredModelIDs = ["qwen-4b"]

    public static var selected: Self {
        migrateSavedSelection()
        return .fast
    }

    /// A saved selection of a retired model (the old 4B) becomes the 1.7B model.
    public static func migrateSavedSelection(defaults: UserDefaults = .standard) {
        if let saved = defaults.string(forKey: preferenceKey), saved != Self.fast.rawValue {
            defaults.set(Self.fast.rawValue, forKey: preferenceKey)
        }
    }

    public var title: String {
        switch self {
        case .fast: return "Qwen3 1.7B \u{00B7} 1.28 GB"
        }
    }
}

public enum MeetingAnalysisStage: String, Codable, Sendable {
    case transcription, speakers, analysis, completed
}

/// A point inside the minutes stage after which the checkpoint gives better minutes than before. The app shows a
/// draft at each one, so minutes appear soon after the transcript and improve in place. Never stored.
public enum MinutesDraftStep: String, Sendable, CaseIterable {
    /// Transcript and speakers are ready; only the transcript rules have run.
    case transcript
    /// Every chunk has its model analysis.
    case chunks
    /// The task-finding pass finished.
    case tasks
    /// The discussion pass finished.
    case discussion
    /// The overview and summary passes finished; the final commit follows.
    case summary
}

public struct TranscriptCorrection: Codable, Sendable {
    public let original: String
    public let alternative: String
    public let replacement: String?
    public let start: Double
    public let end: Double
    public var contextFavorsAlternative: Bool? = nil
}

public struct MeetingAnalysisCheckpoint: Codable, Sendable {
    public let sourceSignature: String
    public var stage: MeetingAnalysisStage
    public var turns: [AnalysisTurn]
    public var speakers: [SpeakerSpan]
    public var analysis: [LocalAnalysisResult]
    public var analyzedChunks: Int
    public var chunkTurnIDs: [[String]]? = nil
    /// Document-grade minutes (topics, resolutions, contextual actions, suggested attendees).
    /// Written by the reducer; absent in checkpoints saved by older versions.
    public var minutes: MinutesContent? = nil
    public var transcriptCorrections: [TranscriptCorrection]? = nil
    /// Discussion facts the overview pass picked, in reading order.
    public var rankedOverviewFacts: [SupportedPoint]? = nil
    /// The overview pass's copy edit of each picked fact, parallel to `rankedOverviewFacts`. An empty line, or one
    /// the reducer cannot verify, leaves the fact's own wording.
    public var draftedOverviewLines: [String]? = nil
    /// The summary pass's paragraph, written from the checked facts. The reducer checks it against the facts again on
    /// every reduce and uses it only when its opening sentence holds; nil keeps the deterministic overview.
    public var writtenSummary: String? = nil
    /// The discussion pass's points, each citing whole transcript turns. Stored unchecked; the reducer checks them on
    /// every reduce (MinutesDiscussionWriter.verified) and lists the ones that hold first in Discussion.
    public var writtenDiscussion: [SupportedPoint]? = nil
    /// Tasks from the two model steps (find task lines, then choose each owner from a fixed name list).
    /// nil when the steps did not run (older checkpoints, or the model could not answer); the reducer then
    /// uses the per-chunk model tasks and the transcript rules instead.
    var taskFindings: [TaskFinding]? = nil
    /// L2-normalised voice embedding per speaker label, from the diarization clustering. Used only to
    /// recognise known voices on this device. Absent in checkpoints saved by older versions.
    public var speakerEmbeddings: [String: [Float]]? = nil
    /// Revision of the diarization model that produced `speakerEmbeddings`. Embeddings from different
    /// revisions are not comparable.
    public var speakerEmbeddingModel: String? = nil
    /// English renderings of Hindi turns, read only by the per-chunk minutes model and the overview pass. `turns`
    /// keeps the spoken words, and task finding and the reducer read those. Nil until the translation stage has
    /// run; absent in checkpoints saved by older versions.
    var translations: [TurnTranslation]? = nil
    /// Hindi turns whose translation was missing or failed validation. The minutes model reads their Hindi text.
    public var untranslatedTurnIDs: [String]? = nil

    func excludingUnresolvedCaptions(from turns: [AnalysisTurn]) -> [AnalysisTurn] {
        let unresolved = (transcriptCorrections ?? []).filter { $0.replacement == nil }
        return turns.map { turn in
            guard unresolved.contains(where: {
                $0.start == turn.start && $0.end == turn.end && $0.original.contains(turn.text)
            }) else { return turn }
            return AnalysisTurn(id: turn.id, text: "", start: turn.start, end: turn.end, speaker: turn.speaker)
        }
    }

    public init(sourceSignature: String, stage: MeetingAnalysisStage, turns: [AnalysisTurn],
                speakers: [SpeakerSpan], analysis: [LocalAnalysisResult], analyzedChunks: Int,
                chunkTurnIDs: [[String]]? = nil, minutes: MinutesContent? = nil,
                speakerEmbeddings: [String: [Float]]? = nil, speakerEmbeddingModel: String? = nil) {
        self.sourceSignature = sourceSignature
        self.stage = stage
        self.turns = turns
        self.speakers = speakers
        self.analysis = analysis
        self.analyzedChunks = analyzedChunks
        self.chunkTurnIDs = chunkTurnIDs
        self.minutes = minutes
        self.speakerEmbeddings = speakerEmbeddings
        self.speakerEmbeddingModel = speakerEmbeddingModel
    }
}

/// A local ASR checkpoint produced from a sealed recording window. It contains
/// only text and timing in the protected app container; audio remains in the
/// recording chunk directory. Speaker identity is deliberately finalized over
/// the complete meeting, where cross-window voice clustering is reliable.
struct PreparedRecordingChunk: Codable, Sendable {
    let sequence: Int
    let contentStartTime: TimeInterval
    let endTime: TimeInterval
    let turns: [AnalysisTurn]
    var decodeVersion: String? = nil
}

import Foundation
import OfflineEngineKit

// MARK: - Value types (Sendable snapshots so no SwiftData object crosses an actor boundary)

/// One transcript turn or typed note that Vidur can search: text, start and end time, and speaker.
public struct VidurSourceTurn: Sendable, Equatable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval
    public let speaker: String?

    public init(text: String, start: TimeInterval, end: TimeInterval, speaker: String?) {
        self.text = text
        self.start = start
        self.end = end
        self.speaker = speaker
    }
}

/// A meeting's searchable turns, copied out of SwiftData so answering can run off the main actor.
public struct VidurSourceMeeting: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let title: String
    public let date: Date
    public let turns: [VidurSourceTurn]

    public init(id: UUID, title: String, date: Date, turns: [VidurSourceTurn]) {
        self.id = id
        self.title = title
        self.date = date
        self.turns = turns
    }

    @MainActor
    public static func make(from meeting: Meeting) -> VidurSourceMeeting {
        var turns = meeting.orderedTranscriptSegments.compactMap { segment -> VidurSourceTurn? in
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return VidurSourceTurn(text: text, start: segment.startTime, end: segment.endTime,
                                   speaker: segment.speaker == nil ? nil : segment.speakerDisplayName)
        }
        // Typed notes are searchable too, so a question can be answered when audio was not transcribed.
        let notes = meeting.notes.compactMap { note -> VidurSourceTurn? in
            let text = note.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return VidurSourceTurn(text: text, start: note.timestamp, end: note.timestamp, speaker: "Note")
        }
        if !notes.isEmpty {
            turns = (turns + notes).enumerated().sorted {
                $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset
            }.map(\.element)
        }
        return VidurSourceMeeting(id: meeting.id, title: meeting.title, date: meeting.createdAt, turns: turns)
    }
}

/// A quote from a saved transcript that backs an answer.
public struct VidurCitation: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let meetingID: UUID?
    public let meetingTitle: String
    public let timestamp: TimeInterval
    public let quote: String
    public let speaker: String?
    /// "Decision", "Action", "Summary" and so on when the source is a minutes item. Nil for a transcript quote.
    public let sourceLabel: String?
    /// False for minutes items that carry no moment in the recording.
    public let hasTimestamp: Bool

    public init(id: UUID = UUID(), meetingID: UUID?, meetingTitle: String, timestamp: TimeInterval,
                quote: String, speaker: String? = nil, sourceLabel: String? = nil, hasTimestamp: Bool = true) {
        self.id = id
        self.meetingID = meetingID
        self.meetingTitle = meetingTitle
        self.timestamp = timestamp
        self.quote = quote
        self.speaker = speaker
        self.sourceLabel = sourceLabel
        self.hasTimestamp = hasTimestamp
    }

    public var timecode: String { VidurTimecode.string(timestamp) }
}

/// Formats a recording offset as the clock time shown next to a citation.
public enum VidurTimecode {
    public static func string(_ time: TimeInterval) -> String { Formatters.clock(time) }
}

/// How an answer was produced, or why there is none.
public enum VidurAnswerKind: Sendable, Equatable {
    /// Produced by the on-device model and validated against transcript quotes.
    case generated
    /// No model answer. Only transcript lines that match the question words are quoted.
    case extractive
    /// The model ran and found nothing in the searched transcripts.
    case notFound
    /// The local model is not downloaded and nothing matched by keyword.
    case unavailable
    /// The model run failed (memory, battery conditions, invalid output).
    case failed
}

/// A finished Vidur answer: text, cited sources, people, related tasks and follow-up questions.
public struct VidurAnswer: Sendable, Equatable {
    public let text: String
    public let citations: [VidurCitation]
    public let kind: VidurAnswerKind
    /// Truthful status line shown with the answer (for example the model route hint).
    public let notice: String?
    /// People the answer is about, shown as avatars under the sources.
    public let people: [String]
    /// Tasks behind the answer, shown as "Related actions".
    public let relatedTasks: [VidurQuickTask]
    /// Questions worth asking next. Filled when nothing was found.
    public let suggestions: [String]

    public init(text: String, citations: [VidurCitation] = [], kind: VidurAnswerKind, notice: String? = nil,
                people: [String] = [], relatedTasks: [VidurQuickTask] = [], suggestions: [String] = []) {
        self.text = text
        self.citations = citations
        self.kind = kind
        self.notice = notice
        self.people = people
        self.relatedTasks = relatedTasks
        self.suggestions = suggestions
    }

    /// The same answer with a different status line.
    public func withNotice(_ notice: String?) -> VidurAnswer {
        VidurAnswer(text: text, citations: citations, kind: kind, notice: notice, people: people,
                    relatedTasks: relatedTasks, suggestions: suggestions)
    }

    /// An answer written by Vidur's instant tiers (saved minutes, tasks and transcripts).
    public init(quick: VidurQuickAnswer) {
        let citations = quick.sources.map {
            VidurCitation(meetingID: $0.meetingID, meetingTitle: $0.meetingTitle, timestamp: $0.timestamp ?? 0,
                          quote: $0.quote, speaker: $0.speaker, sourceLabel: $0.label, hasTimestamp: $0.timestamp != nil)
        }
        self.init(text: quick.text, citations: citations, kind: quick.confidence == .notFound ? .notFound : .extractive,
                  notice: nil, people: quick.people, relatedTasks: quick.tasks, suggestions: quick.suggestions)
    }

    /// Whether this answer is worth saving to Vidur history.
    public var isRecordable: Bool {
        switch kind {
        case .generated, .extractive, .notFound: return true
        case .unavailable, .failed: return false
        }
    }
}

// MARK: - Model availability

/// Whether Vidur's downloaded model can write answers, and the limits the tiered answer service applies.
public enum VidurAnswerService {
    public static let unavailableHint = "Download a model in Settings \u{2192} Vidur."
    public static let maximumQuestionBytes = 300

    /// True when the selected Vidur model has been downloaded and verified on this iPhone.
    public static func isModelInstalled(models: OfflineModelStore = .shared) async -> Bool {
        let identifier = VidurModel.selected.rawValue
        guard let profiles = try? OfflineModelStore.profiles(),
              let profile = profiles.first(where: { $0.id == identifier }) else { return false }
        return await models.isInstalled(profile)
    }
}

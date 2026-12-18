import Foundation
import OfflineEngineKit

// MARK: - Snippet

/// One numbered piece of meeting text that Vidur may show to the model and cite as a source.
public struct VidurContextSnippet: Sendable, Equatable {
    /// Where the snippet came from: a minutes item, a transcript turn or a typed note.
    public enum Kind: String, Sendable, Equatable {
        case summary, agenda, attendance, decision, action, openIssue, discussion, transcript, note

        public var isMinutes: Bool { self != .transcript && self != .note }

        /// Heading of a source row for minutes items.
        public var sourceLabel: String? {
            switch self {
            case .summary: return "Summary"
            case .agenda: return "Agenda"
            case .attendance: return "Attendees"
            case .decision: return "Decision"
            case .action: return "Action"
            case .openIssue: return "Open issue"
            case .discussion: return "Discussion"
            case .transcript: return nil
            case .note: return "Note"
            }
        }
    }

    public let kind: Kind
    /// Exactly what the model reads after the snippet number.
    public let text: String
    /// Text used for ranking. It leaves out timecodes so digits do not match by accident.
    public let searchText: String
    public let meetingID: UUID?
    public let meetingTitle: String
    public let timestamp: TimeInterval?
    /// The wording shown in a source row: a transcript turn or the minutes item.
    public let quote: String
    public let speaker: String?
    public let isPinned: Bool
    /// Position in `sources` for transcript turns and notes, used to add neighbouring turns.
    public let meetingIndex: Int?
    public let turnIndex: Int?

    public init(kind: Kind, text: String, searchText: String? = nil, meetingID: UUID?, meetingTitle: String,
                timestamp: TimeInterval? = nil, quote: String? = nil, speaker: String? = nil, isPinned: Bool = false,
                meetingIndex: Int? = nil, turnIndex: Int? = nil) {
        self.kind = kind
        self.text = text
        self.searchText = searchText ?? text
        self.meetingID = meetingID
        self.meetingTitle = meetingTitle
        self.timestamp = timestamp
        self.quote = quote ?? text
        self.speaker = speaker
        self.isPinned = isPinned
        self.meetingIndex = meetingIndex
        self.turnIndex = turnIndex
    }

    func pinned(_ value: Bool) -> VidurContextSnippet {
        VidurContextSnippet(kind: kind, text: text, searchText: searchText, meetingID: meetingID,
                            meetingTitle: meetingTitle, timestamp: timestamp, quote: quote, speaker: speaker,
                            isPinned: value, meetingIndex: meetingIndex, turnIndex: turnIndex)
    }
}

// MARK: - Building snippets from minutes, transcript and notes

/// Turns meeting minutes, transcript turns and notes into numbered `VidurContextSnippet`s.
public enum VidurSnippetBuilder {
    static let maximumMinutesCharacters = 420

    /// "S1", "s2", "speaker_3" become "Speaker 1" etc. Real names pass through.
    public static func displayName(_ raw: String?) -> String {
        guard let name = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return "Unknown speaker" }
        let lowered = name.lowercased()
        var digits = ""
        if lowered.hasPrefix("speaker") { digits = String(lowered.dropFirst(7)).filter(\.isNumber) }
        else if lowered.hasPrefix("s"), lowered.dropFirst().allSatisfy(\.isNumber), lowered.count > 1 { digits = String(lowered.dropFirst()) }
        return digits.isEmpty ? name : "Speaker \(digits)"
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "\u{2026}" : flat
    }

    private static let mediumDateFormatter = dateFormatter(.medium)
    private static let longDateFormatter = dateFormatter(.long)

    private static func dateFormatter(_ style: DateFormatter.Style) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.dateStyle = style
        formatter.timeStyle = .none
        return formatter
    }

    static func dateText(_ date: Date, style: DateFormatter.Style = .medium) -> String {
        switch style {
        case .medium: return mediumDateFormatter.string(from: date)
        case .long: return longDateFormatter.string(from: date)
        default: return dateFormatter(style).string(from: date)
        }
    }

    /// Everything the saved minutes say about one meeting, one snippet per item.
    public static func minutes(_ facts: VidurMeetingFacts, tagged: Bool) -> [VidurContextSnippet] {
        let tag = tagged ? "[\(facts.title), \(dateText(facts.date))] " : ""
        var output: [VidurContextSnippet] = []
        func add(_ kind: VidurContextSnippet.Kind, _ body: String, timestamp: TimeInterval? = nil,
                 quote: String? = nil, speaker: String? = nil, pinned: Bool = false, limit: Int = VidurSnippetBuilder.maximumMinutesCharacters) {
            let trimmed = clip(body, limit)
            guard !trimmed.isEmpty else { return }
            output.append(VidurContextSnippet(
                kind: kind, text: tag + trimmed, searchText: trimmed, meetingID: facts.meetingID,
                meetingTitle: facts.title, timestamp: timestamp, quote: quote ?? trimmed, speaker: speaker,
                isPinned: pinned))
        }

        var header = "Meeting \"\(facts.title)\" on \(dateText(facts.date, style: .long))"
        if facts.duration > 0 { header += " (\(VidurStructuredAnswerer.durationText(facts.duration)))" }
        let summary = facts.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        add(.summary, "Summary: " + header + ". " + summary, pinned: true, limit: 640)

        if !facts.agenda.isEmpty { add(.agenda, "Agenda: " + facts.agenda.joined(separator: "; ")) }
        if !facts.attendees.isEmpty || !facts.absent.isEmpty {
            var text = facts.attendanceRecorded ? "Attendees present: " : "Participants (attendance not confirmed): "
            text += facts.attendees.isEmpty ? "none" : facts.attendees.joined(separator: ", ")
            text += "."
            if !facts.absent.isEmpty { text += " Absent: " + facts.absent.joined(separator: ", ") + "." }
            add(.attendance, text)
        }
        for decision in facts.decisions {
            var text = "Decision: " + decision.text
            if let speaker = decision.speaker, !speaker.isEmpty { text += " (decided by \(displayName(speaker)))" }
            if let stamp = decision.timestamp { text += " [\(VidurTimecode.string(stamp))]" }
            add(.decision, text, timestamp: decision.timestamp, quote: decision.text, speaker: decision.speaker)
        }
        for task in facts.tasks {
            var parts = ["Action: " + task.title]
            if let owner = task.owner, !owner.isEmpty { parts.append("owner: \(owner)") } else { parts.append("owner: not set") }
            if let date = task.dueDate { parts.append("due: \(dateText(date))") }
            else if let text = task.dueText, !text.isEmpty { parts.append("due: \(text)") }
            else { parts.append("due: not set") }
            parts.append(task.isCompleted ? "status: done" : "status: open")
            parts.append(task.isSuggestion ? "suggested by Vidur, not yet accepted" : "accepted")
            add(.action, parts.joined(separator: " | "), timestamp: task.timestamp, quote: task.title)
        }
        for issue in facts.openIssues {
            add(.openIssue, "Open issue: " + issue.text, timestamp: issue.timestamp, quote: issue.text, speaker: issue.speaker)
        }
        for line in facts.discussion where line != facts.summary {
            add(.discussion, "Discussion: " + line)
        }
        return output
    }

    /// Every transcript turn and typed note of one meeting, with the speaker's display name.
    public static func transcript(_ source: VidurSourceMeeting, meetingIndex: Int, tagged: Bool) -> [VidurContextSnippet] {
        let tag = tagged ? "[\(source.title), \(dateText(source.date))] " : ""
        var output: [VidurContextSnippet] = []
        output.reserveCapacity(source.turns.count)
        for (turnIndex, turn) in source.turns.enumerated() {
            let isNote = turn.speaker == "Note"
            let name = isNote ? "Note" : displayName(turn.speaker)
            let stamp = VidurTimecode.string(turn.start)
            let body = clip(turn.text, VidurGroundedRetriever.maximumTurnCharacters)
            output.append(VidurContextSnippet(
                kind: isNote ? .note : .transcript, text: "\(tag)\(name) [\(stamp)]: \(body)",
                searchText: isNote ? body : "\(name) \(body)", meetingID: source.id, meetingTitle: source.title,
                timestamp: turn.start, quote: turn.text, speaker: isNote ? nil : turn.speaker,
                meetingIndex: meetingIndex, turnIndex: turnIndex))
        }
        return output
    }

    /// Minutes first, then transcript and notes, for every meeting in scope.
    public static func corpus(sources: [VidurSourceMeeting], facts: [VidurMeetingFacts]) -> [VidurContextSnippet] {
        let tagged = max(sources.count, facts.count) > 1
        var output: [VidurContextSnippet] = []
        var seenFacts = Set<UUID>()
        for item in facts where seenFacts.insert(item.meetingID).inserted {
            output += minutes(item, tagged: tagged)
        }
        for (index, source) in sources.enumerated() {
            output += transcript(source, meetingIndex: index, tagged: tagged)
        }
        return output
    }
}

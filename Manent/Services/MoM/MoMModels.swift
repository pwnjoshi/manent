import Foundation

// MARK: - Topics

/// Outcome of an agenda topic: resolved, deferred or still open, with its label in the minutes.
enum MoMOutcomeKind: String, Codable, CaseIterable, Sendable {
    case resolved
    case deferred
    case open

    var label: String {
        switch self {
        case .resolved: return "RESOLVED THAT"
        case .deferred: return "DEFERRED"
        case .open: return "OPEN"
        }
    }
}

/// One agenda topic of the Minutes of Meeting.
struct MoMTopic: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var discussion: [String]
    var outcomeKind: MoMOutcomeKind
    var outcomeText: String
    var speaker: String?
    /// Seconds from the start of the recording; nil when the engine gave no evidence time.
    var timestamp: Double?

    init(id: String, title: String, discussion: [String] = [], outcomeKind: MoMOutcomeKind = .open,
         outcomeText: String = "", speaker: String? = nil, timestamp: Double? = nil) {
        self.id = id
        self.title = title
        self.discussion = discussion
        self.outcomeKind = outcomeKind
        self.outcomeText = outcomeText
        self.speaker = speaker
        self.timestamp = timestamp
    }

    /// "S1" or "Speaker 2": never shown to the reader as a name.
    static func isGenericSpeakerLabel(_ value: String) -> Bool {
        let lowered = value.lowercased().replacingOccurrences(of: " ", with: "")
        for prefix in ["speaker", "s"] where lowered.hasPrefix(prefix) {
            let rest = lowered.dropFirst(prefix.count)
            if !rest.isEmpty && rest.allSatisfy(\.isNumber) { return true }
        }
        return false
    }

    var hasOutcome: Bool { !outcomeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// "Maya · 12:10", or nil when there is no evidence time.
    var sourceChipText: String? {
        guard let timestamp else { return nil }
        let clock = Formatters.timecode(timestamp, padMinutes: false)
        var name = speaker?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if MoMTopic.isGenericSpeakerLabel(name) { name = "" }
        return name.isEmpty ? clock : "\(MeetingRecordFormatting.firstName(name)) \u{00B7} \(clock)"
    }
}

/// A person the engine heard mentioned who is not a participant, with an optional quote as evidence.
struct MoMSuggestedAttendee: Equatable, Identifiable, Sendable {
    var name: String
    var evidence: String?
    var id: String { name.lowercased() }
}

/// Next-meeting date and/or note the engine picked up, used when the user has not set one.
struct MoMNextMeetingHint: Equatable, Sendable {
    var date: Date?
    var note: String?
}

/// Optional fields the offline engine may add to `Meeting.offlineAnalysisData`.
/// Read with JSONSerialization so a missing or differently shaped field never fails decoding.
struct MoMEngineFields: Equatable, Sendable {
    var topics: [MoMTopic] = []
    var suggestedAttendees: [MoMSuggestedAttendee] = []
    var nextMeeting: MoMNextMeetingHint?

    static let empty = MoMEngineFields()

    static func parse(_ data: Data?) -> MoMEngineFields {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else { return .empty }
        var containers: [[String: Any]] = [root]
        // The engine stores the formal minutes under "minutes" in the checkpoint.
        if let minutes = root["minutes"] as? [String: Any] { containers.insert(minutes, at: 0) }
        if let chunks = root["analysis"] as? [Any] {
            for chunk in chunks { if let dictionary = chunk as? [String: Any] { containers.append(dictionary) } }
        }
        var result = MoMEngineFields()
        var seenTopics = Set<String>()
        var seenNames = Set<String>()
        for container in containers {
            if let raw = container["topics"] as? [Any] {
                for item in raw {
                    guard let entry = item as? [String: Any],
                          let topic = parseTopic(entry, index: result.topics.count) else { continue }
                        if seenTopics.insert(topic.title.lowercased()).inserted { result.topics.append(topic) }
                }
            }
            if let raw = container["suggestedAttendees"] as? [Any] {
                for item in raw {
                    var name: String?
                    var evidence: String?
                    if let text = item as? String { name = text }
                    else if let entry = item as? [String: Any] {
                        name = entry["name"] as? String
                        evidence = entry["evidence"] as? String
                        if evidence == nil, let quotes = entry["evidence"] as? [[String: Any]] {
                            evidence = quotes.first?["quote"] as? String
                        }
                    }
                    let cleaned = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleaned.isEmpty { continue }
                    if seenNames.insert(cleaned.lowercased()).inserted {
                        result.suggestedAttendees.append(MoMSuggestedAttendee(name: cleaned, evidence: evidence))
                    }
                }
            }
            if result.nextMeeting == nil, let value = container["nextMeeting"] {
                result.nextMeeting = parseNextMeeting(value)
            }
        }
        return result
    }

    private static func parseTopic(_ entry: [String: Any], index: Int) -> MoMTopic? {
        let title = (entry["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        var discussion: [String] = []
        if let list = entry["discussion"] as? [Any] {
            discussion = list.compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let single = entry["discussion"] as? String {
            let cleaned = single.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { discussion = [cleaned] }
        }
        var kind = MoMOutcomeKind.open
        var text = ""
        if let outcome = entry["outcome"] as? [String: Any] {
            if let raw = (outcome["kind"] as? String)?.lowercased(), let parsed = MoMOutcomeKind(rawValue: raw) { kind = parsed }
            text = (outcome["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let outcome = entry["outcome"] as? String {
            text = outcome.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return MoMTopic(
            id: "engine-\(index)",
            title: title,
            discussion: discussion,
            outcomeKind: kind,
            outcomeText: text,
            speaker: entry["speaker"] as? String,
            timestamp: seconds(from: entry["timestamp"])
        )
    }

    static func seconds(from value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        guard let text = value as? String else { return nil }
        let parts = text.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty, parts.count == text.split(separator: ":").count else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func parseNextMeeting(_ value: Any) -> MoMNextMeetingHint? {
        if let text = value as? String {
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : MoMNextMeetingHint(date: nil, note: cleaned)
        }
        guard let entry = value as? [String: Any] else { return nil }
        var date: Date?
        for key in ["isoDate", "date", "start", "when"] {
            if let text = entry[key] as? String {
                date = ISO8601DateFormatter().date(from: text) ?? Self.dayFormatter.date(from: text)
            } else if let number = entry[key] as? NSNumber {
                date = Date(timeIntervalSince1970: number.doubleValue)
            }
            if date != nil { break }
        }
        var note: String?
        for key in ["text", "note", "title"] {
            if let text = entry[key] as? String, !text.isEmpty { note = text; break }
        }
        if date == nil && note == nil { return nil }
        return MoMNextMeetingHint(date: date, note: note)
    }
}

// MARK: - Topic fallback

/// Picks the agenda topics for the minutes from user edits, engine output or older minutes content.
enum MoMTopicResolver {
    /// User edits win, then engine topics. Without either, the topics are built from the existing
    /// discussion, decisions and open issues so older minutes still render as a document.
    static func resolve(edited: [MoMTopic]?, engine: [MoMTopic], discussion: [String],
                        decisions: [String], openIssues: [String]) -> [MoMTopic] {
        if let edited { return edited }
        if !engine.isEmpty { return engine }
        var topics: [MoMTopic] = []
        if !discussion.isEmpty {
            topics.append(MoMTopic(id: "fallback-discussion", title: "Discussion", discussion: discussion))
        }
        for (index, text) in decisions.enumerated() {
            topics.append(MoMTopic(id: "fallback-decision-\(index)", title: "Decision \(index + 1)",
                                   outcomeKind: .resolved, outcomeText: text))
        }
        for (index, text) in openIssues.enumerated() {
            topics.append(MoMTopic(id: "fallback-open-\(index)", title: "Open issue \(index + 1)",
                                   outcomeKind: .open, outcomeText: text))
        }
        return topics
    }
}

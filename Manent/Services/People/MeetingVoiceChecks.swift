import Foundation

/// Checks that catch lines credited to the wrong person, and a name to suggest for a voice.
///
/// A meeting's voices are named by people (Name Speakers, People) or by voice memory, and either can put an existing
/// name on a new voice, which merges the two people's lines. The conversation gives that away: someone is addressed by
/// name ("Iris, where are you with it?") and the reply is credited to someone else. Nothing changes on its own; the People
/// screen shows the reply and the person decides which lines to move.
@MainActor
enum MeetingVoiceChecks {
    /// Lines that answered someone addressed by a different name: "Iris, where are you with it?" followed by lines credited to
    /// Omar. Those lines are probably Iris's, merged into Omar's when a voice was named.
    struct AnsweredByOther: Identifiable, Hashable {
        /// The name that was addressed ("Iris").
        let addressedName: String
        /// The person the reply is credited to now.
        let answeredByID: UUID
        let answeredByName: String
        /// The reply: that person's lines straight after the question, in order.
        let segmentIDs: [UUID]
        var id: String { addressedName.lowercased() + "|" + answeredByID.uuidString }
    }

    /// One transcript line as the reply check reads it.
    struct Line: Equatable {
        let speakerID: UUID?
        let speakerName: String?
        let text: String
    }

    /// The most lines one reply can cover.
    static let maxReplyLines = 12

    /// Replies credited to someone other than the person addressed. The addressed name must come up in at least two
    /// lines of the meeting, so a misheard name in one question ("What about you, Anya?") is not offered. A name that
    /// already belongs to someone who speaks in the meeting is left out: that person answered for themselves elsewhere.
    static func answeredByOther(lines: [Line], speakingNames: Set<String>) -> [(name: String, speakerID: UUID,
                                                                             speakerName: String, indices: [Int])] {
        var found: [(name: String, speakerID: UUID, speakerName: String, indices: [Int])] = []
        var seen = Set<String>()
        for index in lines.indices.dropLast() {
            guard let name = vocative(in: lines[index].text) else { continue }
            let next = lines[index + 1]
            guard let speakerID = next.speakerID, let speakerName = next.speakerName,
                  next.speakerID != lines[index].speakerID,
                  firstName(speakerName) != firstName(name),
                  !speakingNames.contains(firstName(name)),
                  mentions(of: name, in: lines) >= 2,
                  seen.insert(firstName(name) + "|" + speakerID.uuidString).inserted else { continue }
            var indices: [Int] = []
            var cursor = index + 1
            while cursor < lines.count, lines[cursor].speakerID == speakerID, indices.count < maxReplyLines {
                indices.append(cursor)
                cursor += 1
            }
            found.append((name, speakerID, speakerName, indices))
        }
        return found
    }

    /// The reply check on a meeting's transcript.
    static func answeredByOther(in meeting: Meeting) -> [AnsweredByOther] {
        let segments = meeting.orderedTranscriptSegments
        let lines = segments.map { Line(speakerID: $0.speaker?.id, speakerName: $0.speaker?.name, text: $0.text) }
        let speaking = Set(meeting.namedAttendees.filter { person in
            segments.contains { $0.speaker?.id == person.id }
        }.map { firstName($0.name) })
        return answeredByOther(lines: lines, speakingNames: speaking).map { item in
            AnsweredByOther(addressedName: item.name, answeredByID: item.speakerID, answeredByName: item.speakerName,
                            segmentIDs: item.indices.map { segments[$0].id })
        }
    }

    private static func mentions(of name: String, in lines: [Line]) -> Int {
        let pattern = #"(?i)\b"# + NSRegularExpression.escapedPattern(for: name) + #"\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        return lines.filter { line in
            regex.firstMatch(in: line.text, range: NSRange(line.text.startIndex..., in: line.text)) != nil
        }.count
    }

    /// The name someone used to address the speaker right before this voice spoke, when it is not the name the voice
    /// already has. Lines are (voice key, text) in transcript order; `voiceKey` is the key of this voice.
    static func addressedName(voiceKey: String, lines: [(voice: String?, text: String)], currentName: String?) -> String? {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for index in lines.indices.dropFirst() where lines[index].voice == voiceKey {
            let before = lines[index - 1]
            guard before.voice != voiceKey, let name = vocative(in: before.text) else { continue }
            if let currentName, firstName(currentName) == firstName(name) { continue }
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        return order.max { (counts[$0] ?? 0) < (counts[$1] ?? 0) }
    }

    /// Words that start a line with a comma but are not names.
    private static let notNames: Set<String> = [
        "okay", "ok", "so", "yes", "yeah", "no", "well", "also", "now", "then", "right", "sure", "sir", "madam", "maam",
        "and", "but", "basically", "actually", "however", "great", "thanks", "sorry", "hello", "hi", "first", "next"
    ]

    /// "Iris, where are you with it?" / "What about you, Iris?" / "And Omar, you continue" -> the name.
    static func vocative(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"^(?:(?i:and|so|okay|ok)[,\s]+)?(\p{Lu}[\p{L}'\-]{1,24}),\s"#,
            #"(?i:how about you|what about you|and you),?\s+(\p{Lu}[\p{L}'\-]{1,24})\s*[?.!]?$"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                  let range = Range(match.range(at: 1), in: trimmed) else { continue }
            let name = String(trimmed[range])
            if !notNames.contains(name.lowercased()) { return name }
        }
        return nil
    }

    /// The suggestion for one voice in a meeting: who was addressed right before it spoke.
    static func suggestedName(for row: MeetingVoiceRow, in meeting: Meeting) -> String? {
        let mine = Set(row.segmentIDs)
        let segments = meeting.orderedTranscriptSegments
        let lines = segments.map { segment -> (voice: String?, text: String) in
            (mine.contains(segment.id) ? row.id : (segment.speaker?.id.uuidString ?? "other"), segment.text)
        }
        let current = row.assignedPersonID.flatMap { id in meeting.namedAttendees.first { $0.id == id }?.name }
        return addressedName(voiceKey: row.id, lines: lines, currentName: current)
    }

    private static func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map { $0.lowercased() } ?? name.lowercased()
    }
}

/// Replies the person dismissed with "Not Now" on the People screen, per meeting, on this iPhone only. Holds IDs made
/// of a first name and a person ID, never meeting text.
enum MeetingReplyDismissals {
    private static func key(_ meetingID: UUID) -> String { PersistenceKeys.meetingReplyDismissedPrefix + meetingID.uuidString }

    static func isDismissed(_ id: String, meetingID: UUID, defaults: UserDefaults = .standard) -> Bool {
        (defaults.stringArray(forKey: key(meetingID)) ?? []).contains(id)
    }

    static func dismiss(_ id: String, meetingID: UUID, defaults: UserDefaults = .standard) {
        var ids = defaults.stringArray(forKey: key(meetingID)) ?? []
        guard !ids.contains(id) else { return }
        ids.append(id)
        defaults.set(ids, forKey: key(meetingID))
    }

    /// Brings back every reply dismissed in this meeting ("Show hidden suggestions").
    static func restore(meetingID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(meetingID))
    }

    /// Called when the meeting is deleted.
    static func remove(meetingID: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(meetingID))
    }

    /// Called by Erase All.
    static func eraseAll(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(PersistenceKeys.meetingReplyDismissedPrefix) {
            defaults.removeObject(forKey: key)
        }
    }
}

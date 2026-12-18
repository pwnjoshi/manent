import Foundation
import SwiftData

/// What a person is responsible for in one meeting. A person who owns work cannot be removed
/// until it is given to someone else.
public struct MeetingPersonOwnership: Equatable, Sendable {
    public var actions: Int
    public var decisions: Int

    public var isEmpty: Bool { actions == 0 && decisions == 0 }

    /// "1 action and proposed 1 decision".
    public var sentence: String {
        var parts: [String] = []
        if actions > 0 { parts.append(actions == 1 ? "1 action" : "\(actions) actions") }
        if decisions > 0 { parts.append(decisions == 1 ? "proposed 1 decision" : "proposed \(decisions) decisions") }
        return parts.joined(separator: " and ")
    }
}

/// Fixes from the People screens: splitting and removing voices, removing a person's
/// lines, renaming for one meeting only, handing work to someone else and the minutes opt-out.
///
/// Every edit that changes who appears in already-shared minutes is also written to
/// `MeetingRecordData.changesSinceShare`, which drives the "Send Correction" flow.
@MainActor
extension MeetingPeopleEditor {
    /// Text that replaces a removed person's lines in the transcript.
    public static let redactedLineText = "(not recorded at their request)"

    // MARK: - Reading

    /// The person's lines in this meeting, in order.
    public static func segments(of person: Speaker, in meeting: Meeting) -> [TranscriptSegment] {
        meeting.orderedTranscriptSegments.filter { $0.speaker?.id == person.id }
    }

    /// Total time the person spoke, in seconds.
    public static func talkTime(of person: Speaker, in meeting: Meeting) -> TimeInterval {
        segments(of: person, in: meeting).reduce(0) { $0 + max(0, $1.endTime - $1.startTime) }
    }

    /// The voice behind a person: their stored assignment when there is one, otherwise all of their lines.
    /// `nil` when the person never spoke.
    public static func voiceRow(for person: Speaker, in meeting: Meeting,
                                record: MeetingRecordData) -> MeetingVoiceRow? {
        if let assigned = voices(in: meeting, record: record).first(where: { $0.assignedPersonID == person.id }) {
            return assigned
        }
        let own = segments(of: person, in: meeting)
        guard let first = own.first else { return nil }
        let label = person.recordingVoiceLabel ?? person.name
        return MeetingVoiceRow(id: "person-\(person.id.uuidString)", label: label, sampleText: first.text,
                               startTime: first.startTime, segmentIDs: own.map(\.id), assignedPersonID: person.id)
    }

    /// Actions the person owns and decisions they made in this meeting.
    public static func ownership(of person: Speaker, in meeting: Meeting,
                                 record: MeetingRecordData) -> MeetingPersonOwnership {
        let actions = meeting.actionItems.filter { $0.assignee?.id == person.id }.count
        let decisions = record.deciderIDs.filter { $0 == person.id.uuidString }.count
        return MeetingPersonOwnership(actions: actions, decisions: decisions)
    }

    /// What assigning `row` to `person` will change, for the confirmation alert.
    public static func assignmentEffects(of row: MeetingVoiceRow, to person: Speaker,
                                         in meeting: Meeting) -> [String] {
        let lines = row.segmentIDs.count
        var effects = [lines == 1 ? "1 transcript line" : "\(lines) transcript lines"]
        let voiceIDs = Set(meeting.transcriptSegments.filter { row.segmentIDs.contains($0.id) }
            .compactMap { $0.speaker?.id })
        for item in meeting.actionItems {
            guard let owner = item.assignee, voiceIDs.contains(owner.id), owner.isUnnamedVoice else { continue }
            effects.append("Suggested action \u{201C}\(item.title)\u{201D}, with \(MeetingRecordFormatting.firstName(person.name)) as owner")
        }
        return effects
    }

    // MARK: - Voices

    /// Moves the chosen lines of a voice to `person`, splitting one voice into two people.
    public static func split(_ segmentIDs: [UUID], of row: MeetingVoiceRow, to person: Speaker,
                             meeting: Meeting, context: ModelContext, store: MeetingRecordStore) throws {
        let chosen = segmentIDs.filter { row.segmentIDs.contains($0) }
        guard !chosen.isEmpty else { return }
        let before = store.record(for: meeting.id)
        try store.update(meeting.id) { record in
            if let index = record.voiceAssignments.firstIndex(where: { $0.label == row.label }) {
                record.voiceAssignments[index].segmentIDs.removeAll { chosen.contains($0) }
            }
        }
        do {
            let previous = moveSegments(chosen, in: meeting, to: person)
            meeting.addParticipant(person)
            for old in previous { retireIfUnused(old, meeting: meeting, context: context) }
            try context.save()
        } catch {
            context.rollback()
            try? store.update(meeting.id) { $0 = before }
            throw error
        }
        logChange("\(chosen.count == 1 ? "1 line" : "\(chosen.count) lines") of \(row.label) moved to \(person.name)",
                  meeting: meeting, store: store)
    }

    /// Takes a voice that was not part of the meeting (a TV, someone passing by) out of the transcript
    /// The recording itself is not changed.
    public static func removeVoice(_ row: MeetingVoiceRow, meeting: Meeting,
                                   context: ModelContext, store: MeetingRecordStore) throws {
        let ids = Set(row.segmentIDs)
        let before = store.record(for: meeting.id)
        try store.update(meeting.id) { record in
            record.voiceAssignments.removeAll { $0.label == row.label }
        }
        let doomed = meeting.transcriptSegments.filter { ids.contains($0.id) }
        let speakers = Set(doomed.compactMap { $0.speaker?.id })
        meeting.transcriptSegments.removeAll { ids.contains($0.id) }
        for segment in doomed { context.delete(segment) }
        for speaker in meeting.participants where speakers.contains(speaker.id) {
            retireIfUnused(speaker, meeting: meeting, context: context)
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            try? store.update(meeting.id) { $0 = before }
            throw error
        }
        logChange("\(row.label) removed from the transcript", meeting: meeting, store: store)
    }

    /// Replaces every line the person said with `redactedLineText`.
    /// The recording itself is not changed; minutes written earlier keep their wording until regenerated.
    public static func redactLines(of person: Speaker, meeting: Meeting,
                                   context: ModelContext, store: MeetingRecordStore) throws {
        let own = segments(of: person, in: meeting)
        guard !own.isEmpty else { return }
        let previous = own.map { ($0, $0.text, $0.isEdited) }
        for segment in own { segment.updateText(redactedLineText) }
        do {
            try context.save()
        } catch {
            for (segment, text, edited) in previous {
                segment.text = text
                segment.isEdited = edited
            }
            throw error
        }
        logChange("\(person.name)\u{2019}s lines removed at their request", meeting: meeting, store: store)
    }

    // MARK: - People

    /// Gives every action and decision `person` holds in this meeting to `target`.
    public static func reassignWork(from person: Speaker, to target: Speaker, meeting: Meeting,
                                    context: ModelContext, store: MeetingRecordStore) throws {
        guard person.id != target.id else { return }
        let before = store.record(for: meeting.id)
        let moved = meeting.actionItems.filter { $0.assignee?.id == person.id }
        try store.update(meeting.id) { record in
            record.deciderIDs = record.deciderIDs.map { $0 == person.id.uuidString ? target.id.uuidString : $0 }
        }
        for item in moved { item.assignee = target }
        meeting.addParticipant(target)
        do {
            try context.save()
        } catch {
            for item in moved { item.assignee = person }
            try? store.update(meeting.id) { $0 = before }
            throw error
        }
        logChange("\(person.name)\u{2019}s work moved to \(target.name)", meeting: meeting, store: store)
    }

    /// Renames the person in this meeting only.
    ///
    /// The shared contact keeps its name: a copy of the person takes over their lines, actions,
    /// decisions, voice assignment, attendance and minutes choice in this meeting. Returns the copy.
    @discardableResult
    public static func renameInThisMeeting(_ person: Speaker, to name: String, meeting: Meeting,
                                           context: ModelContext, store: MeetingRecordStore) throws -> Speaker {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MeetingPeopleError.emptyName }
        if sameName(trimmed, person.name) { return person }
        if let clash = meeting.namedAttendees.first(where: { $0.id != person.id && sameName($0.name, trimmed) }) {
            throw MeetingPeopleError.duplicate(clash.name)
        }
        let copy = Speaker(name: trimmed, email: person.email, role: person.role, avatarColorHex: person.avatarColorHex)
        copy.recordingVoiceLabel = person.recordingVoiceLabel
        context.insert(copy)

        let oldKey = person.id.uuidString
        let newKey = copy.id.uuidString
        let before = store.record(for: meeting.id)
        try store.update(meeting.id) { record in
            record.deciderIDs = record.deciderIDs.map { $0 == oldKey ? newKey : $0 }
            for index in record.voiceAssignments.indices where record.voiceAssignments[index].personID == person.id {
                record.voiceAssignments[index].personID = copy.id
            }
            if let status = record.attendance.removeValue(forKey: oldKey) { record.attendance[newKey] = status }
            record.minutesOptOutIDs = record.minutesOptOutIDs.map { $0 == oldKey ? newKey : $0 }
        }
        let previousAbsent = meeting.absentParticipantIDs
        _ = moveSegments(segments(of: person, in: meeting).map(\.id), in: meeting, to: copy)
        for item in meeting.actionItems where item.assignee?.id == person.id { item.assignee = copy }
        meeting.removeParticipant(person)
        meeting.addParticipant(copy)
        meeting.absentParticipantIDs = previousAbsent?.map { $0 == person.id ? copy.id : $0 }
        do {
            try context.save()
        } catch {
            context.rollback()
            meeting.absentParticipantIDs = previousAbsent
            try? store.update(meeting.id) { $0 = before }
            throw error
        }
        logChange("\(person.name) is now \(trimmed) in these minutes", meeting: meeting, store: store)
        return copy
    }

    /// Whether the person is offered the minutes when they are shared.
    public static func setReceivesMinutes(_ receives: Bool, person: Speaker, meeting: Meeting,
                                          store: MeetingRecordStore) throws {
        let key = person.id.uuidString
        try store.update(meeting.id) { record in
            record.minutesOptOutIDs.removeAll { $0 == key }
            if !receives { record.minutesOptOutIDs.append(key) }
        }
    }

    // MARK: - Changes since sharing

    /// Notes a people change for "Send Correction". Does nothing until the minutes have been shared once.
    public static func logChange(_ text: String, meeting: Meeting, store: MeetingRecordStore) {
        guard !store.record(for: meeting.id).shares.isEmpty else { return }
        try? store.update(meeting.id) { record in
            if record.changesSinceShare.last != text { record.changesSinceShare.append(text) }
        }
    }
}

import Foundation
import SwiftData

/// How one person took part in a meeting, as chosen in the Attendance menu.
///
/// The first five values mean the person was there; the last three mean they were not.
/// Stored per meeting in `MeetingRecordData.attendance`, keyed by the person's id.
public enum MeetingAttendance: String, Codable, CaseIterable, Identifiable, Sendable {
    case inPerson
    case video
    case phone
    case joinedLate
    case leftEarly
    case apology
    case absent
    case leaveGranted

    public var id: String { rawValue }

    /// Menu title, e.g. "On Video".
    public var menuTitle: String {
        switch self {
        case .inPerson: return "In Person"
        case .video: return "On Video"
        case .phone: return "On Phone"
        case .joinedLate: return "Joined Late"
        case .leftEarly: return "Left Early"
        case .apology: return "Apology"
        case .absent: return "Absent"
        case .leaveGranted: return "Leave Granted"
        }
    }

    /// Short label used in rows, e.g. "Member · Video".
    public var label: String {
        switch self {
        case .inPerson: return "In person"
        case .video: return "Video"
        case .phone: return "Phone"
        case .joinedLate: return "Joined late"
        case .leftEarly: return "Left early"
        case .apology: return "Apology"
        case .absent: return "Absent"
        case .leaveGranted: return "Leave granted"
        }
    }

    /// True when the person was in the meeting, however they joined.
    public var isPresent: Bool {
        switch self {
        case .inPerson, .video, .phone, .joinedLate, .leftEarly: return true
        case .apology, .absent, .leaveGranted: return false
        }
    }

    /// The values that mean the person was there, in menu order.
    public static let presentChoices: [MeetingAttendance] = [.inPerson, .video, .phone, .joinedLate, .leftEarly]
    /// The values that mean the person was not there, in menu order.
    public static let absentChoices: [MeetingAttendance] = [.apology, .absent, .leaveGranted]

    /// The nearest Minutes Studio status. The studio has no phone, late or early values, so those count as in person.
    var studioStatus: MinutesAttendanceStatus {
        switch self {
        case .inPerson, .phone, .joinedLate, .leftEarly: return .presentInPerson
        case .video: return .presentByVideo
        case .apology: return .apologyReceived
        case .absent: return .absent
        case .leaveGranted: return .leaveGranted
        }
    }
}

/// Reads and writes attendance for one meeting.
///
/// Attendance used to live in three places: `Meeting.absentParticipantIDs` (read by the minutes and
/// exports), the formal minutes sidecar (`MoMSidecar.leaveGrantedIDs`) and the Minutes Studio config.
/// `MeetingRecordData.attendance` is now the source of truth; every write here mirrors the value into
/// the three older places, and every read falls back to them for meetings saved before this existed.
@MainActor
public enum MeetingAttendanceBook {
    /// The person's attendance, falling back to what older versions of the app recorded.
    /// `sidecars` and `studio` hold what older versions recorded; the app passes its environment's stores.
    static func status(of person: Speaker, in meeting: Meeting, record: MeetingRecordData,
                       sidecars: MoMSidecarStore = .shared, studio: MinutesStudioStore = .shared) -> MeetingAttendance {
        if let stored = record.attendance[person.id.uuidString] { return stored }
        let key = person.id.uuidString
        let studioStatus = studio.config(for: meeting.id)?.attendance[key]
        if meeting.absentParticipantIDs?.contains(person.id) == true {
            if sidecars.sidecar(for: meeting.id).leaveGrantedIDs.contains(key) { return .leaveGranted }
            if studioStatus == .apologyReceived { return .apology }
            return .absent
        }
        return studioStatus == .presentByVideo ? .video : .inPerson
    }

    /// Saves `status` for `person` and keeps the older attendance stores in step.
    static func set(_ status: MeetingAttendance, for person: Speaker, in meeting: Meeting,
                    context: ModelContext, store: MeetingRecordStore,
                    sidecars: MoMSidecarStore = .shared, studio: MinutesStudioStore = .shared) throws {
        let key = person.id.uuidString
        try store.update(meeting.id) { $0.attendance[key] = status }

        // Absence drives the minutes, exports and the record header.
        var absent = Set(meeting.absentParticipantIDs ?? [])
        if status.isPresent { absent.remove(person.id) } else { absent.insert(person.id) }
        meeting.absentParticipantIDs = absent.sorted { $0.uuidString < $1.uuidString }
        guard context.saveUserEdit("people.attendance") else {
            throw MeetingAttendanceError.saveFailed
        }

        // The formal minutes show leave separately from other absences.
        try? sidecars.update(meeting.id) { sidecar in
            sidecar.leaveGrantedIDs.removeAll { $0 == key }
            if status == .leaveGranted { sidecar.leaveGrantedIDs.append(key) }
        }

        // Minutes Studio keeps its own copy for the documents it lays out.
        if var config = studio.config(for: meeting.id) {
            config.attendance[key] = status.studioStatus
            // Like the sidecar above, a failed write leaves the earlier value in place.
            try? studio.save(config, for: meeting.id)
        }
    }

    /// "7 present · 1 on leave" style summary for the record header.
    static func summary(for meeting: Meeting, record: MeetingRecordData,
                        sidecars: MoMSidecarStore = .shared, studio: MinutesStudioStore = .shared) -> String {
        let people = meeting.namedAttendees
        guard !people.isEmpty else { return "Add the people who were there" }
        let statuses = people.map { status(of: $0, in: meeting, record: record, sidecars: sidecars, studio: studio) }
        let present = statuses.filter(\.isPresent).count
        let leave = statuses.filter { $0 == .leaveGranted }.count
        let away = statuses.count - present - leave
        var parts = ["\(present) present"]
        if leave > 0 { parts.append("\(leave) on leave") }
        if away > 0 { parts.append("\(away) absent") }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// Raised when an attendance change could not be saved.
public enum MeetingAttendanceError: LocalizedError {
    case saveFailed

    public var errorDescription: String? {
        String(localized: "Attendance could not be saved. Please try again.")
    }
}

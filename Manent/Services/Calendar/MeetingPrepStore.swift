import Foundation
import SwiftData

/// Preparation data that has no SwiftData field: recurrence, coordinator and the linked calendar event.
public struct MeetingPrepRecord: Codable, Equatable, Sendable {
    public var recurrence: MeetingRecurrence?
    public var coordinatorID: UUID?
    public var calendarEventID: String?

    public init(recurrence: MeetingRecurrence? = nil, coordinatorID: UUID? = nil, calendarEventID: String? = nil) {
        self.recurrence = recurrence
        self.coordinatorID = coordinatorID
        self.calendarEventID = calendarEventID
    }

    var isEmpty: Bool { recurrence == nil && coordinatorID == nil && calendarEventID == nil }
}

/// Small on-device JSON store (UserDefaults) keyed by meeting UUID.
@MainActor
public final class MeetingPrepStore {
    public static let shared = MeetingPrepStore()

    private let defaults: UserDefaults
    private let key: String
    private var cache: [String: MeetingPrepRecord]
    private var loadFailure: String?

    public init(defaults: UserDefaults = .standard, key: String = PersistenceKeys.meetingPrep) {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key) {
            do { self.cache = try JSONDecoder().decode([String: MeetingPrepRecord].self, from: data) }
            catch {
                self.cache = [:]
                self.loadFailure = error.localizedDescription
            }
        } else {
            self.cache = [:]
        }
    }

    public func record(for meetingID: UUID) -> MeetingPrepRecord {
        cache[meetingID.uuidString] ?? MeetingPrepRecord()
    }

    public func recurrence(for meetingID: UUID) -> MeetingRecurrence? {
        record(for: meetingID).recurrence
    }

    public func coordinatorID(for meetingID: UUID) -> UUID? {
        record(for: meetingID).coordinatorID
    }

    public func update(_ meetingID: UUID, _ change: (inout MeetingPrepRecord) -> Void) {
        var current = record(for: meetingID)
        change(&current)
        if current.isEmpty {
            cache.removeValue(forKey: meetingID.uuidString)
        } else {
            cache[meetingID.uuidString] = current
        }
        persist()
    }

    public func remove(_ meetingID: UUID) {
        try? remove(meetingID: meetingID)
    }

    public func remove(meetingID: UUID) throws {
        if loadFailure != nil { throw SidecarStoreError.corrupt("Meeting preparation") }
        cache.removeValue(forKey: meetingID.uuidString)
        persist()
    }

    public func eraseAll() {
        cache.removeAll()
        loadFailure = nil
        defaults.removeObject(forKey: key)
    }

    public var isEmpty: Bool { cache.isEmpty }

    /// Meeting ids that currently repeat.
    public var repeatingMeetingIDs: [UUID] {
        cache.compactMap { entry in
            entry.value.recurrence == nil ? nil : UUID(uuidString: entry.key)
        }
    }

    /// "Repeats weekly" style text for Home and detail rows; nil when the meeting does not repeat.
    public func repeatSummary(for meetingID: UUID) -> String? {
        recurrence(for: meetingID)?.summaryText
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: key)
        }
    }
}

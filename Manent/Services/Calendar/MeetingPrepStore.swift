import Foundation
import OSLog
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

/// Small on-device JSON store keyed by meeting UUID, in a file kept out of device backups like the meetings
/// themselves. Earlier versions kept it in UserDefaults; the first load after the update moves it into the file.
@MainActor
public final class MeetingPrepStore {
    public static let shared = MeetingPrepStore()

    private let fileURL: URL?
    private let legacyDefaults: UserDefaults
    private let legacyKey: String
    private var cache: [String: MeetingPrepRecord] = [:]
    private var loadFailure: String?
    /// False while the file exists but cannot be read yet; changes are held back until it has been read, so a
    /// write never replaces the saved records with a partial set.
    private var isLoaded = false
    private let logger = Logger(subsystem: AppLog.subsystem, category: "MeetingPrep")

    nonisolated public static func defaultFileURL() -> URL? {
        URL.applicationSupportDirectory.appendingPathComponent("Manent/MeetingPreparation.json")
    }

    /// Pass `fileURL: nil` to keep records in memory only (tests).
    public init(fileURL: URL? = MeetingPrepStore.defaultFileURL(), legacyDefaults: UserDefaults = .standard,
                legacyKey: String = PersistenceKeys.meetingPrep) {
        self.fileURL = fileURL
        self.legacyDefaults = legacyDefaults
        self.legacyKey = legacyKey
        loadIfNeeded()
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        switch SettingsMigratedFile.read(fileURL, legacyDefaults: legacyDefaults, legacyKey: legacyKey) {
        case .unreadable:
            return
        case .empty:
            isLoaded = true
        case .found(let data, let fromSettings):
            isLoaded = true
            do { cache = try JSONDecoder().decode([String: MeetingPrepRecord].self, from: data) }
            catch {
                cache = [:]
                loadFailure = error.localizedDescription
                return
            }
            guard fromSettings, fileURL != nil else { return }
            do {
                try write()
                SettingsMigratedFile.finishMove(legacyDefaults: legacyDefaults, legacyKey: legacyKey)
            } catch {
                // The settings copy stays and the move is tried again on the next launch.
                logger.error("Could not move meeting preparation out of settings yet")
            }
        }
    }

    private var records: [String: MeetingPrepRecord] {
        loadIfNeeded()
        return cache
    }

    public func record(for meetingID: UUID) -> MeetingPrepRecord {
        records[meetingID.uuidString] ?? MeetingPrepRecord()
    }

    public func recurrence(for meetingID: UUID) -> MeetingRecurrence? {
        record(for: meetingID).recurrence
    }

    public func coordinatorID(for meetingID: UUID) -> UUID? {
        record(for: meetingID).coordinatorID
    }

    public func update(_ meetingID: UUID, _ change: (inout MeetingPrepRecord) -> Void) {
        loadIfNeeded()
        guard isLoaded else {
            logger.error("Meeting preparation is not readable yet; the change was not saved")
            return
        }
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
        loadIfNeeded()
        guard isLoaded else { throw SidecarStoreError.unavailable("Meeting preparation") }
        if loadFailure != nil { throw SidecarStoreError.corrupt("Meeting preparation") }
        cache.removeValue(forKey: meetingID.uuidString)
        persist()
    }

    public func eraseAll() {
        cache.removeAll()
        loadFailure = nil
        isLoaded = true
        do { try SettingsMigratedFile.remove(fileURL) } catch { logger.error("Could not delete meeting preparation") }
        legacyDefaults.removeObject(forKey: legacyKey)
    }

    /// False while the file exists but has not been read yet, so callers never treat unread records as none.
    public var isEmpty: Bool {
        loadIfNeeded()
        return isLoaded && cache.isEmpty
    }

    /// Meeting ids that currently repeat.
    public var repeatingMeetingIDs: [UUID] {
        records.compactMap { entry in
            entry.value.recurrence == nil ? nil : UUID(uuidString: entry.key)
        }
    }

    /// "Repeats weekly" style text for Home and detail rows; nil when the meeting does not repeat.
    public func repeatSummary(for meetingID: UUID) -> String? {
        recurrence(for: meetingID)?.summaryText
    }

    private func persist() {
        do { try write() } catch { logger.error("Could not save meeting preparation") }
    }

    private func write() throws {
        guard let fileURL else { return }
        try ProtectedJSONFile.write(cache, to: fileURL, excludedFromBackup: true)
    }
}

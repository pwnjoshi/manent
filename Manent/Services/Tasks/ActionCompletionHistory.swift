import Foundation
import SwiftData

/// Where a task was marked done or not done, so the history can say "from the Actions list" or "undone".
public enum ActionCompletionPlace: String, Codable, Sendable {
    case actionsList, taskDetail, meetingRecord, minutesDocument, scheduledMeeting, vidur, undo

    public var title: String {
        switch self {
        case .actionsList: return "from Actions"
        case .taskDetail: return "from the task"
        case .meetingRecord: return "from the meeting"
        case .minutesDocument: return "from the minutes"
        case .scheduledMeeting: return "from the scheduled meeting"
        case .vidur: return "by Vidur"
        case .undo: return "undone"
        }
    }
}

/// One change of a task's done state. Holds no task text, only the state, the time and where it happened.
public struct ActionCompletionEvent: Codable, Equatable, Sendable {
    public let done: Bool
    public let at: Date
    public let place: ActionCompletionPlace

    public init(done: Bool, at: Date, place: ActionCompletionPlace) {
        self.done = done
        self.at = at
        self.place = place
    }
}

/// The done / not done history of each task, so a check mark pressed by mistake can be seen and put right. Kept
/// on this iPhone only, keyed by action ID, at most `maxEventsPerAction` entries each. Deleting a meeting removes its
/// tasks' history; Erase All removes the file.
@MainActor
public final class ActionCompletionHistory {
    public static let shared = ActionCompletionHistory()
    public static let maxEventsPerAction = 20

    private let fileURL: URL?
    private var loadFailure: String?
    private var events: [String: [ActionCompletionEvent]] = [:]

    /// Pass `nil` for a memory-only store (tests, previews).
    public init(fileURL: URL? = ActionCompletionHistory.storeURL()) {
        self.fileURL = fileURL
        load()
    }

    nonisolated public static func storeURL(applicationSupportRoot: URL = URL.applicationSupportDirectory) -> URL {
        applicationSupportRoot
            .appendingPathComponent("Manent", isDirectory: true)
            .appendingPathComponent("ActionCompletionHistory.json", isDirectory: false)
    }

    /// Newest first.
    public func events(for actionItemID: UUID) -> [ActionCompletionEvent] {
        (events[actionItemID.uuidString] ?? []).reversed()
    }

    public var isEmpty: Bool { events.isEmpty }

    public func record(_ event: ActionCompletionEvent, for actionItemID: UUID) throws {
        if loadFailure != nil { throw SidecarStoreError.corrupt("Task history") }
        let previous = events
        var list = events[actionItemID.uuidString] ?? []
        list.append(event)
        events[actionItemID.uuidString] = Array(list.suffix(Self.maxEventsPerAction))
        do { try persist() } catch {
            events = previous
            throw error
        }
    }

    public func remove(actionItemIDs: [UUID]) throws {
        if loadFailure != nil { throw SidecarStoreError.corrupt("Task history") }
        let previous = events
        for id in actionItemIDs { events.removeValue(forKey: id.uuidString) }
        guard events != previous else { return }
        do { try persist() } catch {
            events = previous
            throw error
        }
    }

    public func eraseAll() throws {
        let previous = events
        events.removeAll()
        do {
            if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            loadFailure = nil
        } catch {
            events = previous
            throw error
        }
    }

    private func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do { events = try JSONDecoder().decode([String: [ActionCompletionEvent]].self, from: Data(contentsOf: fileURL)) }
        catch { loadFailure = error.localizedDescription }
    }

    private func persist() throws {
        guard let fileURL else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(events).write(to: fileURL, options: .atomic)
    }
}

/// The one way the app marks a task done or not done: saves the change and adds it to the task's history. A failed
/// save leaves the task as it was and records nothing; a failed history write does not undo a saved change.
@MainActor
public enum ActionCompletion {
    public static func set(_ item: ActionItem, done: Bool, place: ActionCompletionPlace, context: ModelContext,
                           history: ActionCompletionHistory = .shared, now: Date = Date()) throws {
        guard item.isCompleted != done else { return }
        try MeetingRecordEditor.setCompleted(item, done, context: context)
        try? history.record(ActionCompletionEvent(done: done, at: now, place: place), for: item.id)
    }
}

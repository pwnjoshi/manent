import Foundation
import EventKit

/// Copies action items into a named list in the on-device Reminders account; cloud lists are never used.
public final class SystemRemindersSyncService: RemindersSyncServiceProtocol, @unchecked Sendable {
    private let store = EKEventStore()
    public init() {}

    public var authorizationStatus: RemindersAuthorizationStatus {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .authorized, .fullAccess: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        default: return .notDetermined
        }
    }

    public func requestAuthorization() async throws -> Bool {
        try await store.requestFullAccessToReminders()
    }

    public func syncActionItems(_ items: [ActionItem], toList title: String) async throws -> [String] {
        guard try await requestAuthorization() else {
            throw NSError(domain: "Manent.Reminders", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Enable Reminders access for \(Brand.appName) in Settings to sync tasks.")])
        }
        return try await MainActor.run {
            let calendar: EKCalendar
            if let existing = store.calendars(for: .reminder).first(where: {
                $0.title == title && $0.allowsContentModifications && $0.source?.sourceType == .local
            }) {
                calendar = existing
            } else {
                guard let source = store.sources.first(where: { $0.sourceType == .local }) else {
                    throw NSError(domain: "Manent.Reminders", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: String(localized: "No on-device Reminders account is available. Keep tasks in \(Brand.appName) or enable an On My iPhone Reminders account. Cloud lists are excluded to keep meeting content on this iPhone.")])
                }
                calendar = EKCalendar(for: .reminder, eventStore: store)
                calendar.title = title
                calendar.source = source
                try store.saveCalendar(calendar, commit: true)
            }
            var identifiers: [String] = []
            for item in items {
                let existing = item.reminderIdentifier.flatMap { store.calendarItem(withIdentifier: $0) as? EKReminder }
                    .flatMap { $0.calendar?.source?.sourceType == .local ? $0 : nil }
                let reminder = existing ?? EKReminder(eventStore: store)
                reminder.calendar = calendar
                reminder.title = item.title
                reminder.notes = item.taskDescription
                reminder.isCompleted = item.isCompleted
                reminder.priority = item.priorityRaw.isEmpty ? 0 : (item.priority == .urgent ? 1 : (item.priority == .high ? 3 : (item.priority == .medium ? 5 : 9)))
                reminder.dueDateComponents = item.dueDate.map {
                    let components: Set<Calendar.Component> = item.sourceSuggestionID == nil
                        ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
                    return Calendar.current.dateComponents(components, from: $0)
                }
                try store.save(reminder, commit: true)
                item.reminderIdentifier = reminder.calendarItemIdentifier
                try item.modelContext?.save()
                identifiers.append(reminder.calendarItemIdentifier)
            }
            return identifiers
        }
    }
}

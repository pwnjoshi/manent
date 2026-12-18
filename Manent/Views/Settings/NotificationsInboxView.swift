import SwiftUI
import SwiftData
import UIKit

/// Local inbox of app events. Entries are derived from saved meetings and
/// tasks, so nothing is sent from or received over a network.
public struct NotificationsInboxView: View {
    @Environment(NavigationRouter.self) private var router: NavigationRouter?
    @Environment(AppState.self) private var appState: AppState?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Query(sort: \Meeting.createdAt, order: .reverse) private var meetings: [Meeting]
    @Query private var tasks: [ActionItem]

    @State private var readIDs: Set<String> = []

    public init() {}

    private var items: [LocalInboxItem] {
        let meetingInputs = meetings.map {
            LocalInboxMeetingInput(id: $0.id, title: $0.title, date: $0.createdAt,
                                   analysisState: $0.analysisState, hasMinutes: $0.summary != nil)
        }
        let taskInputs = tasks.map {
            LocalInboxTaskInput(id: $0.id, title: $0.title, meetingID: $0.meeting?.id,
                                meetingTitle: $0.meeting?.title, dueDate: $0.dueDate,
                                isCompleted: $0.isCompleted, completedAt: $0.completedAt)
        }
        return LocalInboxBuilder.items(meetings: meetingInputs, tasks: taskInputs, now: Date())
    }

    public var body: some View {
        let entries = items
        List {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No Updates Yet",
                    systemImage: "bell",
                    description: Text("Finished minutes, processing problems and task deadlines from your meetings appear here.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("Updates from Your Meetings") {
                    ForEach(entries) { item in
                        Button { open(item) } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(readIDs.contains(item.id) ? Color.clear : Theme.Colors.manentAccent)
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.kind.title)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(item.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Text(dateText(for: item))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
            }
            Section {
                Button("Notification Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } footer: {
                Text("This list is built from meetings saved on this iPhone. Manent sends no remote notifications.")
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Mark All Read") {
                    let store = LocalInboxReadStore()
                    store.markAllRead(entries)
                    readIDs = store.readIDs
                }
                .disabled(entries.allSatisfy { readIDs.contains($0.id) })
            }
        }
        .onAppear { readIDs = LocalInboxReadStore().readIDs }
    }

    private func open(_ item: LocalInboxItem) {
        let store = LocalInboxReadStore()
        store.markRead(item.id)
        readIDs = store.readIDs
        appState?.activeTab = .home
        router?.navigate(to: .meetingDetail(id: item.meetingID), in: .home)
    }

    private func dateText(for item: LocalInboxItem) -> String {
        let calendar = Calendar.current
        let formatted = item.date.formatted(.dateTime.day().month(.abbreviated))
        switch item.kind {
        case .taskDue, .taskOverdue:
            return calendar.isDateInToday(item.date) ? "Due Today" : "Due \(formatted)"
        default:
            return calendar.isDateInToday(item.date) ? "Today" : formatted
        }
    }
}

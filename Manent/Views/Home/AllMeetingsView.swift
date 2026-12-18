import SwiftUI

/// All meetings: an Upcoming / Earlier switch over one list, pushed full screen
/// without the tab bar, with search.
@MainActor
struct AllMeetingsView: View {
    /// Which list the segmented switch shows.
    enum Scope: String, CaseIterable, Identifiable {
        case upcoming = "Upcoming"
        case earlier = "Earlier"
        var id: String { rawValue }
    }

    let upcoming: [Meeting]
    let earlier: [Meeting]
    let subtitle: (Meeting) -> String?
    let statusColor: (Meeting) -> Color
    @State private var scope: Scope
    @State private var query = ""
    @State private var searchPresented = false

    init(upcoming: [Meeting], earlier: [Meeting], subtitle: @escaping (Meeting) -> String?,
         statusColor: @escaping (Meeting) -> Color, initialScope: Scope = .upcoming) {
        self.upcoming = upcoming
        self.earlier = earlier
        self.subtitle = subtitle
        self.statusColor = statusColor
        _scope = State(initialValue: initialScope)
    }

    var body: some View {
        List {
            Section {
                Picker("Meetings", selection: $scope) {
                    ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
            }
            let meetings = scope == .upcoming ? filteredUpcoming : filteredEarlier
            if meetings.isEmpty {
                Section {
                    Text(emptyText).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(meetings) { meeting in
                        row(meeting, isUpcoming: scope == .upcoming)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .navigationTitle("All Meetings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .searchable(text: $query, isPresented: $searchPresented, prompt: "Search meetings")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { searchPresented = true } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search meetings")
            }
        }
        .animation(.default, value: scope)
    }

    private var emptyText: String {
        if !query.isEmpty { return "No meetings match \"\(query)\"" }
        return scope == .upcoming ? "No upcoming meetings" : "No earlier meetings yet"
    }

    private var filteredUpcoming: [Meeting] { filtered(upcoming) }

    /// Earlier meetings, most recent first, without any meeting that is also upcoming.
    private var filteredEarlier: [Meeting] {
        let upcomingIDs = Set(upcoming.map { $0.id })
        return filtered(earlier)
            .filter { !upcomingIDs.contains($0.id) }
            .sorted { HomeViewModel.recencyDate(for: $0) > HomeViewModel.recencyDate(for: $1) }
    }

    private func filtered(_ meetings: [Meeting]) -> [Meeting] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return meetings }
        return meetings.filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    private func row(_ meeting: Meeting, isUpcoming: Bool) -> some View {
        let date = isUpcoming ? (meeting.scheduledStartTime ?? meeting.createdAt) : HomeViewModel.recencyDate(for: meeting)
        return NavigationLink {
            MeetingDetailContainerView(meetingId: meeting.id)
        } label: {
            HStack(spacing: 12) {
                HomeDateTile(date: date)
                VStack(alignment: .leading, spacing: 3) {
                    Text(RecentMeetingPresenter.title(for: meeting))
                        .lineLimit(1)
                    if let line = detail(meeting, date: date, isUpcoming: isUpcoming) {
                        Text(line)
                            .font(.subheadline)
                            .foregroundStyle(isUpcoming ? Color.secondary : statusColor(meeting))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if meeting.isFavorite { ImportantBadge(iconOnly: true) }
                if isUpcoming {
                    Text(date.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 52)
        }
    }

    private func detail(_ meeting: Meeting, date: Date, isUpcoming: Bool) -> String? {
        guard isUpcoming else { return subtitle(meeting) }
        let day = date.formatted(.dateTime.weekday(.abbreviated))
        let count = meeting.namedAttendees.count
        if count > 0 { return "\(day) \u{00B7} \(count) \(count == 1 ? "person" : "people")" }
        return day
    }
}

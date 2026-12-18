import SwiftUI
import SwiftData
import UIKit

/// Main Meetings home screen.
@MainActor
public struct HomeDashboardView: View {
    @Environment(\.appEnvironment) private var services
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Environment(NavigationRouter.self) private var router
    @Environment(SettingsViewModel.self) private var settings
    @Query private var savedMeetings: [Meeting]
    @State public var viewModel: HomeViewModel
    private var reviewStore: ReviewStateStore { services.reviewStates }
    
    @State private var showsAllUpcoming = false
    @State private var showsAllRecent = false
    @State private var showsVidur = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var waveformPhase = 0
    @AppStorage(PersistenceKeys.dismissedFirstMeetingTip) private var dismissedFirstMeetingTip = false
    
    init(viewModel: HomeViewModel = HomeViewModel()) { _viewModel = State(initialValue: viewModel) }
    init(modelContext: ModelContext? = nil, services: AppEnvironment = .live) {
        _viewModel = State(initialValue: HomeViewModel(modelContext: modelContext, services: services))
    }
    
    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ManentPageHeader(title: "Meetings") {
                        vidurButton
                        profileButton
                    }
                    .padding(.horizontal, 4)
                    if let loadingError = viewModel.loadingErrorMessage {
                        ContentUnavailableView {
                            Label("Meetings Unavailable", systemImage: "calendar.badge.exclamationmark")
                        } description: {
                            Text(loadingError)
                        } actions: {
                            Button("Try Again") { viewModel.fetchMeetings() }
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 70)
                    } else if savedMeetings.isEmpty || viewModel.isEmptyState {
                        emptyMeetingsState
                            .frame(maxWidth: .infinity)
                            .padding(.top, 70)
                    } else {
                        populatedHome
                    }
                    Color.clear.frame(height: 88)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
            }

            if savedMeetings.isEmpty && !dismissedFirstMeetingTip {
                firstMeetingTip
            }

            createMeetingMenu
                .padding(.trailing, 22)
                .padding(.bottom, 10)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Meetings")
        .navigationBarTitleDisplayMode(.inline)
        // The large title and buttons are drawn by ManentPageHeader; the navigation title stays for back labels.
        .toolbar(.hidden, for: .navigationBar)
        // All meetings is pushed full screen (back button, no tab bar). "See All" on Upcoming opens the
        // Upcoming tab; "See All" on Recent opens Earlier.
        .navigationDestination(isPresented: $showsAllUpcoming) {
            AllMeetingsView(
                upcoming: viewModel.filteredUpcomingMeetings,
                earlier: viewModel.filteredRecentMeetings,
                subtitle: recentSubtitle,
                statusColor: recentStatusColor,
                initialScope: .upcoming
            )
        }
        .navigationDestination(isPresented: $showsAllRecent) {
            AllMeetingsView(
                upcoming: viewModel.filteredUpcomingMeetings,
                earlier: viewModel.filteredRecentMeetings,
                subtitle: recentSubtitle,
                statusColor: recentStatusColor,
                initialScope: .earlier
            )
        }
        .sheet(isPresented: $showsVidur) {
            if let meeting = vidurMeeting {
                NavigationStack {
                    RootAskAISheet(meetingId: meeting.id, modelContext: modelContext, services: services) { showsVidur = false }
                }
            }
        }
        .onAppear {
            viewModel.setModelContext(modelContext)
            viewModel.fetchMeetings()
        }
        .onChange(of: savedMeetingRevision) { _, _ in viewModel.fetchMeetings() }
        // Returning from a recording or the meeting record pops the router path.
        .onChange(of: router.homePath.count) { _, _ in viewModel.fetchMeetings() }
    }

    private var vidurButton: some View {
        Button { showsVidur = true } label: {
            Image(systemName: "sparkles")
                .scaledFont(size: 17, weight: .semibold, maximumScale: 1.3)
                .foregroundStyle(Theme.Colors.manentAccent)
                .headerCircle()
        }
        .buttonStyle(.plain)
        .disabled(vidurMeeting == nil)
        .accessibilityLabel("Ask Vidur")
        .accessibilityHint(vidurMeeting == nil ? "Available after a meeting has been saved" : "Ask about your latest meeting")
    }

    @ViewBuilder
    private var populatedHome: some View {
        let upcoming = viewModel.filteredUpcomingMeetings
        let featured = upcoming.first
        let week = thisWeekMeetings(from: upcoming, excluding: featured?.id)
        let recent = Array(viewModel.filteredRecentMeetings.prefix(4))

        if let featured {
            UpNextMeetingCard(
                meeting: featured,
                recurrenceText: seriesSubtitle(featured),
                referenceDate: Date()
            ) { openMeeting(featured) }
        }

        if !week.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(title: "This Week", showsSeeAll: true) {
                    showsAllUpcoming = true
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(week) { meeting in
                            WeekMeetingCard(meeting: meeting) { openMeeting(meeting) }
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .contentMargins(.horizontal, 0, for: .scrollContent)
            }
        }

        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HomeSectionHeader(
                    title: "Recent",
                    showsSeeAll: true
                ) { showsAllRecent = true }
                RecentMeetingsCard(
                    meetings: recent,
                    subtitle: recentSubtitle,
                    statusColor: recentStatusColor,
                    open: openMeeting
                )
            }
        }
    }

    private var firstMeetingTip: some View {
        HStack(spacing: 12) {
            Image(systemName: "mic").foregroundStyle(Theme.Colors.manentAccent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("Record Your First Meeting").font(.subheadline.bold())
                Text("Tap + to record. Manent writes the minutes.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button { dismissedFirstMeetingTip = true } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss recording tip")
        }
        .padding(.leading, 16).padding(.vertical, 12)
        .background(.background, in: RoundedRectangle(cornerRadius: Spacing.Radius.card))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 8)
        .frame(maxWidth: 310)
        .padding(.trailing, 16).padding(.bottom, 82)
    }

    private var createMeetingMenu: some View {
        Menu {
            Button("Quick Meet", systemImage: "mic.fill") { startQuickMeeting() }
            Button("Schedule Meet", systemImage: "calendar.badge.plus") { appState.activeSheet = .scheduleMeeting }
            Button("Import Audio", systemImage: "square.and.arrow.down") { appState.activeSheet = .audioImport }
        } label: {
            CreateMenuLabel()
        }
        .menuOrder(.fixed)
        .modifier(GlassCircleButtonStyle())
        .accessibilityLabel("New meeting")
        .accessibilityHint("Choose Quick Meet, Schedule Meet, or Import Audio")
    }

    /// Opens the recorder at once. The recorder asks for microphone access when it starts and
    /// shows the Notes Only / Open Settings screen when access is denied.
    private func startQuickMeeting() {
        viewModel.setModelContext(modelContext)
        let meeting = Meeting(title: "Quick meeting", createdAt: Date(), duration: 0, status: .recording)
        viewModel.addMeeting(meeting)
        router.navigate(to: .liveRecording(id: meeting.id), in: .home)
    }

    private var vidurMeeting: Meeting? {
        viewModel.filteredUpcomingMeetings.first ?? viewModel.filteredRecentMeetings.first
    }

    private func thisWeekMeetings(from meetings: [Meeting], excluding featuredID: UUID?) -> [Meeting] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? Date.distantFuture
        return meetings.filter { meeting in
            guard meeting.id != featuredID else { return false }
            let date = meeting.scheduledStartTime ?? meeting.createdAt
            return date >= start && date < end
        }
    }

    private func openMeeting(_ meeting: Meeting) {
        router.navigate(to: .meetingDetail(id: meeting.id), in: .home)
    }

    private var profileButton: some View {
        ProfileHeaderButton(tab: .home)
    }

    // Sheet-based creation does not always trigger the underlying view's onAppear.
    // Observe persisted changes so imports, scheduling, and edits refresh the list.
    private var savedMeetingRevision: [String] {
        savedMeetings.map { meeting in
            let planned = meeting.scheduledStartTime?.timeIntervalSince1970 ?? 0
            let identity = "\(meeting.id)|\(meeting.title)|\(meeting.status.rawValue)|\(planned)"
            let progress = "\(meeting.createdAt.timeIntervalSince1970)|\(Int(meeting.duration))|\(meeting.analysisState ?? "")"
            let content = "\(meeting.actionItems.count)|\(meeting.summary == nil)|\(meeting.minutesNeedFinalization == true)"
            let series = "\(meeting.seriesName ?? "")|\(meeting.seriesID?.uuidString ?? "")"
            return [identity, progress, content, series].joined(separator: "|")
        }.sorted()
    }
    private var emptyMeetingsState: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact)
                    .fill(Color(uiColor: .systemBackground).opacity(0.6))
                    .frame(width: 132, height: 92)
                    .rotationEffect(.degrees(-6))
                    .position(x: 112, y: 61)
                HStack(spacing: 6) {
                    ForEach(0..<9) { index in
                        Capsule()
                            .fill(Theme.Colors.brandIndigo.opacity(0.35 + Double(index) * 0.08125))
                            .frame(width: 6, height: waveformHeights[waveformPhase][index])
                    }
                }
                .frame(width: 140, height: 96)
                .background(.background, in: RoundedRectangle(cornerRadius: Spacing.Radius.card))
                .shadow(color: .black.opacity(0.10), radius: 22, y: 8)
                .position(x: 100, y: 82)
                Image("MeetingEmptyBadge")
                    .resizable()
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: "mic").scaledFont(size: 17, maximumScale: 1.2).foregroundStyle(.white)
                    }
                    .position(x: 164, y: 124)
            }
            .frame(width: 200, height: 150)
            .accessibilityHidden(true)
            .task(id: reduceMotion) {
                waveformPhase = 0
                guard !reduceMotion else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                    withAnimation(.easeInOut(duration: 0.32)) {
                        waveformPhase = (waveformPhase + 1) % waveformHeights.count
                    }
                }
            }
            Text("No Meetings Yet").font(.title3.bold())
            Text("Your recordings and minutes appear here.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private let waveformHeights: [[CGFloat]] = [
        [10, 22, 34, 18, 40, 26, 14, 30, 12],
        [18, 34, 20, 38, 22, 36, 26, 16, 24],
        [26, 14, 38, 28, 16, 30, 40, 20, 34]
    ]

    private func recentLine(_ meeting: Meeting) -> RecentMeetingLine {
        let review = try? reviewStore.record(for: meeting.id)
        let reviewStatus = MeetingLifecycleResolver.reviewDisplayStatus(meeting: meeting, reviewState: review,
                                                                        records: services.records)
        return RecentMeetingPresenter.line(for: meeting, reviewStatus: reviewStatus)
    }

    private func recentSubtitle(_ meeting: Meeting) -> String? {
        recentLine(meeting).text
    }

    private func recentStatusColor(_ meeting: Meeting) -> Color {
        switch recentLine(meeting).tone {
        case .failure: return Theme.Colors.coralRed
        case .attention: return Theme.Colors.warmAmber // only for states that need the user (speaker review, paused)
        case .active: return Theme.Colors.manentAccent
        case .normal: return .secondary
        }
    }
    /// Cadence inferred from the dates of the meetings that share a series.
    private func seriesSubtitle(_ meeting: Meeting) -> String? {
        guard let id = meeting.seriesID else { return nil }
        let dates = savedMeetings.filter { $0.seriesID == id }
            .map { $0.scheduledStartTime ?? $0.createdAt }.sorted()
        guard dates.count >= 2 else { return "Series" }
        let gaps = zip(dates, dates.dropFirst()).map { $1.timeIntervalSince($0) / 86_400 }
        let average = gaps.reduce(0, +) / Double(gaps.count)
        switch average {
        case 6...8: return "Repeats weekly"
        case 13...15: return "Repeats every 2 weeks"
        case 27...32: return "Repeats monthly"
        default: return "Series \u{00B7} \(dates.count) meetings"
        }
    }

}

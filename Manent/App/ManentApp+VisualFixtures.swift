import SwiftUI
import SwiftData

#if targetEnvironment(simulator)
/// Simulator-only screens filled with sample data, opened by `--ui-*` launch arguments for screenshots.
extension ManentApp {
    /// In-memory store, settings and defaults behind the profile screenshot screen.
    struct ProfileVisualFixture {
        let store: ModelContainer
        let settings: SettingsViewModel
        let defaults: UserDefaults
    }

    @MainActor static var profileFixture: ProfileVisualFixture?

    @MainActor func profileVisualFixture() -> some View {
        let fixture = Self.profileFixture ?? Self.createProfileFixture()
        Self.profileFixture = fixture
        return NavigationStack {
            SettingsView(fixtureStatistics: ProfileStatistics(
                meetings: "12,345",
                recorded: "987 h",
                openActions: "4,567"
            ))
        }
        .modelContainer(fixture.store)
        .defaultAppStorage(fixture.defaults)
        .environment(AppState(userDefaults: fixture.defaults))
        .environment(NavigationRouter())
        .environment(fixture.settings)
    }

    @MainActor static func createProfileFixture() -> ProfileVisualFixture {
        let store = try! ModelContainerFactory.createInMemoryContainer()
        let suiteName = "Manent.ProfileVisualFixture"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(
            "International Institute for Human-Centred Product Engineering",
            forKey: OrganizationProfileStore.nameKey
        )
        let settings = SettingsViewModel(userDefaults: defaults)
        settings.saveUserProfile(UserProfile(
            name: "Dr. Chandrashekhar Venkataraman",
            email: "chandrashekhar.venkataraman@example.com",
            role: "Senior Director of Product Design and Applied Intelligence",
            avatarColorHex: "#5E5CE6"
        ))
        return ProfileVisualFixture(store: store, settings: settings, defaults: defaults)
    }

    @MainActor static var homeFixtureStore: ModelContainer?

    @MainActor func homeVisualFixture() -> some View {
        let store = Self.homeFixtureStore ?? Self.createHomeFixture()
        Self.homeFixtureStore = store
        return NavigationStack { HomeDashboardView(modelContext: store.mainContext) }
            .modelContainer(store)
            .environment(AppState(userDefaults: UserDefaults(suiteName: "Manent.HomeFixture") ?? .standard))
            .environment(NavigationRouter())
            .environment(SettingsViewModel(userDefaults: UserDefaults(suiteName: "Manent.HomeFixture") ?? .standard))
    }

    @MainActor static func createHomeFixture() -> ModelContainer {
        let store = try! ModelContainerFactory.createInMemoryContainer()
        let now = Date()
        let people = [
            Speaker(name: "Lena Fox", avatarColorHex: "#FF9500"),
            Speaker(name: "Omar Pike", avatarColorHex: "#34C759"),
            Speaker(name: "Parth Kulkarni", avatarColorHex: "#3B82F6"),
            Speaker(name: "Naina Rao", avatarColorHex: "#8E8E93")
        ]
        people.forEach { store.mainContext.insert($0) }
        func add(_ title: String, day: Double, hour: Double, status: MeetingStatus, duration: TimeInterval = 0) -> Meeting {
            let date = now.addingTimeInterval(day * 86_400 + hour * 3_600)
            let meeting = Meeting(title: title, createdAt: date, scheduledStartTime: status == .scheduled ? date : nil,
                                  duration: duration, status: status)
            store.mainContext.insert(meeting)
            people.forEach { meeting.addParticipant($0) }
            return meeting
        }
        let next = add("Design review", day: 0, hour: 0.5, status: .scheduled, duration: 2_700)
        next.seriesID = UUID(); next.seriesName = "Design review"
        let repeatMeeting = add("Design review", day: -7, hour: 0.5, status: .completed, duration: 2_280)
        repeatMeeting.seriesID = next.seriesID; repeatMeeting.seriesName = next.seriesName
        _ = add("Launch readiness", day: 1, hour: 2, status: .scheduled)
        _ = add("Finance review", day: 2, hour: 3, status: .scheduled)
        _ = add("Product planning", day: 4, hour: 1, status: .scheduled)
        _ = add("Finance review", day: -1, hour: 0, status: .completed, duration: 2_520)
        let review = add("Product planning", day: -3, hour: 0, status: .processing, duration: 1_920)
        review.analysisPhase = .speakerReview
        let actions = add("October planning", day: -30, hour: 0, status: .completed, duration: 3_000)
        actions.addActionItem(ActionItem(title: "Send estimate", meeting: actions))
        actions.addActionItem(ActionItem(title: "Confirm launch date", meeting: actions))
        try! store.mainContext.save()
        return store
    }

    /// Which stage the sample meeting is shown in: speaker review, draft minutes or finalized minutes.
    enum MeetingFixtureState: Hashable { case review, draft, finalized }

    @MainActor static var fixtureStores: [MeetingFixtureState: (ModelContainer, UUID)] = [:]

    @MainActor func meetingVisualFixture(_ state: MeetingFixtureState) -> some View {
        let (store, meetingID) = Self.fixtureStores[state] ?? Self.createMeetingFixture(state)
        return NavigationStack { MeetingDetailContainerView(meetingId: meetingID) }
            .modelContainer(store)
    }

    @MainActor static func createMeetingFixture(_ state: MeetingFixtureState) -> (ModelContainer, UUID) {
        // An isolated store lets the smoke run exercise the production detail router.
        let store = try! ModelContainerFactory.createInMemoryContainer()
        let meeting = Meeting(title: "October planning", createdAt: Date(timeIntervalSince1970: 1791979200),
                              duration: 948, status: state == .review ? .processing : .completed)
        store.mainContext.insert(meeting)
        meeting.seriesID = UUID()
        meeting.seriesName = "Product planning"
        for (name, color) in [("Rohan Desai", "#22AFC4"), ("Parth Kulkarni", "#FF9500"),
                              ("Ishita Rao", "#FF2D55"), ("Meera Kapoor", "#AF52DE")] {
            meeting.addParticipant(Speaker(name: name, avatarColorHex: color))
        }
        let absent = Speaker(name: "Iris Vale", avatarColorHex: "#34C759")
        meeting.addParticipant(absent)
        meeting.absentParticipantIDs = [absent.id]
        if state != .review {
            meeting.agendaText = "Launch timing and budget"
            if let speaker = meeting.participants.first {
                let segment = TranscriptSegment(text: "The team proposed 20 November for launch.",
                                                startTime: 18, endTime: 23, speaker: speaker)
                store.mainContext.insert(segment)
                meeting.addTranscriptSegment(segment)
            }
            let summary = Summary(executiveSummary: "Launch timing and budget",
                                      keyPoints: ["The team proposed 20 November for launch.", "A budget of about ₹12 lakh was discussed.", "Finance follow-up remained open."],
                                      keyDecisions: ["Budget approval awaits the Finance estimate."])
            store.mainContext.insert(summary)
            meeting.summary = summary
            meeting.minutesNeedFinalization = state == .draft
        } else {
            meeting.analysisPhase = .speakerReview
        }
        try! store.mainContext.save()
        let fixture = (store, meeting.id)
        fixtureStores[state] = fixture
        return fixture
    }

    func recordingVisualFixture(paused: Bool, showsFinishConfirmation: Bool = false) -> some View {
        let meeting = Meeting(title: "Quick meeting", createdAt: Date(), duration: 948, status: .recording)
        let viewModel = LiveRecordingViewModel(meeting: meeting, updatesFromRecordingClock: false)
        viewModel.recordingState = paused ? .paused : .recording
        viewModel.elapsedDuration = 948
        viewModel.waveformLevels = [0.18, 0.42, 0.24, 0.54, 0.31, 0.66, 0.38, 0.51,
                                    0.28, 0.73, 0.34, 0.61, 0.44, 0.69, 0.32, 0.57,
                                    0.41, 0.77, 0.36, 0.62, 0.29, 0.70, 0.45, 0.58,
                                    0.33, 0.67, 0.39, 0.74, 0.30, 0.55, 0.43, 0.64]
        viewModel.finalTranscriptSegments = [
            LiveTranscriptSegmentItem(speakerName: "Speaker 2",
                                      text: "I’ll update the launch checklist.",
                                      startTime: 730, endTime: 735),
            LiveTranscriptSegmentItem(speakerName: "Speaker 3",
                                      text: "We need a Finance estimate before approving the budget.",
                                      startTime: 882, endTime: 890)
        ]
        viewModel.isBookmarkButtonHighlighted = paused
        return NavigationStack {
            LiveRecordingView(
                meetingId: meeting.id,
                viewModel: viewModel,
                automaticallyStartsSession: false,
                initiallyShowsFinishConfirmation: showsFinishConfirmation
            )
        }
    }
}
#endif

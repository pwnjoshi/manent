import SwiftUI
import SwiftData

#if targetEnvironment(simulator)
/// Simulator-only visual fixture for `--ui-minutes-sent`. It renders the settled "Minutes Sent" screen with sample public data.
struct MinutesSentFixtureView: View {
    @MainActor private static var store: ModelContainer?
    @MainActor private static var meeting: Meeting?

    private static let recipients: [SharedMinutesRecipient] = [
        SharedMinutesRecipient(name: "Parth Kulkarni", email: "parth@studio.example", colorHex: "#FF9500"),
        SharedMinutesRecipient(name: "Ishita Rao", email: "ishita@studio.example", colorHex: "#FF2D55"),
        SharedMinutesRecipient(name: "Iris Vale", email: "iris@studio.example", colorHex: "#34C759"),
        SharedMinutesRecipient(name: "Meera Kapoor", email: "meera@studio.example", colorHex: "#AF52DE")
    ]

    @MainActor private static func prepare() -> ModelContainer {
        if let store { return store }
        let container = try! ModelContainerFactory.createInMemoryContainer()
        let sample = Meeting(title: "October planning", createdAt: Date(timeIntervalSince1970: 1791979200),
                             duration: 948, status: .completed)
        container.mainContext.insert(sample)
        sample.seriesID = UUID()
        sample.seriesName = "Product planning"
        for person in recipients {
            sample.addParticipant(Speaker(name: person.name, email: person.email, avatarColorHex: person.colorHex))
        }
        sample.addActionItem(ActionItem(title: "Send estimate", meeting: sample))
        container.mainContext.saveLogged("fixture.minutesSent")
        store = container
        meeting = sample
        return container
    }

    var body: some View {
        let container = Self.prepare()
        let state = MinutesSentState.make(outcome: .mailSent, recipients: Self.recipients)
        return NavigationStack {
            if let state {
                MinutesSentView(state: state, meeting: Self.meeting, onBackToMeetings: {}, startsSettled: true)
            }
        }
        .modelContainer(container)
    }
}
#endif

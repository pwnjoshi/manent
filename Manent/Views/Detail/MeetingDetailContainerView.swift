import SwiftUI
import SwiftData

/// Resolves a meeting ID to its screen. Navigation opens a meeting ID and this
/// container derives the canonical destination from persisted meeting content.
/// The processing screen is the exception: it already holds the meeting and pushes
/// `MeetingDetailView` itself once minutes are ready.
@MainActor
public struct MeetingDetailContainerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.appEnvironment) private var services
    public let meetingId: UUID

    @Query private var meetings: [Meeting]
    private var reviewStore: ReviewStateStore { services.reviewStates }
    @State private var reviewError: String?

    public init(meetingId: UUID) {
        self.meetingId = meetingId
        // Only this meeting: an unfiltered query would redraw the screen whenever any meeting changes.
        _meetings = Query(filter: #Predicate<Meeting> { $0.id == meetingId })
    }

    private var meeting: Meeting? { meetings.first }

    private var reviewState: ReviewStateRecord? {
        try? reviewStore.record(for: meetingId)
    }

    private var resolution: MeetingLifecycleResolution? {
        meeting.map { MeetingLifecycleResolver.resolve(meeting: $0, reviewState: reviewState, records: services.records) }
    }

    public var body: some View {
        Group {
            if let reviewError {
                ContentUnavailableView {
                    Label("Review State Unavailable", systemImage: "doc.badge.exclamationmark")
                } description: {
                    Text(reviewError)
                } actions: {
                    Button("Try Again") { loadReviewState() }
                        .buttonStyle(.borderedProminent)
                }
            } else if let meeting, let resolution {
                destination(resolution.destination, meeting: meeting)
            } else {
                ContentUnavailableView(
                    "Meeting Unavailable",
                    systemImage: "calendar.badge.exclamationmark",
                    description: Text("This meeting may have been deleted or its local record could not be loaded.")
                )
            }
        }
        // Every meeting destination (plan, recording, processing, review, minutes) is full screen.
        .toolbar(.hidden, for: .tabBar)
        .task(id: meeting?.id) { loadReviewState() }
    }

    private func loadReviewState() {
        guard let meeting else { return }
        do {
            let state = try reviewStore.record(for: meeting.id)
            reviewError = nil
            let current = MeetingLifecycleResolver.resolve(meeting: meeting, reviewState: state, records: services.records)
            if current.isLegacyFinalized {
                try reviewStore.bootstrapFinalization(
                    meetingID: meeting.id,
                    fingerprint: MinutesReviewContentSnapshot.make(from: meeting, records: services.records).fingerprint
                )
            }
        } catch {
            reviewError = error.localizedDescription
        }
    }

    @ViewBuilder
    private func destination(_ destination: MeetingDestination, meeting: Meeting) -> some View {
        switch destination {
        case .plan, .captureSetup:
            ScheduledMeetingDetailView(meeting: meeting)
        case .recording:
            LiveRecordingView(
                meetingId: meetingId,
                viewModel: LiveRecordingViewModel(meeting: meeting, meetingId: meetingId, modelContext: modelContext,
                                                  services: services)
            )
        case .processing:
            MeetingProcessingView(meetingId: meetingId)
        case .reviewChecklist, .finalMinutes:
            // Draft and final minutes both open the minutes document; drafts reach the
            // review checklist through its "Review and Finalize" action.
            MeetingDetailView(
                viewModel: MeetingDetailViewModel(meeting: meeting, meetingId: meetingId, modelContext: modelContext,
                                                  services: services)
            )
        }
    }
}

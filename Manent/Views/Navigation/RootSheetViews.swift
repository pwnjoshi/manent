import SwiftUI
import SwiftData

/// Ask-AI screen for one meeting, pushed from the meeting screens that offer it
public struct RootAskAISheet: View {
    @Environment(NavigationRouter.self) private var router
    @Environment(AppState.self) private var appState
    public let meetingId: UUID
    public let modelContext: ModelContext
    public let onDismiss: () -> Void
    @State private var viewModel: MeetingDetailViewModel
    
    init(meetingId: UUID, modelContext: ModelContext, services: AppEnvironment = .live,
         onDismiss: @escaping () -> Void) {
        self.meetingId = meetingId
        self.modelContext = modelContext
        self.onDismiss = onDismiss
        _viewModel = State(initialValue: MeetingDetailViewModel(meetingId: meetingId, modelContext: modelContext,
                                                                services: services))
    }
    
    public var body: some View {
        AskAIAssistantSheet(
            history: viewModel.aiChatHistory,
            onAsk: { prompt in
                viewModel.submitAIQuery(prompt) { _ in }
            },
            onSeekToCitation: { citation in
                viewModel.seekToCitation(citation)
            },
            onOpenMeeting: { citedMeetingID in
                onDismiss()
                appState.activeTab = .home
                router.navigate(to: .meetingDetail(id: citedMeetingID), in: .home)
            },
            onDismiss: { viewModel.cancelQuestion(); onDismiss() },
            meetingTitle: viewModel.headerTitle,
            isBusy: viewModel.isAnsweringQuestion,
            meeting: viewModel.meeting
        )
        .onDisappear {
                viewModel.cancelQuestion()
                viewModel.stopPlayback()
            }
    }
}

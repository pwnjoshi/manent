import SwiftUI
import SwiftData
import UIKit
import OfflineEngineKit

/// A task the user tapped the circle of, waiting for "Mark done" in the confirmation dialog.
struct VidurTaskCompletion: Identifiable {
    let id = UUID()
    let task: VidurQuickTask
    let pending: VidurPendingAction
}

/// Vidur: the on-device meeting assistant. It chats, answers from saved meetings, runs commands
/// (schedule, add or finish an action, open a meeting, start a recording, star a meeting) after
/// asking for confirmation. Answers are retrieval based: Vidur finds the matching minutes and transcript
/// passages first, then writes the reply from them. Everything runs on this iPhone.
///
/// Without `meeting` the sheet behaves as before and forwards questions to `onAsk`.
public struct AskAIAssistantSheet: View {
    @Environment(\.appEnvironment) var services
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) var modelContext
    public let meetingTitle: String
    public let history: [(prompt: String, response: AIAnswerResponse)]
    public let onAsk: (String) -> Void
    public let onSeekToCitation: (AICitation) -> Void
    public let onOpenMeeting: (UUID) -> Void
    public let onDismiss: () -> Void
    public let isBusy: Bool
    public let meeting: Meeting?

    @State var queryText: String = ""
    @State var scope: VidurSearchScope = .thisMeeting
    @State private var persistScope = true
    @State var localItems: [VidurConversationItem] = []
    /// The session key `localItems` belongs to. Nil until the sheet has loaded its conversation.
    @State var loadedKey: String?
    @State var isLocalBusy = false
    @State var answerTask: Task<Void, Never>?
    @State var assistant = VidurAssistantContext()
    @State private var showsSettings = false
    /// Keeps the screen awake while an answer is being worked out.
    @State private var wakeHold: ScreenWakeLock.Hold?
    @State var completion: VidurTaskCompletion?
    @Environment(SettingsViewModel.self) var settings: SettingsViewModel?
    @Environment(AppState.self) var appState: AppState?
    @Environment(NavigationRouter.self) var router: NavigationRouter?

    private static let bottomID = "vidurBottom"

    public init(
        history: [(prompt: String, response: AIAnswerResponse)],
        onAsk: @escaping (String) -> Void,
        onSeekToCitation: @escaping (AICitation) -> Void,
        onOpenMeeting: @escaping (UUID) -> Void = { _ in },
        onDismiss: @escaping () -> Void,
        meetingTitle: String = "this meeting",
        isBusy: Bool = false,
        meeting: Meeting? = nil
    ) {
        self.meetingTitle = meetingTitle
        self.history = history
        self.onAsk = onAsk
        self.onSeekToCitation = onSeekToCitation
        self.onOpenMeeting = onOpenMeeting
        self.onDismiss = onDismiss
        self.isBusy = isBusy
        self.meeting = meeting
    }

    var busy: Bool { isBusy || isLocalBusy }

    @MainActor var isRecordingActive: Bool { appState?.isRecordingActive ?? false }
    @MainActor var dataContext: ModelContext { meeting?.modelContext ?? modelContext }
    @MainActor var selfNames: [String] { [settings?.userProfile?.name ?? UserProfile.defaultLocalName] }

    var items: [VidurConversationItem] {
        let legacy = history.map { pair in
            VidurConversationItem(
                prompt: pair.prompt,
                answerText: pair.response.answer,
                citations: pair.response.citations.map {
                    VidurCitation(meetingID: nil, meetingTitle: meetingTitle, timestamp: $0.timestamp, quote: $0.snippet)
                },
                kind: nil, notice: nil)
        }
        return legacy + localItems
    }

    private var subtitle: String {
        guard meeting != nil else { return meetingTitle }
        switch scope {
        case .thisMeeting: return meetingTitle
        case .thisMeetingAndSeries:
            return meeting?.seriesID == nil ? "\(meetingTitle) \u{00B7} not in a series" : "\(meetingTitle) and series"
        case .allMeetings: return "All meetings"
        }
    }

    // MARK: Body

    public var body: some View {
        VStack(spacing: 0) {
            conversationScroller
            VidurComposer(
                text: $queryText, scope: scopeBinding, placeholder: inputPlaceholder,
                canSend: canSend, showsScope: meeting != nil, onSend: { sendTyped() })
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .tint(Theme.Colors.manentAccent)
        .navigationTitle("Vidur")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            // One way out, one menu. iOS 26 draws the glass behind these itself.
            ToolbarItem(placement: .topBarLeading) {
                Button(action: closeSheet) {
                    Image(systemName: "chevron.left")
                }
                .accessibilityLabel("Back")
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("Vidur").font(.headline)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newChat() } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                    }
                    Button { showsSettings = true } label: {
                        Label("Vidur settings", systemImage: "gearshape")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                VidurSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsSettings = false }
                        }
                    }
            }
        }
        .confirmationDialog(
            "Mark this action as done?",
            isPresented: Binding(get: { completion != nil }, set: { shown in if !shown { completion = nil } }),
            titleVisibility: .visible,
            presenting: completion
        ) { pending in
            Button("Mark done") { confirmCompletion(pending) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("\u{201C}\(pending.task.title)\u{201D} in \(pending.task.meetingTitle)")
        }
        .onAppear {
            scope = services.vidurPreferences.searchScope
            // A meeting that has not happened has nothing to ask about, so Vidur starts on all meetings.
            // The saved scope preference is left alone until the user picks a scope themselves.
            if meeting?.status == .scheduled, scope != .allMeetings {
                persistScope = false
                scope = .allMeetings
            }
            activateConversation()
            refreshAssistant()
            startPrewarm()
        }
        .onChange(of: scope) { _, newScope in
            if persistScope { services.vidurPreferences.searchScope = newScope }
            activateConversation()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            onDismiss()
        }
        .onChange(of: busy) { _, isBusyNow in
            if isBusyNow {
                if wakeHold == nil { wakeHold = ScreenWakeLock.shared.hold() }
            } else {
                wakeHold?.release()
                wakeHold = nil
            }
        }
        .onDisappear {
            answerTask?.cancel()
            persistConversation()
            wakeHold?.release()
            wakeHold = nil
        }
    }

    private var conversationScroller: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if items.isEmpty { emptyStateView }
                    ForEach(items) { item in
                        conversationRow(item)
                    }
                    if isBusy {
                        HStack(spacing: Spacing.sm) {
                            ProgressView()
                            Text("Working on this iPhone\u{2026}")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.lg)
                .padding(.bottom, Spacing.sm)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                guard !localItems.isEmpty else { return }
                DispatchQueue.main.async { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
            .onChange(of: localItems.last?.id) { _, newID in
                guard newID != nil else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            }
            // Words stream in a few at a time. Following them without animation avoids a stutter.
            .onChange(of: localItems.last?.answerText.count) { _, _ in
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
            .onChange(of: localItems.last?.phase == .done) { _, _ in
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }

    private var scopeBinding: Binding<VidurSearchScope> {
        Binding(get: { scope }, set: { newValue in
            persistScope = true
            scope = newValue
        })
    }

    @MainActor
    private func closeSheet() {
        onDismiss()
    }

}

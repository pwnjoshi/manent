import SwiftUI
import SwiftData

/// Dynamic root switcher between Onboarding flow and Main Tab navigation
public struct RootView: View {
    @Environment(\.appEnvironment) private var services
    @Environment(\.modelContext) private var modelContext
    @Environment(AppState.self) private var appState
    @Environment(NavigationRouter.self) private var router
    @Environment(SettingsViewModel.self) private var settingsVM
    @Environment(RecordingRecoveryCenter.self) private var recordingRecovery
    
    public init() {}
    
    public var body: some View {
        appWithRecoveryDialogs
            .preferredColorScheme(settingsVM.preferredColorScheme?.systemColorScheme)
    }

    /// Onboarding until it is finished, then the tabs, with app-wide sheets, alerts and the recovery banner.
    private var appContent: some View {
        Group {
            if !appState.hasCompletedOnboarding {
                OnboardingContainerView()
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
            } else {
                MainTabView()
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .opacity
                    ))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: appState.hasCompletedOnboarding)
        .sheet(item: Bindable(appState).activeSheet) { sheetDestination(for: $0) }
        .modifier(RootAlertModifier(appState: appState))
        .overlay(alignment: .top) { recordingRecoveryBanner }
    }

    /// What to do with a recording interrupted by a crash: recover, keep, delete, and any error.
    private var appWithRecoveryDialogs: some View {
        appContent
        .confirmationDialog(
            "Recording recovery",
            isPresented: Binding(
                get: { recordingRecovery.isPresentingPending },
                set: { if !$0 { recordingRecovery.dismissPendingPrompt() } }
            ),
            titleVisibility: .visible
        ) {
            if recordingRecovery.pending?.reason == .meetingMissing {
                Button("Recover as New Meeting") {
                    recordingRecovery.recoverPendingAsNew(modelContext: modelContext)
                }
            }
            Button("Delete Recording…", role: .destructive) {
                recordingRecovery.dismissPendingPrompt()
                recordingRecovery.isShowingDeleteConfirmation = true
            }
            Button("Keep for Later", role: .cancel) {
                recordingRecovery.dismissPendingPrompt()
            }
        } message: {
            Text(recordingRecovery.pending?.reason.message ?? "The interrupted recording needs attention.")
        }
        .alert(
            "Recording Saved",
            isPresented: Binding(
                get: { recordingRecovery.notice != nil },
                set: { if !$0 { recordingRecovery.dismissNotice() } }
            ),
            presenting: recordingRecovery.notice
        ) { notice in
            Button("Write Minutes") { openRecovered(notice, writeMinutes: true) }
            Button("Open Meeting") { openRecovered(notice, writeMinutes: false) }
            Button("Later", role: .cancel) { recordingRecovery.dismissNotice() }
        } message: { notice in
            Text(recoveredMessage(for: notice))
        }
        .alert(
            "Delete interrupted recording?",
            isPresented: Bindable(recordingRecovery).isShowingDeleteConfirmation
        ) {
            Button("Delete", role: .destructive) {
                recordingRecovery.confirmDeletePending(modelContext: modelContext)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes the recovered audio and its recovery record.")
        }
        .alert(
            "Recording recovery could not finish",
            isPresented: Binding(
                get: { recordingRecovery.errorMessage != nil },
                set: { if !$0 { recordingRecovery.errorMessage = nil } }
            )
        ) {
            Button("OK") { recordingRecovery.errorMessage = nil }
        } message: {
            Text(recordingRecovery.errorMessage ?? "Unknown recovery error")
        }
    }
    
    @ViewBuilder
    private var recordingRecoveryBanner: some View {
        if recordingRecovery.pending != nil, recordingRecovery.notice == nil {
            Button {
                recordingRecovery.presentPendingPrompt()
            } label: {
                Label("An interrupted recording needs attention", systemImage: "waveform.badge.exclamationmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
    }

    /// "Manent closed while recording Design review. The first 32 minutes are safe on this iPhone."
    private func recoveredMessage(for notice: RecoveredRecordingNotice) -> String {
        let id = notice.meetingID
        var descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        let title = (try? modelContext.fetch(descriptor).first?.title) ?? "a meeting"
        let minutes = Int((notice.duration / 60).rounded(.down))
        let safe = minutes >= 1 ? "The first \(minutes == 1 ? "minute is" : "\(minutes) minutes are")" : "What was recorded is"
        return "Manent closed while recording \(title). \(safe) safe on this iPhone."
    }

    /// Opens the recovered meeting, and starts writing its minutes when asked.
    private func openRecovered(_ notice: RecoveredRecordingNotice, writeMinutes: Bool) {
        if writeMinutes { services.autoStart.request(meetingID: notice.meetingID) }
        appState.activeTab = .home
        router.homePath = [.meetingDetail(id: notice.meetingID)]
        recordingRecovery.dismissNotice()
    }

    @ViewBuilder
    private func sheetDestination(for sheet: AppSheet) -> some View {
        switch sheet {
        case .newMeeting:
            NewMeetingSheet(viewModel: MeetingSetupViewModel(modelContext: modelContext).use(services)) { meeting in
                appState.activeSheet = nil
                if meeting.status == .recording {
                    router.navigate(to: .liveRecording(id: meeting.id), in: .home)
                }
            }
            .environment(\.modelContext, modelContext)
        case .scheduleMeeting:
            ScheduleMeetingView(viewModel: MeetingSetupViewModel(modelContext: modelContext).use(services)) { _ in
                appState.activeSheet = nil
            }
            .environment(\.modelContext, modelContext)
        case .audioImport:
            AudioImportView(viewModel: MeetingSetupViewModel(modelContext: modelContext).use(services)) { meeting in
                appState.activeSheet = nil
                router.navigate(to: .meetingDetail(id: meeting.id), in: .home)
            }
            .environment(\.modelContext, modelContext)
        case .editActionItem(let id):
            RootEditActionItemSheet(actionItemId: id, modelContext: modelContext) {
                appState.activeSheet = nil
            }
        case .exportMinutes(let id):
            RootExportMinutesSheet(meetingId: id, modelContext: modelContext, services: services) {
                appState.activeSheet = nil
            }
        case .askAIAssistant(let id):
            NavigationStack {
                RootAskAISheet(meetingId: id, modelContext: modelContext, services: services) { appState.activeSheet = nil }
            }
        }
    }
}

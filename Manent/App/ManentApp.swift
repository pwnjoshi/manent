import SwiftUI
import SwiftData
import OSLog
import Darwin
import UIKit
import UserNotifications
import OfflineEngineKit

/// App entry point: opens the SwiftData store, runs startup recovery and hosts the root view.
@main
struct ManentApp: App {
    @UIApplicationDelegateAdaptor(ManentAppDelegate.self) private var appDelegate
    @State private var container: ModelContainer?
    @State private var startupError: String?
    @State private var deletionRecoveryComplete: Bool
    @State private var deletionRecoveryError: String?
    @State private var appState: AppState
    @State private var router: NavigationRouter
    @State private var settingsVM: SettingsViewModel
    @State private var recordingRecovery: RecordingRecoveryCenter
    /// The composition root: every service the app runs with, handed down through the environment.
    @State private var services: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase
    
    init() {
        let initializedContainer: ModelContainer?
        var initializationError: String?
        do {
            initializedContainer = try ModelContainerFactory.createProductionContainer()
        } catch {
            initializedContainer = nil
            initializationError = Self.startupFailureReference(error)
        }
        _container = State(initialValue: initializedContainer)
        _startupError = State(initialValue: initializationError)
        let deletionJournal = UserContentInventory.live().journalURL
        _deletionRecoveryComplete = State(initialValue: !FileManager.default.fileExists(atPath: deletionJournal.path))
        _deletionRecoveryError = State(initialValue: nil)
        
        let state = AppState()
        let navRouter = NavigationRouter()
        let settings = SettingsViewModel()
        
        _appState = State(initialValue: state)
        _router = State(initialValue: navRouter)
        _settingsVM = State(initialValue: settings)
        _recordingRecovery = State(initialValue: RecordingRecoveryCenter())
        let services = AppEnvironment.live
        _services = State(initialValue: services)
        VidurTieredAnswerService.use(engine: services.vidurEngine, models: services.models)
        // Persistence reports a failed save of the person's edit; the app decides how to show it.
        UserEditSaveFailure.report = { SaveFailureAlert.present() }
        if AppDiagnostics.requested("--diagnose-storage") {
            // Content-free verification of the actual production store open.
            let commit = Bundle.main.object(forInfoDictionaryKey: "ManentBuildCommit") as? String ?? "unknown"
            print("MANENT_STORAGE_READY \(initializedContainer != nil) commit=\(commit)")
            fflush(stdout)
        }
    }
    
    var body: some Scene {
        WindowGroup {
            Group {
                if let container {
                    Group {
                        if !deletionRecoveryComplete {
                            VStack(spacing: 16) {
                                if let deletionRecoveryError {
                                    Image(systemName: "externaldrive.badge.exclamationmark").font(.largeTitle)
                                    Text("Local data erasure is incomplete").font(.title2)
                                    Text(deletionRecoveryError).font(.caption).multilineTextAlignment(.center)
                                    Button("Retry Erasure") { Task { await resumeDeletion(using: container) } }
                                        .buttonStyle(.borderedProminent)
                                } else {
                                    ProgressView("Finishing local data erasure…")
                                }
                            }
                            .padding()
                        } else if AppDiagnostics.requested("--offline-benchmark") {
                            NavigationStack { OfflineBenchmarkView() }
                        } else if AppDiagnostics.requested("--offline-pipeline-smoke") {
                            OfflinePipelineSmokeView()
                        } else if AppDiagnostics.requested("--offline-hindi-smoke") {
                            HindiPipelineSmokeView()
                        } else if AppDiagnostics.requested("--offline-evaluation") {
                            EvaluationRunView()
                        } else {
                            appContent
                        }
                    }
                    .modelContainer(container)
                    .environment(\.appEnvironment, services)
                } else {
                    VStack(spacing: 20) {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                            .font(.largeTitle)
                        Text("Unable to open your meetings").font(.title2)
                        Text("Your saved data has been kept. Retry opening it, or share the error below for support.")
                        if let startupError {
                            Text("Reference: \(startupError)")
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Button("Retry") {
                            do {
                                container = try ModelContainerFactory.createProductionContainer()
                                startupError = nil
                            } catch {
                                startupError = Self.startupFailureReference(error)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .multilineTextAlignment(.center)
                    .padding()
                }
            }
                .task(id: container != nil) {
                    guard let container else {
                        OfflineAnalysisBackgroundScheduler.useApplicationContainer(nil, services: services)
                        return
                    }
                    await resumeDeletion(using: container)
                    if deletionRecoveryComplete {
                        OfflineAnalysisBackgroundScheduler.useApplicationContainer(container, services: services)
                        recordingRecovery.run(modelContext: container.mainContext)
                        // Development builds: a PC can open or reprocess a meeting by launching the app with
                        // MANENT_DIAG_MEETING (see DiagnosticMeetingLauncher).
                        await DiagnosticMeetingLauncher.runIfRequested(container: container, services: services,
                                                                       appState: appState,
                                                                       router: router)
                    }
                }
                .environment(appState)
                .environment(router)
                .environment(settingsVM)
                .environment(recordingRecovery)
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.protectedDataDidBecomeAvailableNotification
                )) { _ in
                    guard let container else { return }
                    recordingRecovery.run(modelContext: container.mainContext)
                }
                .onOpenURL { url in
                    _ = router.handleDeepLink(url: url, appState: appState)
                }
                .onReceive(appDelegate.$completedMeetingID.compactMap { $0 }) { id in
                    guard let container else { return }
                    let descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
                    guard let count = try? container.mainContext.fetchCount(descriptor), count > 0 else { return }
                    appState.activeTab = .home
                    router.homePath = [.meetingDetail(id: id)]
                }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                settingsVM.recalculateStorageUsage()
                if let container {
                    // Repeating meetings: create the next scheduled occurrence once it is due.
                    _ = try? MeetingOccurrenceScheduler.generateDueOccurrences(context: container.mainContext)
                    // Clears minutes topics that earlier versions copied into later series meetings.
                    PlannedAgenda.repairCopiedAgendas(context: container.mainContext)
                    if AnalysisCoordinator.needsPromptExampleRepair {
                        services.analysisCoordinator(context: container.mainContext).repairPromptExampleLeaks()
                    }
                }
            case .background:
                if container != nil, appState.hasCompletedOnboarding {
                    OfflineAnalysisBackgroundScheduler.scheduleInitialSetup()
                }
            case .inactive:
                break
            @unknown default:
                break
            }
        }
    }

    /// Logs why the store could not open (error domain and code only, never content) and returns the
    /// same short reference for the person to quote to support.
    private static func startupFailureReference(_ error: Error) -> String {
        let nsError = error as NSError
        Logger(subsystem: AppLog.subsystem, category: "Persistence")
            .error("Store initialization failed domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
        return "\(nsError.domain) \(nsError.code)"
    }

    @MainActor
    private func resumeDeletion(using container: ModelContainer) async {
        deletionRecoveryError = nil
        do {
            _ = try await services.deletionCoordinator(modelContext: container.mainContext).resumePendingDeletionIfNeeded()
            deletionRecoveryComplete = true
        } catch {
            deletionRecoveryComplete = false
            deletionRecoveryError = error.localizedDescription
        }
    }

    @ViewBuilder
    private var appContent: some View {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-profile-long") {
            profileVisualFixture()
        } else if ProcessInfo.processInfo.arguments.contains("--ui-home-populated") {
            homeVisualFixture()
        } else if ProcessInfo.processInfo.arguments.contains("--ui-meeting-review") {
            meetingVisualFixture(.review)
        } else if ProcessInfo.processInfo.arguments.contains("--ui-meeting-draft") {
            meetingVisualFixture(.draft)
        } else if ProcessInfo.processInfo.arguments.contains("--ui-meeting-finalized") {
            meetingVisualFixture(.finalized)
        } else if ProcessInfo.processInfo.arguments.contains("--ui-minutes-sent") {
            MinutesSentFixtureView()
        } else if ProcessInfo.processInfo.arguments.contains("--ui-recording-finish") {
            recordingVisualFixture(paused: true, showsFinishConfirmation: true)
        } else if ProcessInfo.processInfo.arguments.contains("--ui-recording-paused") {
            recordingVisualFixture(paused: true)
        } else if ProcessInfo.processInfo.arguments.contains("--ui-recording-active") {
            recordingVisualFixture(paused: false)
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }
}

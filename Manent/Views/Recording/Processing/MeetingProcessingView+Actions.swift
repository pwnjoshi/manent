import SwiftUI
import SwiftData
import OfflineEngineKit
import Darwin
import UserNotifications

extension MeetingProcessingView {
    // MARK: State

    var modelsRequired: Bool {
        viewModel.modelStatuses.contains { $0.readiness != .ready }
    }

    private var missingModelBytes: Int64 {
        viewModel.modelStatuses.filter { $0.readiness != .ready }
            .reduce(Int64(0)) { $0 + $1.profile.downloadBytes }
    }

    var missingModelSize: String { formattedBytes(missingModelBytes) }

    func formattedBytes(_ bytes: Int64) -> String { Formatters.bytes(bytes) }

    @ViewBuilder
    func recoveryButton(for failure: AnalysisFailure) -> some View {
        switch failure.recoveryAction {
        case .repairModels:
            Button("Repair Models") { requestDownload() }
        case .changeLanguage:
            Button("Change Language") { processingError = "Choose the recording language in Settings, then tap Retry." }
        case .openTranscript:
            Button("Open Transcript") { showsTranscript = true }
        case .processNow, .retry:
            Button("Retry") { start() }
        case .returnToMeetings:
            Button("Return to Meetings") { dismiss() }
        }
    }

    var isReadyForReview: Bool {
        meeting?.analysisPhase == .completed && meeting?.summary != nil
    }

    var activeStep: Int {
        if downloading { return 0 }
        if !busy, OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meetingId),
           OfflineAnalysisBackgroundScheduler.stage(for: meetingId) == nil { return 0 }
        if !busy, let stage = OfflineAnalysisBackgroundScheduler.stage(for: meetingId) {
            switch stage {
            case .transcription: return 1
            case .speakers: return 2
            case .analysis: return 3
            case .completed: return 4
            }
        }
        if busy {
            switch viewModel.currentStep {
            case .initial: return 0
            case .audio: return 1
            case .diarization: return 2
            case .summarization: return 3
            case .actions: return 4
            case .completed: return 5
            }
        }
        switch meeting?.analysisPhase {
        case .transcription: return 1
        case .speakers: return 2
        case .speakerReview, .analysis: return 3
        case .completed: return 5
        default: return -1
        }
    }

    func saveMeetingTitle() {
        let title = meetingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let meeting, !title.isEmpty else { return }
        let previousTitle = meeting.title
        meeting.title = title
        do { try modelContext.save() }
        catch {
            meeting.title = previousTitle
            processingError = error.localizedDescription
        }
    }

    /// Processing continues after this screen closes (and, on iOS 26, after the app
    /// is backgrounded). Only the notification permission is requested here, so the
    /// person hears when the minutes are ready.
    func queueAnalysis() {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            dismiss()
        }
    }

    /// Starts the run once after a finished recording. It never downloads models: when
    /// models are missing the "Models Required" card keeps the explicit download button.
    func startAutomaticallyIfEligible() {
        guard !busy, !isRunning, !isReadyForReview, !modelsRequired,
              !services.continuedRun.hasActiveRun else { return }
        let job = viewModel.jobSnapshot?.state
        guard viewModel.jobSnapshot?.failure == nil,
              job == nil || job == .queued || job == .verifying else { return }
        guard meeting?.analysisState == nil || meeting?.analysisPhase == .ready else { return }
        start()
    }

    func requestDownload(speakersOnly: Bool = false) {
        guard !busy, !checkingModels else { return }
        checkingModels = true
        processingError = nil
        Task { @MainActor in
            defer { checkingModels = false }
            do {
                try viewModel.prepareForProduction(context: modelContext, settings: settings, services: services)
                missingModels = try await viewModel.missingOfflineModels(speakersOnly: speakersOnly)
                storageCapacity = try await viewModel.modelStorageCapacity(speakersOnly: speakersOnly)
                guard !missingModels.isEmpty else {
                    start(speakersOnly: speakersOnly)
                    return
                }
                guard storageCapacity?.hasEnoughSpace == true else {
                    let shortage = storageCapacity?.shortageBytes ?? 0
                    processingError = "Not enough storage. Free exactly \(formattedBytes(shortage)), then tap Resume."
                    return
                }
                switch DownloadAccessPolicy.decision(for: missingModelBytes, connectivity: connectivity.snapshot) {
                case .offline:
                    downloadPaused = true
                    viewModel.markModelDownloadPaused()
                    processingError = "Connect to the internet, then tap Retry. Your partial downloads are saved."
                case .confirmCellular:
                    pendingDownloadSpeakersOnly = speakersOnly
                    showsCellularConfirmation = true
                case .allow:
                    start(download: true, speakersOnly: speakersOnly)
                }
            } catch {
                if connectivity.snapshot.kind == .offline {
                    downloadPaused = true
                    processingError = "Connect to the internet, then tap Retry. Your partial downloads are saved."
                } else {
                    processingError = error.localizedDescription
                }
            }
        }
    }

    private func isNetworkInterruption(_ error: Error) -> Bool {
        connectivity.snapshot.kind == .offline || error is URLError || (error as NSError).domain == NSURLErrorDomain
    }

    func refreshStorageCapacity(speakersOnly: Bool = false) async {
        storageCapacity = try? await viewModel.modelStorageCapacity(speakersOnly: speakersOnly)
    }

    func start(download: Bool = false, speakersOnly: Bool = false) {
        guard !busy else { return }
        guard !OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meetingId) else {
            processingError = "This meeting is already processing. Follow its progress above."
            return
        }
        guard !services.continuedRun.hasActiveRun else {
            processingError = "Another meeting is processing. This one can start when it finishes."
            return
        }
        OfflineAnalysisBackgroundScheduler.remove(meetingID: meetingId)
        busy = true
        preparingSpeakers = speakersOnly
        processingError = nil
        let id = meetingId
        viewModel.onOfflineStageChanged = { stage in
            services.continuedRun.report(stage, meetingID: id)
        }
        // The run belongs to the app, not this screen: leaving the screen or the app
        // does not stop it. Pause, or Stop in the iOS Live Activity, does.
        let work: @MainActor () async -> Bool = {
            await runAnalysis(download: download, speakersOnly: speakersOnly)
        }
        guard let task = services.continuedRun.start(meetingID: id, title: meeting?.title ?? "Meeting minutes",
                                                          work: work) else {
            busy = false
            preparingSpeakers = false
            processingError = "Another meeting is processing. This one can start when it finishes."
            return
        }
        operation = task
    }

    /// One processing run: check the models, download them when allowed, then name the voices or
    /// write the minutes. Returns false when the run stopped early (models missing, paused or failed).
    @MainActor
    private func runAnalysis(download: Bool, speakersOnly: Bool) async -> Bool {
        // Covers the model download too; the coordinator holds its own lock while the meeting is processed.
        let wake = ScreenWakeLock.shared.hold()
        defer {
            busy = false
            preparingSpeakers = false
            downloading = false
            wake.release()
        }
        do {
            try viewModel.prepareForProduction(context: modelContext, settings: settings, services: services)
            missingModels = try await viewModel.missingOfflineModels(speakersOnly: speakersOnly)
            if !missingModels.isEmpty {
                guard download else { return false }
                try await downloadMissingModels(speakersOnly: speakersOnly)
            }
            try Task.checkCancellation()
            if speakersOnly {
                try await viewModel.prepareSpeakerReview()
                showsNameSpeakers = true
            } else {
                try await viewModel.startPipeline()
            }
            return true
        } catch is CancellationError {
            downloadPaused = downloading
            if downloading { viewModel.markModelDownloadPaused() }
            processingError = "Paused. Your audio, completed steps, and partial model downloads are saved. Tap Resume when you return."
        } catch {
            reportRunFailure(error)
        }
        return false
    }

    /// Downloads the missing models, showing progress, then checks what is still missing.
    @MainActor
    private func downloadMissingModels(speakersOnly: Bool) async throws {
        downloading = true
        downloadPaused = false
        downloadProgress = nil
        try await viewModel.downloadAndContinueModels(speakersOnly: speakersOnly) { aggregate in
            Task { @MainActor in
                guard aggregate.downloadedBytes >= (downloadProgress?.downloadedBytes ?? 0) else { return }
                downloadProgress = aggregate
            }
        }
        missingModels = try await viewModel.missingOfflineModels(speakersOnly: speakersOnly)
        storageCapacity = try? await viewModel.modelStorageCapacity(speakersOnly: speakersOnly)
        downloading = false
    }

    /// Shows why a run failed: a paused download after a network drop, or the job's own failure message.
    @MainActor
    private func reportRunFailure(_ error: Error) {
        if downloading && isNetworkInterruption(error) {
            downloadPaused = true
            viewModel.markModelDownloadPaused()
            processingError = connectivity.snapshot.kind == .offline
                ? "Connect to the internet, then tap Retry. Your partial downloads are saved."
                : "The network connection was interrupted. Tap Resume; your partial downloads are saved."
        } else {
            processingError = viewModel.jobSnapshot?.failure?.message
                ?? (error as? AnalysisCoordinatorError)?.errorDescription
                ?? (error as? AnalysisJobStoreError)?.errorDescription
                ?? error.localizedDescription
        }
    }
}

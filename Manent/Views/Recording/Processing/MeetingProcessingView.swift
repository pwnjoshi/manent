import SwiftUI
import SwiftData
import OfflineEngineKit
import Darwin
import UserNotifications

/// Progress of one stage row on the processing screen.
private enum ProcessingStageState {
    case done
    case working
    case waiting
}

/// A stage shown on the processing screen, covering pipeline steps `first` through `last`.
private struct ProcessingStageRow: Identifiable {
    let title: String
    let first: Int
    let last: Int
    var id: Int { first }
}

/// Post-recording "Writing minutes" screen. It shows honest progress while the on-device
/// minutes are written and offers the next steps. When the minutes exist it opens the minutes document.
public struct MeetingProcessingView: View {
    @Environment(\.appEnvironment) var services
    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    @Environment(SettingsViewModel.self) var settings
    @State private var showsVidur = false
    @Environment(\.scenePhase) var scenePhase
    @Query var meetings: [Meeting]
    @State var showsNameSpeakers = false
    @State private var showsPeople = false
    @State private var showsRename = false
    @State var meetingTitleDraft = ""
    @State var preparingSpeakers = false
    @State private var showsMinutes = false
    @State var showsTranscript = false
    @State var processingError: String?
    @State var viewModel: ProcessingPipelineViewModel
    @State var missingModels: [ModelProfile] = []
    @State var operation: Task<Void, Never>?
    @State var busy = false
    @State var downloadProgress: ModelDownloadProgress?
    @State var downloading = false
    @State var downloadPaused = false
    @State var storageCapacity: ModelStorageCapacity?
    var connectivity: ConnectivityMonitor { services.connectivity }
    @State var showsCellularConfirmation = false
    @State var pendingDownloadSpeakersOnly = false
    @State var checkingModels = false
    /// True from arrival after a finished recording until the automatic start has been decided.
    @State private var autoStartInFlight = false
    public let meetingId: UUID

    public init(meetingId: UUID, viewModel: ProcessingPipelineViewModel? = nil) {
        self.meetingId = meetingId
        // Only this meeting: an unfiltered query would redraw the screen whenever any meeting changes.
        _meetings = Query(filter: #Predicate<Meeting> { $0.id == meetingId })
        self._viewModel = State(initialValue: viewModel ?? ProcessingPipelineViewModel(meetingId: meetingId))
    }

    public init(viewModel: ProcessingPipelineViewModel, meetingId: UUID? = nil) {
        self.meetingId = meetingId ?? UUID()
        self._viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    VStack(alignment: .leading, spacing: 20) {
                        statusCard
                        if busy || OfflineAnalysisBackgroundScheduler.status(for: meetingId) != nil {
                            progressSection
                        }
                        nextSection
                    }
                }
                if let processingError {
                    Text(processingError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if meeting != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Vidur", systemImage: "sparkles") {
                        showsVidur = true
                    }.labelStyle(.iconOnly)
                }
            }
        }
        .tint(Theme.Colors.manentAccent)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationDestination(isPresented: $showsVidur) {
            RootAskAISheet(meetingId: meetingId, modelContext: modelContext, services: services) { showsVidur = false }
        }
        .navigationDestination(isPresented: $showsMinutes) {
            if let meeting {
                MeetingDetailView(
                    viewModel: MeetingDetailViewModel(meeting: meeting, meetingId: meetingId, modelContext: modelContext,
                                                      services: services)
                )
            }
        }
        .navigationDestination(isPresented: $showsTranscript) {
            MeetingTranscriptScreen(meetingId: meetingId)
        }
        .sheet(isPresented: $showsNameSpeakers) {
            if let meeting {
                NameSpeakersView(meeting: meeting)
                    .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showsPeople) {
            if let meeting {
                NavigationStack { MeetingPeopleScreen(meeting: meeting, showsCloseButton: true) }
                    .presentationDragIndicator(.visible)
            }
        }
        .alert("Rename Meeting", isPresented: $showsRename) {
            TextField("Meeting title", text: $meetingTitleDraft)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveMeetingTitle() }
                .disabled(meetingTitleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert("Download \(missingModelSize) using cellular data?", isPresented: $showsCellularConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Download") {
                start(download: true, speakersOnly: pendingDownloadSpeakersOnly)
            }
        } message: {
            Text("Carrier charges may apply. The download starts only after you confirm.")
        }
        .task { @MainActor in
            viewModel.onNavigateToDetail = { id in
                OfflineAnalysisBackgroundScheduler.remove(meetingID: id)
            }
            // Opening this screen verifies local readiness but never starts a
            // model download or meeting analysis without an explicit tap. A run that
            // is already processing this meeting owns its job record; leave it alone.
            // Arriving from a finished recording starts processing once, below. The request
            // is consumed here so a later reopen of this screen never starts a run.
            let wantsAutoStart = services.autoStart.consume(meetingID: meetingId)
            guard !OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meetingId) else { return }
            checkingModels = true
            autoStartInFlight = wantsAutoStart
            defer {
                checkingModels = false
                autoStartInFlight = false
            }
            do {
                try viewModel.prepareForProduction(context: modelContext, settings: settings, services: services)
                _ = try await viewModel.refreshAnalysisState()
                if viewModel.jobSnapshot?.state == .downloading {
                    downloadPaused = true
                    viewModel.markModelDownloadPaused()
                }
                await refreshStorageCapacity()
                processingError = viewModel.jobSnapshot?.failure?.message
                if wantsAutoStart {
                    // The screen left before the check finished: keep the request for its return.
                    if Task.isCancelled {
                        services.autoStart.request(meetingID: meetingId)
                    } else {
                        startAutomaticallyIfEligible()
                    }
                }
            } catch is CancellationError {
                if wantsAutoStart { services.autoStart.request(meetingID: meetingId) }
            } catch {
                processingError = (error as? AnalysisCoordinatorError)?.errorDescription
                    ?? (error as? AnalysisJobStoreError)?.errorDescription
                    ?? AnalysisFailure.stable(.processingFailed).message
            }
        }
        // The run outlives this screen and keeps its own hold on the wake lock.
        .onDisappear { ScreenWakeLock.shared.allowSleep() }
    }

    var meeting: Meeting? { meetings.first { $0.id == meetingId } }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                meetingTitleDraft = meeting?.title ?? ""
                showsRename = true
            } label: {
                Text(meeting?.title ?? "Quick meeting")
                    .font(.title.bold())
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .disabled(meeting == nil)
            .accessibilityHint("Rename this meeting")
            if let meeting {
                Text(subtitle(for: meeting))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    MeetingSeriesMenu(meeting: meeting) { processingError = $0 }
                    peoplePill
                }
                .padding(.top, 2)
            }
        }
    }

    /// Opens the people editor. People is edited here, so it is not repeated in a menu.
    private var peoplePill: some View {
        Button { showsPeople = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.2").font(.caption)
                Text("People")
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
        }
        .accessibilityHint("Edit who was in this meeting")
    }

    private func subtitle(for meeting: Meeting) -> String {
        var parts = [meeting.createdAt.formatted(date: .abbreviated, time: .shortened)]
        if meeting.duration >= 30 {
            parts.append("\(max(1, Int((meeting.duration / 60).rounded()))) min")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    // MARK: Status card

    var isRunning: Bool {
        busy || OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meetingId)
    }

    private func panel<Content: View>(highlight: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 20)
            .background {
                if highlight {
                    RoundedRectangle(cornerRadius: Spacing.Radius.cardLarge, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Theme.Colors.manentAccent.opacity(0.10), Color(hex: "#0A84FF").opacity(0.10)],
                            startPoint: .leading, endPoint: .trailing))
                } else {
                    RoundedRectangle(cornerRadius: Spacing.Radius.cardLarge, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))
                }
            }
    }

    /// True when the last run stopped with an error.
    private var isFailed: Bool {
        viewModel.jobSnapshot?.failure != nil || meeting?.analysisPhase == .failed
    }

    private var runningProgress: Double {
        if downloading { return downloadProgress?.fraction ?? 0 }
        if busy { return max(0, min(1, viewModel.overallProgress)) }
        return Double(max(activeStep, 0)) / 5.0
    }

    private var runningTitle: String {
        if downloading {
            return "Downloading \(downloadProgress?.currentModelName ?? "on-device models")\u{2026}"
        }
        switch activeStep {
        case ..<1: return preparingSpeakers ? "Preparing speaker review\u{2026}" : "Getting ready\u{2026}"
        case 1: return "Writing the transcript\u{2026}"
        case 2: return "Finding speakers\u{2026}"
        default: return "Writing minutes\u{2026}"
        }
    }

    private var downloadDetailText: String {
        guard downloading, let progress = downloadProgress else { return "Audio and text stay on this iPhone." }
        let downloaded = Formatters.bytes(progress.downloadedBytes)
        let total = Formatters.bytes(progress.totalBytes)
        return "\(downloaded) of \(total) \u{00B7} \(Int((progress.fraction * 100).rounded()))%"
    }

    private func progressRing(_ value: Double) -> some View {
        ZStack {
            Circle().stroke(Theme.Colors.manentAccent.opacity(0.18), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(0.05, min(1, value)))
                .stroke(Theme.Colors.manentAccent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 44, height: 44)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var statusCard: some View {
        if checkingModels {
            panel {
                Text("Verifying on-device models").font(.title3.bold())
                ProgressView()
                Text("Checking each required model before processing starts.").foregroundStyle(.secondary)
            }
        } else if busy {
            panel(highlight: true) {
                runningHeader(detail: downloadDetailText)
                draftMinutesRow
                if preparingSpeakers {
                    Button("Pause speaker review", systemImage: "pause.fill") { operation?.cancel() }
                } else {
                    HStack {
                        Button("Keep in Background", systemImage: "clock") { queueAnalysis() }
                        Spacer()
                        Button("Pause", systemImage: "pause.fill") { operation?.cancel() }
                    }
                }
            }
        } else if let backgroundStatus = OfflineAnalysisBackgroundScheduler.status(for: meetingId) {
            panel(highlight: true) {
                runningHeader(detail: backgroundStatus)
                draftMinutesRow
                if services.continuedRun.isRunning(meetingID: meetingId) {
                    Button("Pause", systemImage: "pause.fill") {
                        services.continuedRun.cancel(meetingID: meetingId)
                    }
                }
            }
        } else if viewModel.jobSnapshot?.state == .queued {
            panel {
                Text(autoStartInFlight ? "Starting\u{2026}" : "Queued").font(.title3.bold())
                Text("Your recording is saved and ready for on-device processing.")
                    .foregroundStyle(.secondary)
            }
        } else if modelsRequired {
            modelsRequiredPanel
        } else if viewModel.jobSnapshot?.state == .paused {
            panel {
                Text("Processing paused").font(.title3.bold())
                Text("Your recording and completed steps are saved.").foregroundStyle(.secondary)
                Button("Retry") { start() }
                    .buttonStyle(.borderedProminent)
            }
        } else if let failure = viewModel.jobSnapshot?.failure {
            failurePanel(message: failure.message) { recoveryButton(for: failure) }
        } else if viewModel.jobSnapshot?.state == .speakerReview || meeting?.analysisPhase == .speakerReview {
            panel {
                Text("Who said what?").font(.title3.bold())
                Text(viewModel.jobSnapshot?.warning ?? "Assign detected voices, or continue with unnamed speakers.")
                    .foregroundStyle(.secondary)
                Button("Name the Voices") { showsNameSpeakers = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if isReadyForReview {
            panel(highlight: true) {
                Text("Minutes are ready").font(.title3.bold())
                Text("Review the draft before you share it.").foregroundStyle(.secondary)
                Button("Open Minutes") { showsMinutes = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            savedRecordingPanel
        }
    }

    /// Which models are missing, how much space they need, and the download button.
    private var modelsRequiredPanel: some View {
        panel {
            Text(downloadPaused ? "Download Paused" : "Models Required").font(.title3.bold())
            if connectivity.snapshot.kind == .offline {
                Text("Connect to the internet to download or repair the required on-device models.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Download or repair these on-device models before processing:")
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.modelStatuses.filter { $0.readiness != .ready }) { status in
                HStack {
                    Text(ModelDownloadProgressAccumulator.friendlyName(for: status.profile.id))
                    Spacer()
                    Text(Formatters.bytes(status.profile.downloadBytes))
                        .foregroundStyle(.secondary)
                }
                if case .corrupt(let reason) = status.readiness {
                    Text(reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Total download: \(missingModelSize)")
                .font(.subheadline.weight(.semibold))
            if let storageCapacity {
                LabeledContent("Required free space", value: formattedBytes(storageCapacity.requiredFreeBytes))
                LabeledContent("Available", value: formattedBytes(storageCapacity.availableBytes))
                if !storageCapacity.hasEnoughSpace {
                    Text("Free exactly \(formattedBytes(storageCapacity.shortageBytes)) before downloading.")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                    NavigationLink("Manage Models") { OfflineAnalysisModelsView() }
                    NavigationLink("Storage and Cache") {
                        Form { SettingsStorageAndCacheSection(viewModel: settings) }
                            .navigationTitle("Storage and Cache")
                    }
                }
            }
            if connectivity.snapshot.isConstrained {
                Text("Low Data Mode is on. iOS may pause this download; verified chunks are saved for Resume.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button(connectivity.snapshot.kind == .offline ? "Retry" : (downloadPaused ? "Resume" : "Download & Continue")) {
                requestDownload()
            }
            .buttonStyle(.borderedProminent)
            .disabled(storageCapacity?.hasEnoughSpace == false)
        }
    }

    /// The recording is saved but no minutes are being written: failed, paused or not started.
    @ViewBuilder
    private var savedRecordingPanel: some View {
        if meeting?.analysisPhase == .failed {
            failurePanel(message: processingError ?? "Something stopped the minutes from being written.") {
                EmptyView()
            }
        } else {
            panel {
                if meeting?.analysisPhase == .paused {
                    Text("Processing paused")
                        .font(.title3.bold())
                    Text(processingError ?? "Your audio is saved. You can continue from the last completed step.")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Recording saved").font(.title3.bold())
                    Text("Your audio is saved on this iPhone. Generate minutes when you are ready.")
                        .foregroundStyle(.secondary)
                }
                if meeting?.analysisPhase != .speakerReview && meeting?.analysisPhase != .completed {
                    Button("Detect Voices", systemImage: "waveform") {
                        if modelsRequired { requestDownload(speakersOnly: true) }
                        else { start(speakersOnly: true) }
                    }
                }
            }
        }
    }

    /// Red "Couldn't finish the minutes" card. The recording and transcript stay safe;
    /// the bottom button tries again and Open Transcript is offered when there is one.
    private func failurePanel<Extra: View>(message: String, @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text("Couldn\u{2019}t finish the minutes")
                    .font(.headline)
                    .foregroundStyle(.red)
            }
            Text("The recording and transcript are safe. \(message)")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            extra()
            if !(meeting?.transcriptSegments.isEmpty ?? true) {
                Button("Open Transcript") { showsTranscript = true }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: Spacing.Radius.cardLarge, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func runningHeader(detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            progressRing(runningProgress)
            VStack(alignment: .leading, spacing: 4) {
                Text(runningTitle).font(.headline)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        Capsule()
            .fill(Theme.Colors.manentAccent.opacity(0.15))
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { bar in
                    Capsule()
                        .fill(Theme.Colors.manentAccent)
                        .frame(width: bar.size.width * max(0, min(1, runningProgress)))
                }
            }
            .padding(.top, 4)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue("\(Int((runningProgress * 100).rounded())) percent")
        if downloading {
            Text("You can leave this screen while Manent stays open. If iOS pauses the foreground download, verified chunks resume when you tap Resume.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            // With the screen locked iOS moves the run to the background, which is slower and skips model steps.
            Label("Keep Manent open to finish faster", systemImage: "iphone")
                .font(.footnote.weight(.semibold))
            Text("You can close the app. We\u{2019}ll notify you when it\u{2019}s ready.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Draft minutes are shown as soon as the transcript rules or a model pass produce them; later passes
    /// keep improving the same minutes while this row is up.
    @ViewBuilder
    private var draftMinutesRow: some View {
        if let meeting, DraftMinutesState.isImproving(meeting) {
            Divider()
            ImprovingMinutesLine(detail: "A first draft is ready. It updates as each step finishes.")
            Button("Open Draft", systemImage: "doc.text") { showsMinutes = true }
                .buttonStyle(.bordered)
        }
    }

    // MARK: Progress

    private var voiceRows: [MeetingVoiceRow] {
        guard let meeting else { return [] }
        return MeetingPeopleEditor.voices(in: meeting, record: services.records.record(for: meeting.id))
    }

    private var stageRows: [ProcessingStageRow] {
        var rows = [
            ProcessingStageRow(title: "Transcript", first: 1, last: 1),
            ProcessingStageRow(title: "Speakers found", first: 2, last: 2)
        ]
        if !preparingSpeakers {
            rows.append(ProcessingStageRow(title: "Minutes, decisions, actions", first: 3, last: 4))
        }
        return rows
    }

    private func stageState(_ row: ProcessingStageRow) -> ProcessingStageState {
        if activeStep > row.last { return .done }
        if isRunning && activeStep >= row.first { return .working }
        return .waiting
    }

    private func stageDetail(_ row: ProcessingStageRow, state: ProcessingStageState) -> String {
        switch state {
        case .working: return "Working"
        case .waiting: return "Waiting"
        case .done:
            if row.first == 2 {
                let count = voiceRows.count
                return count > 0 ? (count == 1 ? "1 voice" : "\(count) voices") : "Done"
            }
            return "Done"
        }
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Progress").font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 16)
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
                        .frame(width: 36)
                    Text("Recording saved").font(.body)
                    Spacer(minLength: 8)
                    if let meeting, meeting.duration >= 30 {
                        Text("\(max(1, Int((meeting.duration / 60).rounded()))) min")
                            .font(.body).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 52)
                .accessibilityElement(children: .combine)
                ForEach(stageRows) { row in
                    Divider().padding(.leading, 52)
                    let state = stageState(row)
                    HStack(spacing: 16) {
                        Image(systemName: state == .done ? "checkmark.circle.fill" : (state == .working ? "circle.dotted" : "circle"))
                            .font(.title3)
                            .foregroundStyle(state == .done ? Color.green : (state == .working ? Theme.Colors.manentAccent : Color.secondary))
                            .frame(width: 36)
                        Text(row.title).font(.body)
                        Spacer(minLength: 8)
                        Text(stageDetail(row, state: state))
                            .font(.body)
                            .foregroundStyle(state == .working ? Theme.Colors.manentAccent : Color.secondary)
                    }
                    .frame(minHeight: 52)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 16)
            .recordCardBackground()
        }
    }

    // MARK: Next

    @ViewBuilder
    private var nextSection: some View {
        let rows = voiceRows
        let unnamed = rows.filter { $0.assignedPersonID == nil }.count
        let canNameVoices = unnamed > 0 && (activeStep >= 3 || isReadyForReview)
        let showsTranscriptRow = meeting?.resolvedAudioFileURL != nil || !(meeting?.transcriptSegments.isEmpty ?? true)
        if canNameVoices || showsTranscriptRow {
            VStack(alignment: .leading, spacing: 10) {
                Text("Next").font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.leading, 16)
                VStack(spacing: 0) {
                    if canNameVoices {
                        nextRow(
                            icon: "person.2.fill",
                            title: unnamed == 1 ? "Name the voice" : "Name the \(unnamed) voices",
                            detail: "So minutes show who decided what",
                            tint: Theme.Colors.manentAccent
                        ) { showsNameSpeakers = true }
                    }
                    if canNameVoices && showsTranscriptRow { Divider().padding(.leading, 68) }
                    if showsTranscriptRow {
                        nextRow(
                            icon: "doc.text",
                            title: "Transcript and audio",
                            detail: "Read and play the recording",
                            tint: Color.primary
                        ) { showsTranscript = true }
                        .disabled(busy)
                    }
                }
                .recordCardBackground()
            }
        }
    }

    private func nextRow(icon: String, title: String, detail: String, tint: Color,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title3).foregroundStyle(tint).frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(tint)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bottomBar: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let backgroundRunning = OfflineAnalysisBackgroundScheduler.isRunning(meetingID: meetingId)
            let queued = OfflineAnalysisBackgroundScheduler.status(for: meetingId) != nil
                || viewModel.jobSnapshot?.state == .queued
            if !busy && !backgroundRunning && !autoStartInFlight {
                Button {
                    if isReadyForReview { showsMinutes = true }
                    else if modelsRequired { requestDownload() }
                    else { start() }
                } label: {
                    Text(isReadyForReview ? "Open Minutes" :
                         (modelsRequired ? "Download & Continue" :
                          (isFailed ? "Try Again" : (queued ? "Resume Processing" : "Generate Minutes"))))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.Colors.manentAccent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .disabled(checkingModels)
                .padding()
            }
        }
    }

}

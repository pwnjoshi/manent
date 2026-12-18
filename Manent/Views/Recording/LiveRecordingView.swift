import SwiftUI
import SwiftData
import AVFoundation

/// Master live recording console HUD coordinating waveforms, speech stream, and tool dock
public struct LiveRecordingView: View {
    @Environment(\.appEnvironment) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(NavigationRouter.self) private var router
    @Environment(SettingsViewModel.self) private var settings
    @Environment(AppState.self) private var appState: AppState?
    @State private var viewModel: LiveRecordingViewModel
    @State private var isPhotoSheetPresented: Bool = false
    @State private var isFinishConfirmationPresented = false
    @State private var isFinishing = false
    @State private var isNotesOnlyPresented = false
    @State private var showsLiveTranscript = true
    @State private var showsMicrophonePrimer = false
    @State private var cardTab: LiveCardTab = .transcript
    /// Keeps the screen awake while the take runs, alongside any processing that holds the same lock.
    @State private var wakeHold: ScreenWakeLock.Hold?
    /// Microphone, silence, battery and storage watch for the notices in `RecordingNoticesModifier`.
    @State private var conditions = RecordingConditionsMonitor()
    /// "Let Everyone Know" before the first take.
    @State private var showsNotice = false
    @State private var noticeSpeaker = RecordingNoticeSpeaker()
    @ScaledMetric(relativeTo: .largeTitle) private var timerSize = 76
    public let meetingId: UUID
    private let automaticallyStartsSession: Bool
    
    init(
        meetingId: UUID,
        viewModel: LiveRecordingViewModel? = nil,
        automaticallyStartsSession: Bool = true,
        initiallyShowsFinishConfirmation: Bool = false,
        services: AppEnvironment = .live
    ) {
        self.meetingId = meetingId
        self._viewModel = State(initialValue: viewModel ?? LiveRecordingViewModel(meetingId: meetingId, services: services))
        self.automaticallyStartsSession = automaticallyStartsSession
        self._isFinishConfirmationPresented = State(initialValue: initiallyShowsFinishConfirmation)
    }
    
    public var body: some View {
        recordingWithSheets
        .onAppear {
            // Keep the screen awake while this page is up and recording.
            holdScreenAwake()
        }
        .task {
            do {
                try viewModel.prepareSession(context: modelContext, settings: settings)
                if automaticallyStartsSession, viewModel.recordingState == .idle {
                    if RecordingNoticePreferences.shouldAsk(forTitle: viewModel.meetingTitle) {
                        showsNotice = true
                    } else {
                        beginRecording()
                    }
                }
            } catch { viewModel.errorMessage = error.localizedDescription }
        }
        .onDisappear {
            // Processing that starts right after Stop keeps the screen awake through its own hold.
            releaseScreenWake()
            if automaticallyStartsSession { viewModel.leaveSession() }
        }
    }

    /// Title, status, timer, waveform, live transcript and controls, top to bottom.
    private var recordingLayout: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                recordingTopBar
                Text(viewModel.meetingTitle)
                    .scaledFont(size: 32, weight: .bold)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 16)

                Spacer(minLength: 24)

                recordingStatus
                recoveryControls
                Text(viewModel.formattedDuration)
                    .font(.system(size: timerSize, weight: .light, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(.top, 14)
                    .accessibilityLabel("Recording duration")
                    .accessibilityValue(viewModel.formattedDuration)

                WaveformVisualizerView(
                    levels: viewModel.isPaused ? [] : viewModel.waveformLevels,
                    isRecording: viewModel.isRecording && !viewModel.isPaused,
                    showsBackground: false
                )
                .frame(height: 64)
                .padding(.top, 8)

                liveTranscriptCard(height: min(262, max(196, proxy.size.height * 0.30)))
                    .padding(.horizontal, -4)
                    .padding(.top, 18)

                Spacer(minLength: 20)
                recordingControls
                Text("Saved on this iPhone as you record")
                    .font(.footnote)
                    .foregroundStyle(Color(hex: "#8A8A8E"))
                    .multilineTextAlignment(.center)
                    .padding(.top, 20)
                    .padding(.bottom, 6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
    }

    /// The layout on the dark backdrop, with the note bar, microphone primer and finish confirmation.
    private var recordingScreen: some View {
        recordingLayout
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if viewModel.isNoteSheetPresented {
                LiveNoteComposeBar(
                    timestamp: viewModel.noteCaptureTimestamp,
                    onSave: { viewModel.saveNote(text: $0) },
                    onCancel: { viewModel.isNoteSheetPresented = false }
                )
                .transition(.move(edge: .bottom))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { LiveRecordingBackdrop() }
        .preferredColorScheme(.dark)
        .overlay {
            if showsMicrophonePrimer {
                MicrophonePermissionView(
                    onAllow: {
                        showsMicrophonePrimer = false
                        viewModel.startSession()
                    },
                    onNotNow: {
                        showsMicrophonePrimer = false
                        viewModel.isMicrophoneUnavailable = true
                    }
                )
            }
        }
        .onChange(of: viewModel.recordingState) { _, state in
            updateIdleTimer(for: state)
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationBarHidden(true)
        .sensoryFeedback(.success, trigger: viewModel.bookmarks.count)
        .disabled(isFinishing)
        .alert("Finish Recording?", isPresented: $isFinishConfirmationPresented) {
            Button("Cancel", role: .cancel) { }
            Button("Finish") { proceedToProcessing() }
        } message: {
            Text("Your recording will be saved on this iPhone.")
        }
    }

    /// Photo capture, delete confirmation, recording notice, interruption notices and microphone fallbacks.
    private var recordingWithSheets: some View {
        recordingScreen
        .sheet(isPresented: $isPhotoSheetPresented) {
            LiveMediaCaptureSheet(timestamp: viewModel.elapsedDuration, onAttach: { data, caption in
                viewModel.captureWhiteboardPhoto(data: data, caption: caption)
            })
        }
        .sheet(isPresented: $viewModel.isShowingDiscardAlert) {
            ViewThatFits(in: .vertical) {
                deleteConfirmation
                ScrollView { deleteConfirmation }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color(uiColor: .secondarySystemBackground))
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showsNotice) {
            RecordingNoticeSheet(
                meetingTitle: viewModel.meetingTitle,
                onStart: { playNotice in
                    showsNotice = false
                    if playNotice {
                        noticeSpeaker.speak(RecordingNoticeSheet.noticeText) { beginRecording() }
                    } else {
                        beginRecording()
                    }
                },
                onCancel: {
                    showsNotice = false
                    leaveWithoutRecording()
                }
            )
        }
        .modifier(RecordingNoticesModifier(
            viewModel: viewModel,
            conditions: conditions,
            onFinish: { proceedToProcessing() },
            onKeepAsVoiceNote: { proceedToProcessing(writesMinutes: false) },
            onDelete: {
                viewModel.confirmDiscard()
                dismiss()
            }
        ))
        .fullScreenCover(isPresented: Binding(
            get: { viewModel.isMicrophoneUnavailable },
            set: { if !$0 { viewModel.isMicrophoneUnavailable = false } }
        )) {
            MicrophoneUnavailableView(
                onBack: leaveWithoutRecording,
                onTryAgain: retryRecording,
                onTakeNotes: { isNotesOnlyPresented = true },
                onImportRecording: importRecording
            )
            .preferredColorScheme(.dark)
            .fullScreenCover(isPresented: $isNotesOnlyPresented) {
                NotesOnlyView(
                    existingMeeting: fetchMeeting(),
                    onBack: { isNotesOnlyPresented = false },
                    onSaved: { _ in
                        isNotesOnlyPresented = false
                        viewModel.isMicrophoneUnavailable = false
                        viewModel.errorMessage = nil
                        showMeetingDetail()
                    }
                )
            }
        }
        .alert("Recording unavailable", isPresented: Binding(
            get: {
                viewModel.errorMessage != nil
                    && !viewModel.isMicrophoneUnavailable
                    && viewModel.recordingState != .saveFailed
                    && viewModel.recordingState != .stoppedUnsaved
            },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK") { viewModel.errorMessage = nil }
        } message: { Text(viewModel.errorMessage ?? "") }
    }
    
    private var recordingTopBar: some View {
        HStack(spacing: 12) {
            Button(action: viewModel.requestDiscard) {
                Image(systemName: "xmark")
                    .scaledFont(size: 20, weight: .medium, maximumScale: 1.3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete recording")

            Spacer()

            HStack(spacing: 0) {
                captureTool("Add live note", icon: "square.and.pencil") { viewModel.openNoteDock() }
                captureTool("Insert image", icon: "photo") { isPhotoSheetPresented = true }
            }
            .background(Color.white.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.75))
        }
        .frame(height: 44)
    }

    private var recordingStatus: some View {
        let presentation: (title: String, icon: String, color: Color) = switch viewModel.recordingState {
        case .preparing: ("Preparing", "hourglass", Color.gray)
        case .paused: ("Paused", "pause.fill", .orange)
        case .interrupted: ("Interrupted", "exclamationmark.triangle.fill", .orange)
        case .stopping: ("Saving", "arrow.triangle.2.circlepath", .blue)
        case .stoppedUnsaved: ("Stopped, Not Saved", "externaldrive.badge.exclamationmark", .orange)
        case .saveFailed: ("Save Failed", "exclamationmark.circle.fill", .red)
        case .saved: ("Saved", "checkmark.circle.fill", .green)
        default: ("Recording", "circle.fill", Color(hex: "#FF6961"))
        }
        let isLive = presentation.title == "Recording"
        return HStack(spacing: 6) {
            if isLive {
                BulletDot(color: presentation.color)
            } else {
                Image(systemName: presentation.icon).font(.footnote.weight(.semibold))
            }
            Text(presentation.title)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(presentation.color)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background((isLive ? Color(hex: "#FF3B30") : presentation.color).opacity(0.20), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(presentation.title)
    }

    @ViewBuilder
    private var recoveryControls: some View {
        if viewModel.recordingState == .saveFailed || viewModel.recordingState == .stoppedUnsaved {
            VStack(spacing: 8) {
                Text(viewModel.errorMessage ?? "The audio is still on this iPhone.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                Button("Retry Save") { retrySave() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.Colors.manentAccent)
            }
            .padding(.top, 8)
        }
    }

    private func liveTranscriptCard(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            LiveCardTabSwitcher(selection: $cardTab, captureCount: viewModel.sessionCaptures.count)

            Group {
                switch cardTab {
                case .transcript:
                    transcriptContent
                case .captures:
                    LiveCapturesPanel(
                        items: viewModel.liveCaptureFeed,
                        onEdit: { id, text in viewModel.updateCapture(id: id, text: text) },
                        onDelete: { id in viewModel.deleteCapture(id: id) }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(height: height, alignment: .top)
        .background(Color(hex: "#1C1C1E"), in: RoundedRectangle(cornerRadius: Spacing.Radius.cardLarge, style: .continuous))
    }

    private var transcriptContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Live transcript")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Toggle("Live transcript", isOn: $showsLiveTranscript)
                    .labelsHidden()
                    .tint(.green)
                    .accessibilityLabel("Live transcript")
            }
            if showsLiveTranscript {
                LiveTranscriptFeedView(
                    segments: viewModel.finalTranscriptSegments,
                    bookmarks: viewModel.bookmarks,
                    interimText: viewModel.interimTranscriptText
                )
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "text.bubble")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.58))
                    Text("Live transcript is off")
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.76))
                    Text("Recording continues and the transcript can be created after you stop.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }
    private var recordingControls: some View {
        HStack(spacing: 41) {
            Button { viewModel.addBookmark() } label: {
                Image(systemName: viewModel.isBookmarkButtonHighlighted ? "flag.fill" : "flag")
                    .scaledFont(size: 22, weight: .medium, maximumScale: 1.3)
                    .foregroundStyle(viewModel.isBookmarkButtonHighlighted ? Theme.Colors.warmAmber : .white)
                    .frame(width: 56, height: 56)
                    .background(Color.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add bookmark at \(viewModel.formattedDuration)")
            .accessibilityValue("\(viewModel.bookmarks.count) bookmarks")

            Button { viewModel.isPaused ? viewModel.resume() : viewModel.pause() } label: {
                Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                    .scaledFont(size: 27, weight: .bold, maximumScale: 1.3)
                    .foregroundStyle(.black)
                    .frame(width: 72, height: 72)
                    .background(.white, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(viewModel.isPaused ? "Resume recording" : "Pause recording")

            Button(action: handleStop) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.white)
                    .frame(width: 18, height: 18)
                    .frame(width: 56, height: 56)
                    .background(Color(hex: "#FF3B30"), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Finish recording")
        }
        .frame(maxWidth: .infinity)
    }

    private func captureTool(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .scaledFont(size: 20, weight: .medium, maximumScale: 1.3)
                .foregroundStyle(Color(hex: "#A9A2FF"))
                .frame(width: 62, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var deleteConfirmation: some View {
        VStack(spacing: 12) {
            Image(systemName: "trash")
                .font(.title)
                .foregroundStyle(.red)
                .frame(width: 62, height: 62)
                .background(.red.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            Text("Delete This Recording?").font(.title3.bold())
            Text("You\u{2019}ve recorded \(recordedPhrase) so far. Deleting is permanent \u{2014} the audio won\u{2019}t be saved anywhere.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(role: .destructive) {
                viewModel.confirmDiscard()
                dismiss()
            } label: {
                Text("Yes, Delete")
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(.white)
                    .background(.red, in: Capsule())
            }
            .padding(.top, 12)
            Button(action: viewModel.cancelDiscard) {
                Text("No, Keep Recording")
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Color(hex: "#A9A2FF"))
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(20)
    }

    /// The screen may sleep again as soon as the recording is no longer running.
    private func updateIdleTimer(for state: RecordingState) {
        switch state {
        case .preparing, .recording, .paused, .interrupted:
            holdScreenAwake()
        case .idle, .stopping, .stopped, .stoppedUnsaved, .saveFailed, .saved:
            releaseScreenWake()
        }
    }

    private func holdScreenAwake() {
        if wakeHold == nil { wakeHold = ScreenWakeLock.shared.hold() }
    }

    private func releaseScreenWake() {
        wakeHold?.release()
        wakeHold = nil
    }

    /// Starts the take, first asking for microphone access when iOS has not asked yet.
    private func beginRecording() {
        if AVAudioApplication.shared.recordPermission == .undetermined {
            showsMicrophonePrimer = true
        } else {
            viewModel.startSession()
        }
    }

    /// Short takes ask what to do; longer ones ask to confirm finishing.
    private func handleStop() {
        if !viewModel.requestStop() {
            isFinishConfirmationPresented = true
        }
    }
    
    private func retrySave() {
        guard !isFinishing else { return }
        isFinishing = true
        defer { isFinishing = false }
        do {
            _ = try viewModel.retrySave()
            viewModel.errorMessage = nil
            services.autoStart.request(meetingID: meetingId)
            showMeetingDetail()
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    /// Saves the recording and opens the meeting. With `writesMinutes` false (Keep as Voice Note)
    /// the minutes are not started; the person can still generate them later from the meeting.
    private func proceedToProcessing(writesMinutes: Bool = true) {
        guard !isFinishing else { return }
        isFinishing = true
        Task {
            defer { isFinishing = false }
            do {
                _ = try await viewModel.finishSession()
                // Finishing is the person's action; the processing screen starts the run itself.
                if writesMinutes { services.autoStart.request(meetingID: meetingId) }
                showMeetingDetail()
            } catch { viewModel.errorMessage = error.localizedDescription }
        }
    }

    /// Replaces the live recording route with the meeting record.
    private func showMeetingDetail() {
        guard router.homePath.last == .liveRecording(id: meetingId) else { return }
        let record = NavigationDestination.meetingDetail(id: meetingId)
        if router.homePath.dropLast().last == record {
            router.homePath.removeLast()
        } else {
            router.homePath[router.homePath.count - 1] = record
        }
    }

    private var recordedPhrase: String {
        let total = max(0, Int(viewModel.elapsedDuration.isFinite ? viewModel.elapsedDuration : 0))
        if total >= 60 {
            let minutes = total / 60
            return "\(minutes) minute\(minutes == 1 ? "" : "s")"
        }
        return "\(total) second\(total == 1 ? "" : "s")"
    }

    private func fetchMeeting() -> Meeting? {
        let id = meetingId
        var descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    /// Removes the meeting only when nothing was written to it yet.
    private func discardIfEmpty() {
        viewModel.isMicrophoneUnavailable = false
        if let meeting = fetchMeeting(), meeting.notes.isEmpty, meeting.audioFileURL == nil,
           (meeting.agendaText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            viewModel.confirmDiscard()
        }
    }

    private func leaveWithoutRecording() {
        discardIfEmpty()
        dismiss()
    }

    private func retryRecording() {
        if AVAudioApplication.shared.recordPermission == .denied { return }
        viewModel.isMicrophoneUnavailable = false
        viewModel.errorMessage = nil
        viewModel.startSession()
    }

    private func importRecording() {
        discardIfEmpty()
        dismiss()
        Task {
            // Let this screen finish leaving before the import sheet opens.
            try? await Task.sleep(for: .milliseconds(600))
            appState?.activeSheet = .audioImport
        }
    }

}

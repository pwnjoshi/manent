import Foundation
import SwiftData
import Observation
import OfflineEngineKit

/// ViewModel powering the live recording console HUD, dynamic waveforms, notes, and transcription
@Observable
@MainActor
public final class LiveRecordingViewModel {
    public var meetingId: UUID
    public var meetingTitle: String = "Live Meeting"
    public var recordingState: RecordingState = .idle
    public var elapsedDuration: TimeInterval = 0.0
    
    public var isRecording: Bool { recordingState == .recording }
    public var isPaused: Bool { recordingState == .paused }
    
    public var formattedDuration: String { Formatters.clock(elapsedDuration, padHours: true) }

    public var waveformLevels: [Float] = Array(repeating: 0.05, count: 32)
    
    public var interimTranscriptText: String = ""
    public var hasInterimText: Bool { !interimTranscriptText.isEmpty }
    
    public var finalTranscriptSegments: [LiveTranscriptSegmentItem] = []
    public var transcriptSegments: [LiveTranscriptSegmentItem] {
        get { finalTranscriptSegments }
        set { finalTranscriptSegments = newValue }
    }
    public var liveTranscriptChunks: [LiveTranscriptChunk] = []
    
    public var activeSpeaker: Speaker? = Speaker(name: "Speaker 1")
    public var activeSpeakerName: String? {
        get { activeSpeaker?.name }
        set {
            if let name = newValue {
                activeSpeaker = Speaker(name: name)
            } else {
                activeSpeaker = nil
            }
        }
    }
    
    public var availableSpeakers: [SpeakerItem] = [
        SpeakerItem(name: "Speaker 1", colorHex: "#3B82F6"),
        SpeakerItem(name: "Speaker 2", colorHex: "#10B981")
    ]
    
    public var bookmarks: [BookmarkItem] = []
    public var isBookmarkButtonHighlighted: Bool = false
    public var isBookmarkLimitReached: Bool = false
    var lastBookmarkTimestamp: TimeInterval? = nil
    
    public var isNoteSheetPresented: Bool = false
    public var noteCaptureTimestamp: TimeInterval = 0.0
    public var capturedNotes: [NoteItem] = []
    public var notes: [NoteItem] {
        get { capturedNotes }
        set { capturedNotes = newValue }
    }
    public var notesCount: Int { capturedNotes.count }
    
    public var whiteboardPhotos: [URL] = []
    public var capturedPhotos: [PhotoAttachmentItem] = []
    public var photosCount: Int { capturedPhotos.count }

    /// Notes and photos captured in this recording only, in capture order.
    public internal(set) var sessionCaptures: [LiveCaptureItem] = []
    /// Newest first, for the live "Notes & photos" list.
    public var liveCaptureFeed: [LiveCaptureItem] { Array(sessionCaptures.reversed()) }
    
    public var isShowingDiscardAlert: Bool = false
    public var didCompleteDismissal: Bool = false
    
    public var isShowingShortRecordingAlert: Bool = false
    public var shortRecordingPrompt: String = ""
    
    public var wasInterruptedBySystem: Bool = false
    public var isInterrupted: Bool = false
    public private(set) var interruptionCanResume: Bool = false
    public internal(set) var pendingAudioURL: URL?
    public internal(set) var recordingMetrics = RecordingMetrics()
    
    /// Number of durable 30-second audio windows saved while recording. These
    /// are preparation checkpoints, not a user-visible transcript.
    public internal(set) var preparedAudioChunkCount: Int = 0
    public internal(set) var preprocessedTranscriptChunkCount: Int = 0
    
    /// True when recording could not start because microphone access is denied.
    public var isMicrophoneUnavailable: Bool = false

    public var isShowingCameraPermissionAlert: Bool = false
    public var cameraAlertMessage: String = ""
    
    var meeting: Meeting?
    var modelContext: ModelContext?
    var recordingService: AudioRecordingServiceProtocol?
    var transcriptionService: SpeechTranscriptionServiceProtocol?
    public var errorMessage: String?
    var sessionTask: Task<Void, Never>?
    var meterTask: Task<Void, Never>?
    var clockTask: Task<Void, Never>?
    var speechTask: Task<Void, Never>?
    /// Audio-time boundary of the immutable live-caption prefix.
    private var liveTranscriptCommittedEnd: TimeInterval = 0
    var interruptionTask: Task<Void, Never>?
    var chunkPump: RecordingChunkPump?
    var preprocessingWorker: RecordingPreprocessingWorker?
    var metricsCollector = RecordingMetricsCollector()
    private let chunkPreprocessor: any RecordingChunkPreprocessing
    /// The services from the app's composition root.
    @ObservationIgnored private let services: AppEnvironment
    var destinationAudioURL: URL?
    private var offlineLanguageCode: String? = "hi"
    private let updatesFromRecordingClock: Bool
    let recoveryStore: RecordingTakeJournalStore
    private var lastJournalDurationCheckpoint: TimeInterval = 0
    /// Saves the finished recording in place of the model context; tests inject a failing saver.
    var meetingSaver: RecordingMeetingSaving?
    
    init(
        meeting: Meeting? = nil,
        meetingId: UUID? = nil,
        modelContext: ModelContext? = nil,
        recordingService: AudioRecordingServiceProtocol? = nil,
        transcriptionService: SpeechTranscriptionServiceProtocol? = nil,
        audioService: AudioRecordingServiceProtocol? = nil,
        speechService: SpeechTranscriptionServiceProtocol? = nil,
        meetingSaver: RecordingMeetingSaving? = nil,
        destinationAudioURL: URL? = nil,
        recoveryStore: RecordingTakeJournalStore? = nil,
        updatesFromRecordingClock: Bool = true,
        chunkPreprocessor: (any RecordingChunkPreprocessing)? = nil,
        services: AppEnvironment = .live
    ) {
        self.services = services
        let actualMeetingId = meeting?.id ?? meetingId ?? UUID()
        self.meetingId = actualMeetingId
        self.meeting = meeting
        if let meeting = meeting {
            self.meetingTitle = meeting.title
        }
        self.modelContext = modelContext
        self.recordingService = recordingService ?? audioService
        self.transcriptionService = transcriptionService ?? speechService
        self.meetingSaver = meetingSaver
        self.destinationAudioURL = destinationAudioURL
        if let recoveryStore {
            self.recoveryStore = recoveryStore
        } else if let destinationAudioURL,
                  destinationAudioURL.standardizedFileURL.path.hasPrefix(
                    FileManager.default.temporaryDirectory.standardizedFileURL.path + "/"
                  ) {
            // Explicit temporary destinations are a test seam. Keep their journals
            // under the same isolated temporary root, never in the app's user folders.
            self.recoveryStore = RecordingTakeJournalStore(
                documentsRoot: FileManager.default.temporaryDirectory,
                recoveryRoot: FileManager.default.temporaryDirectory
                    .appendingPathComponent("ManentRecordingRecoveryTests", isDirectory: true)
            )
        } else {
            self.recoveryStore = .live()
        }
        self.updatesFromRecordingClock = updatesFromRecordingClock
        self.chunkPreprocessor = chunkPreprocessor ?? PipelineRecordingChunkPreprocessor(pipeline: services.pipeline)
    }
    
    public func startSession() {
        guard recordingState == .idle || recordingState == .stopped || recordingState == .saved else { return }
        errorMessage = nil
        isMicrophoneUnavailable = false
        isInterrupted = false
        interruptionCanResume = false
        pendingAudioURL = nil
        lastJournalDurationCheckpoint = 0
        metricsCollector = RecordingMetricsCollector()
        recordingMetrics = RecordingMetrics()
        guard let recordingService else {
            errorMessage = String(localized: "Audio recording is unavailable. Please reopen this meeting.")
            return
        }
        recordingState = .preparing
        sessionTask = Task {
            do {
                let dest = destinationAudioURL ?? URL.documentsDirectory
                    .appendingPathComponent("Recordings", isDirectory: true)
                    .appendingPathComponent("recording_\(meetingId.uuidString)_\(UUID().uuidString).m4a")
                try FileManager.default.createDirectory(
                    at: dest.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
                )
                try recoveryStore.assertDestinationAvailable(meetingID: meetingId, audioURL: dest)
                _ = try recoveryStore.createBeforeRecording(meetingID: meetingId, audioURL: dest)
                destinationAudioURL = dest
                do {
                    try await recordingService.startRecording(destinationURL: dest)
                } catch {
                    if let journal = try? recoveryStore.load(meetingID: meetingId),
                       FileManager.default.fileExists(atPath: dest.path) {
                        _ = try? recoveryStore.quarantineInvalidAudio(
                            for: journal,
                            validationCode: "recording_start_failed"
                        )
                    } else {
                        // No audio was written, so there is nothing to recover. Keeping the record
                        // made the next launch show "An interrupted recording needs attention" with a
                        // missing audio file, e.g. after a denied microphone permission.
                        try? recoveryStore.remove(meetingID: meetingId)
                    }
                    throw error
                }
                guard !Task.isCancelled else {
                    try recordingService.cancelRecording()
                    try? recoveryStore.remove(meetingID: meetingId)
                    return
                }
                _ = try recoveryStore.transition(meetingID: meetingId, to: .recording)
                recordingState = .recording
                // Keep capture persistence transactional: the meeting is not
                // marked as owning this take until Stop validates the file.
                do {
                    try? await services.pipeline.discardCheckpoint(meetingID: meetingId)
                    let writer = try RollingAudioChunkWriter(meetingID: meetingId)
                    let pump = RecordingChunkPump(writer: writer, metrics: metricsCollector)
                    let worker = RecordingPreprocessingWorker(
                        chunks: pump.sealedChunks,
                        meetingID: meetingId,
                        languageCode: offlineLanguageCode,
                        preprocessor: chunkPreprocessor,
                        metrics: metricsCollector
                    )
                    chunkPump = pump
                    preprocessingWorker = worker
                    preparedAudioChunkCount = 0
                    preprocessedTranscriptChunkCount = 0
                    pump.start(draining: recordingService.audioBufferStream)
                    worker.start()
                } catch {
                    // Rolling chunks accelerate later processing. Their setup
                    // must never prevent or stop canonical capture.
                    chunkPump = nil
                    preprocessingWorker = nil
                    metricsCollector.recordWriteFailure(code: "rolling_chunk_setup_failed")
                }
                if let transcriptionService {
                    speechTask = Task { [weak self] in
                        guard await transcriptionService.requestAuthorization() == .authorized else {
                            guard !Task.isCancelled else { return }
                            self?.interimTranscriptText = "Allow Speech Recognition in iPhone Settings to see a live transcript."
                            return
                        }
                        do {
                            for try await chunk in transcriptionService.startLiveTranscription(audioBufferStream: recordingService.audioBufferStream) {
                                guard !Task.isCancelled else { break }
                                self?.receiveLiveTranscriptChunk(chunk)
                            }
                        } catch {
                            guard !Task.isCancelled else { return }
                            self?.interimTranscriptText = "Live captions couldn\u{2019}t start. You can transcribe the saved recording after you finish."
                        }
                    }
                }
                meterTask = Task { [weak self] in
                    for await power in recordingService.audioMeterStream {
                        guard !Task.isCancelled else { break }
                        self?.updateWaveformLevels(with: power)
                    }
                }
                interruptionTask = Task { [weak self] in
                    for await event in recordingService.interruptionStream {
                        guard !Task.isCancelled else { break }
                        self?.receiveInterruption(event)
                    }
                }
                if updatesFromRecordingClock {
                    clockTask = Task { [weak self] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
                            guard let self else { break }
                            let duration = recordingService.currentDuration
                            self.elapsedDuration = duration
                            if duration - self.lastJournalDurationCheckpoint >= 5 {
                                _ = try? self.recoveryStore.updateDurationIfNeeded(
                                    meetingID: self.meetingId,
                                    duration: duration
                                )
                                self.lastJournalDurationCheckpoint = duration
                            }
                        }
                    }
                }
            } catch {
                recordingState = .idle
                if let recordingError = error as? AudioRecordingError, recordingError == .permissionDenied {
                    isMicrophoneUnavailable = true
                }
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Bind the routed screen to its persisted meeting before starting hardware.
    public func prepareSession(context: ModelContext, settings: SettingsViewModel? = nil) throws {
        modelContext = context
        if meeting == nil {
            let id = meetingId
            var descriptor = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            meeting = try context.fetch(descriptor).first
        }
        guard let meeting else {
            throw AudioRecordingError.invalidState("This meeting no longer exists.")
        }
        meetingTitle = meeting.title
        if recordingService == nil {
            recordingService = AudioRecordingService(bitRate: settings?.audioQuality.bitRate ?? 128_000,
                                                     noiseSuppression: settings?.isNoiseSuppressionEnabled ?? false)
        }
        if transcriptionService == nil {
            transcriptionService = SpeechTranscriptionService(locale: Locale(identifier: settings?.speechLanguageLocale ?? "en-US"))
        }
        offlineLanguageCode = (settings?.savedRecordingLanguage ?? .hinglish).whisperCode
    }

    public func leaveSession() {
        sessionTask?.cancel()
        meterTask?.cancel()
        clockTask?.cancel()
        speechTask?.cancel()
        interruptionTask?.cancel()
        transcriptionService?.stopLiveTranscription()
        if recordingState == .recording || recordingState == .paused || recordingState == .interrupted {
            // Keep captured audio when leaving; it can be processed from the meeting later.
            Task {
                do { _ = try await finishSession() }
                catch { errorMessage = error.localizedDescription }
            }
        }
    }

    public func startRecording() {
        startSession()
    }

    public func waitUntilRecordingStarted() async throws {
        if let sessionTask { await sessionTask.value }
        guard recordingState == .recording else {
            throw AudioRecordingError.recordingFailed(errorMessage ?? "Recording did not start.")
        }
    }
    
    public func startSession(for targetMeeting: Meeting) async throws {
        self.meeting = targetMeeting
        self.meetingId = targetMeeting.id
        self.meetingTitle = targetMeeting.title
        startSession()
        try await waitUntilRecordingStarted()
        targetMeeting.status = .recording
        modelContext?.saveLogged("recording.started")
    }

    /// Test support: advances the recording clock as the timer would.
    public func simulateTimerTick(seconds: Double) {
        guard recordingState == .recording else { return }
        elapsedDuration += seconds
    }

    /// Pushes the newest meter reading onto the waveform, clamped to 0...1; ignored unless recording.
    public func updateWaveformLevels(with level: Float) {
        guard recordingState == .recording else { return }
        let clamped: Float = level.isFinite ? max(0.0, min(1.0, level)) : 0.0
        if !waveformLevels.isEmpty { waveformLevels.removeLast() }
        waveformLevels.insert(clamped, at: 0)
    }

    /// Test support: feeds one meter reading, as the audio meter stream would.
    public func simulateAudioPowerUpdate(power: Float) {
        updateWaveformLevels(with: power)
    }

    public func updateMeetingTitle(_ newTitle: String) {
        let previousTitle = meeting?.title ?? meetingTitle
        meetingTitle = newTitle
        meeting?.title = newTitle
        do { try modelContext?.save() }
        catch {
            meetingTitle = previousTitle
            meeting?.title = previousTitle
            errorMessage = String(localized: "The meeting title could not be saved. Your recording continues.")
        }
    }
    
    /// Test support: feeds one caption as the live caption engine would.
    public func simulateSpeechChunk(text: String, isFinal: Bool, confidence: Float = 0.95) {
        if isFinal {
            interimTranscriptText = ""
            let speaker = activeSpeaker?.name ?? "Speaker 1"
            let start = max(0.0, elapsedDuration - 5.0)
            let seg = LiveTranscriptSegmentItem(
                speakerName: speaker,
                text: text,
                startTime: start,
                endTime: elapsedDuration,
                confidence: confidence
            )
            finalTranscriptSegments.append(seg)
            let chunk = LiveTranscriptChunk(
                text: text,
                isFinal: true,
                segments: [LiveTranscriptSegment(text: text, startTime: start, duration: 5.0, confidence: confidence)]
            )
            liveTranscriptChunks.append(chunk)
            
            if let meeting = meeting {
                let speakerModel = meeting.participants.first(where: { $0.name == speaker }) ?? Speaker(name: speaker)
                let transcriptSegment = TranscriptSegment(
                    text: text,
                    startTime: start,
                    endTime: elapsedDuration,
                    confidence: confidence,
                    speaker: speakerModel,
                    meeting: meeting
                )
                meeting.addTranscriptSegment(transcriptSegment)
                modelContext?.saveLogged("recording.transcriptSegment")
            }
        } else {
            interimTranscriptText = text
        }
    }

    /// Live recognition is deliberately a preview. We retain only confirmed
    /// phrases here, then replace them with the selected-language offline
    /// transcript after the recording stops. This prevents a partial hypothesis
    /// from becoming a permanent incorrect minute or task source.
    public func receiveLiveTranscriptChunk(_ chunk: LiveTranscriptChunk) {
        let incomingText = chunk.text.trimmingCharacters(in: .whitespacesAndNewlines)

        // CaptionAssembler uses an empty non-final chunk as an explicit mutable-tail clear.
        if !chunk.isFinal, incomingText.isEmpty {
            interimTranscriptText = ""
            return
        }
        guard !incomingText.isEmpty else { return }

        var acceptedSegments = chunk.segments
        if !acceptedSegments.isEmpty, liveTranscriptCommittedEnd > 0 {
            acceptedSegments = acceptedSegments.filter {
                ($0.startTime + $0.endTime) / 2 >= liveTranscriptCommittedEnd
            }
            // A delayed alternate recognizer or restarted request cannot alter the committed UI.
            guard !acceptedSegments.isEmpty else { return }
        }

        let acceptedText: String
        if acceptedSegments.count == chunk.segments.count || chunk.segments.isEmpty {
            acceptedText = incomingText
        } else {
            acceptedText = acceptedSegments.map(\.text).joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !acceptedText.isEmpty else { return }

        if !chunk.isFinal {
            interimTranscriptText = acceptedText
            return
        }

        let start = acceptedSegments.map(\.startTime).min() ?? max(0, elapsedDuration - 5)
        let end = acceptedSegments.map(\.endTime).max() ?? elapsedDuration
        let confidence = acceptedSegments.map(\.confidence).min() ?? 0
        let speaker = activeSpeaker?.name ?? "Speaker"
        finalTranscriptSegments.append(LiveTranscriptSegmentItem(speakerName: speaker, text: acceptedText,
            startTime: start, endTime: max(start, end), confidence: confidence))
        let acceptedChunk = LiveTranscriptChunk(text: acceptedText, isFinal: true, segments: acceptedSegments)
        liveTranscriptChunks.append(acceptedChunk)
        if !acceptedSegments.isEmpty {
            liveTranscriptCommittedEnd = max(liveTranscriptCommittedEnd, end)
        }
        interimTranscriptText = ""
    }
    
    public func pauseSession() {
        guard recordingState == .recording, let recordingService else { return }
        do {
            try recordingService.pauseRecording()
            recordingState = .paused
            waveformLevels = Array(repeating: 0.05, count: 32)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    public func pause() {
        pauseSession()
    }
    
    public func pauseRecording() {
        pauseSession()
    }
    
    public func resumeSession() {
        guard recordingState == .paused || (recordingState == .interrupted && interruptionCanResume),
              let recordingService else { return }
        do {
            try recordingService.resumeRecording()
            recordingState = .recording
            isInterrupted = false
            interruptionCanResume = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    public func resume() {
        resumeSession()
    }
    
    public func resumeRecording() {
        resumeSession()
    }

    public func receiveInterruption(_ event: RecordingInterruptionEvent) {
        wasInterruptedBySystem = true
        isInterrupted = true
        recordingState = .interrupted
        interruptionCanResume = event.hasEnded && event.canResume
        waveformLevels = Array(repeating: 0.05, count: 32)
        metricsCollector.recordInterruption(code: event.code.rawValue)
        syncMetrics()
    }
    
    public func handleAudioSessionInterruption(began: Bool) {
        receiveInterruption(RecordingInterruptionEvent(
            code: .audioSession,
            canResume: !began,
            hasEnded: !began
        ))
    }

}

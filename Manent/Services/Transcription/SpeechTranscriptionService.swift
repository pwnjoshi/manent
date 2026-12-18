import Foundation
import Speech
import AVFoundation
import OfflineEngineKit

/// Live captions and file transcription, always on-device.
///
/// Live path (`startLiveTranscription`):
/// - iOS 26+: `SpeechAnalyzer` with `SpeechTranscriber`, or `DictationTranscriber` for locales
///   the first does not cover, fed with volatile and final results.
/// - iOS 17-25, or when iOS 26 has no model for the locale: `SFSpeechRecognizer` with
///   `requiresOnDeviceRecognition`, restarted seamlessly before its request time limit.
/// - If neither can run on-device, the stream shows a truthful notice instead of using a server.
///
/// The language comes from the saved recording language (`Manent_SavedRecordingLanguage`):
/// English uses `en-IN` then `en-US`, Hindi uses `hi-IN`. Hinglish and Automatic run an English
/// and a Hindi recognizer together and show each phrase in the language that was spoken
/// (`LiveCaptionLanguageArbiter`, `CaptionLanguageHub`); if only one is available on the device,
/// that one runs alone.
public final class SpeechTranscriptionService: SpeechTranscriptionServiceProtocol, @unchecked Sendable {
    private let speechRecognizer: SFSpeechRecognizer?
    private let preferredLocaleIdentifier: String
    private let userDefaults: UserDefaults
    private let onDeviceOnly = true
    private var activeRecognitionTask: SFSpeechRecognitionTask?
    private var activeSession: LiveCaptionSession?
    private var activeSessionTask: Task<Void, Never>?
    private var storedContextualStrings: [String] = []
    private let lock = NSLock()

    /// Names and terms that help recognizers (participants, agenda words). Set before
    /// `startLiveTranscription`; build the list with `LiveCaptionContext.contextualStrings`.
    public var contextualStrings: [String] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedContextualStrings
        }
        set {
            lock.lock()
            storedContextualStrings = newValue
            lock.unlock()
        }
    }

    public var isAvailable: Bool {
        if speechRecognizer?.isAvailable == true { return true }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return SpeechTranscriber.isAvailable }
        #endif
        return false
    }

    public var supportsOnDeviceRecognition: Bool {
        if speechRecognizer?.supportsOnDeviceRecognition == true { return true }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return SpeechTranscriber.isAvailable }
        #endif
        return false
    }

    public init(locale: Locale = Locale(identifier: "en-US"), userDefaults: UserDefaults = .standard) {
        self.preferredLocaleIdentifier = locale.identifier
        self.userDefaults = userDefaults
        let plan = LiveCaptionLocalePlanner.plan(language: LiveCaptionLanguage.stored(in: userDefaults),
                                                 preferredLocaleIdentifier: locale.identifier)
        let primary = plan.candidates.first.map { Locale(identifier: $0) } ?? locale
        self.speechRecognizer = SFSpeechRecognizer(locale: primary) ?? SFSpeechRecognizer(locale: locale)
    }

    deinit {
        stopLiveTranscription()
    }

    public func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    // Replay explicitly selects its engine, independently of the recording preference.
    var usesExperimentalCaptionEngine = true

    public func startLiveTranscription(audioBufferStream: AsyncStream<AVAudioPCMBuffer>) -> AsyncThrowingStream<LiveTranscriptChunk, Error> {
        let configuration = LiveCaptionSession.Configuration(
            language: LiveCaptionLanguage.stored(in: userDefaults),
            preferredLocaleIdentifier: preferredLocaleIdentifier,
            contextualStrings: contextualStrings,
            nemotronModelPath: usesExperimentalCaptionEngine &&
                userDefaults.bool(forKey: PersistenceKeys.useNemotronLiveCaptions)
                ? userDefaults.string(forKey: PersistenceKeys.nemotronCaptionLabModelPath) : nil
        )
        let source = CaptionAudioSource(stream: audioBufferStream)

        return AsyncThrowingStream { continuation in
            let session = LiveCaptionSession(configuration: configuration)
            let task = Task(priority: .userInitiated) {
                await session.run(source: source) { chunk in
                    _ = continuation.yield(chunk)
                }
                continuation.finish()
            }

            self.lock.lock()
            let previousSession = self.activeSession
            let previousTask = self.activeSessionTask
            self.activeSession = session
            self.activeSessionTask = task
            self.lock.unlock()
            previousSession?.stop()
            previousTask?.cancel()

            continuation.onTermination = { @Sendable _ in
                session.stop()
                task.cancel()
            }
        }
    }

    public func stopLiveTranscription() {
        lock.lock()
        let session = activeSession
        let task = activeSessionTask
        let fileTask = activeRecognitionTask
        activeSession = nil
        activeSessionTask = nil
        activeRecognitionTask = nil
        lock.unlock()
        session?.stop()
        task?.cancel()
        fileTask?.cancel()
    }

    public func transcribeAudioFile(at url: URL) async throws -> [LiveTranscriptSegment] {
        guard await requestAuthorization() == .authorized else {
            throw SpeechTranscriptionError.authorizationDenied
        }
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            throw SpeechTranscriptionError.recognizerUnavailable
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SpeechTranscriptionError.audioFileReadFailed("File not found at \(url.path)")
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        if onDeviceOnly {
            guard recognizer.supportsOnDeviceRecognition else {
                throw SpeechTranscriptionError.onDeviceRecognitionUnavailable
            }
            request.requiresOnDeviceRecognition = true
        }
        request.shouldReportPartialResults = false
        request.taskHint = .dictation
        request.addsPunctuation = true

        return try await withCheckedThrowingContinuation { continuation in
            let continuationLock = NSLock()
            var hasResumed = false

            @Sendable func resumeOnce(with result: Result<[LiveTranscriptSegment], Error>) {
                continuationLock.lock()
                defer { continuationLock.unlock() }
                guard !hasResumed else { return }
                hasResumed = true
                continuation.resume(with: result)
            }

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let error = error {
                    resumeOnce(with: .failure(SpeechTranscriptionError.recognitionRequestFailed(error.localizedDescription)))
                    return
                }
                guard let result = result, result.isFinal else { return }

                let segments = result.bestTranscription.segments.map { seg in
                    LiveTranscriptSegment(
                        text: seg.substring,
                        startTime: seg.timestamp,
                        duration: seg.duration,
                        confidence: seg.confidence
                    )
                }
                resumeOnce(with: .success(segments))
            }
            lock.lock()
            activeRecognitionTask = task
            lock.unlock()
        }
    }
}

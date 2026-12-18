import Foundation

public struct VidurEngineResult: Sendable {
    /// Points from the model whose evidence quotes were validated against `windowTurnIDs`.
    public let points: [SupportedPoint]
    public let windowTurnIDs: [String]
    /// True when an already loaded session answered (no model load happened for this call).
    public let usedWarmSession: Bool
}

/// Keeps one loaded local language model warm for chat-style questions.
///
/// - One session is cached per `model id@revision`. Folder verification goes through
///   `OfflineModelStore.verifiedFolder`, which hashes at most once per process.
/// - The session is evicted on memory warning, app background, idle timeout (3 min) and when
///   `OfflineProcessingGate` becomes busy.
/// - Each question decodes exactly one retrieved window (<= 900 transcript bytes) with the
///   compact `LocalModelConfiguration.answer` preset instead of analyzing many chunks.
public actor VidurAnswerEngine {
    public static let shared = VidurAnswerEngine()
    public static let idleTimeout: TimeInterval = 180
    public static let maximumWindowBytes = 900
    public static let maximumQuestionBytes = 300

    typealias ProfileLookup = @Sendable (VidurModel) throws -> ModelProfile
    typealias FolderResolver = @Sendable (ModelProfile) async throws -> URL
    typealias SessionMaker = @Sendable (URL) throws -> any MeetingAnalysisSession
    typealias ResourceGate = @Sendable () -> Bool
    typealias Clock = @Sendable () -> Date

    private let profileLookup: ProfileLookup
    private let folderResolver: FolderResolver
    private let sessionMaker: SessionMaker
    private let resourceGate: ResourceGate
    private let clock: Clock
    private let idleTimeoutSeconds: TimeInterval
    private let observeSystemEvents: Bool

    private var cached: (key: String, session: any MeetingAnalysisSession)?
    private var lastUsed = Date.distantPast
    private var idleTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Counters for diagnostics and tests. They contain no meeting content.
    public private(set) var sessionLoadCount = 0
    public private(set) var evictionCount = 0

    public init() {
        self.init(profileLookup: { model in
                      guard let profile = try OfflineModelStore.profiles().first(where: { $0.id == model.rawValue }) else {
                          throw OfflineError.unavailable("The offline analysis model is unavailable.")
                      }
                      return profile
                  },
                  folderResolver: { profile in
                      // Never hold a cached speech engine and the answer model together.
                      await LocalSpeech.releaseCachedEngine()
                      return try await OfflineModelStore.shared.verifiedFolder(profile)
                  },
                  sessionMaker: { folder in
                      try LocalLanguageModel(url: folder.appendingPathComponent("model.gguf"), configuration: .answer)
                  },
                  resourceGate: { MeetingAnalysisPipeline.defaultResourceGate() },
                  clock: { Date() },
                  idleTimeout: VidurAnswerEngine.idleTimeout,
                  observeSystemEvents: true)
    }

    init(profileLookup: @escaping ProfileLookup, folderResolver: @escaping FolderResolver,
         sessionMaker: @escaping SessionMaker, resourceGate: @escaping ResourceGate = { true },
         clock: @escaping Clock = { Date() }, idleTimeout: TimeInterval = VidurAnswerEngine.idleTimeout,
         observeSystemEvents: Bool = false) {
        self.profileLookup = profileLookup
        self.folderResolver = folderResolver
        self.sessionMaker = sessionMaker
        self.resourceGate = resourceGate
        self.clock = clock
        self.idleTimeoutSeconds = idleTimeout
        self.observeSystemEvents = observeSystemEvents
    }

    public var isWarm: Bool { cached != nil }
    public var warmModelKey: String? { cached?.key }

    // MARK: Public API

    /// Answers from one retrieved window. Returns an empty result without touching the model when
    /// no transcript turn shares a word with the question.
    public func answer(question rawQuestion: String, turns: [AnalysisTurn],
                       model: VidurModel = VidurModel.selected) async throws -> VidurEngineResult {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, question.utf8.count <= Self.maximumQuestionBytes, !turns.isEmpty else {
            throw OfflineError.unavailable("Ask a short question after a transcript is available.")
        }
        try ensureNotProcessing()
        let window = VidurRetriever.window(question: question, turns: turns, maxBytes: Self.maximumWindowBytes)
        guard !window.isEmpty else {
            return VidurEngineResult(points: [], windowTurnIDs: [], usedWarmSession: isWarm)
        }
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        try ensureNotProcessing()
        guard resourceGate() else {
            throw OfflineError.unavailable("iPhone is too warm or in Low Power Mode. Vidur is using quick matches only.")
        }
        let (session, warm) = try await loadedSession(for: model)
        idleTask?.cancel()
        do {
            let result = try session.analyze(turns: window, meetingDate: Date(),
                                             timezone: TimeZone.current.identifier, question: question)
            lastUsed = clock()
            scheduleIdleEviction()
            return VidurEngineResult(points: result.discussion, windowTurnIDs: window.map(\.id), usedWarmSession: warm)
        } catch {
            if case OfflineError.memoryBudget = error { evict() }
            else { scheduleIdleEviction() }
            throw error
        }
    }

    /// Total prompt size (instructions, snippets, earlier chat) the engine aims for. Snippets beyond it
    /// are dropped, lowest ranked first.
    public static let groundedInputTokenBudget = 1500
    public static let maximumGroundedMaxTokens = 300

    /// Writes a direct, cited answer from numbered snippets (minutes, transcript, notes).
    ///
    /// The snippets are fitted to `groundedInputTokenBudget` using the model's own tokenizer. The
    /// model's citations are validated: ids that do not name a shown snippet are discarded.
    func answerGrounded(_ request: VidurGroundedRequest,
                               model: VidurModel = VidurModel.selected) async throws -> VidurGroundedResult {
        let question = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, question.utf8.count <= Self.maximumQuestionBytes, !request.snippets.isEmpty else {
            throw OfflineError.unavailable("Ask a short question after a transcript is available.")
        }
        try ensureNotProcessing()
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        try ensureNotProcessing()
        guard resourceGate() else {
            throw OfflineError.unavailable("iPhone is too warm or in Low Power Mode. Vidur is using quick matches only.")
        }
        let (session, warm) = try await loadedSession(for: model)
        idleTask?.cancel()
        guard let grounded = session as? VidurGroundedSession else {
            throw OfflineError.unavailable("The loaded model cannot write answers.")
        }
        let language = request.language ?? VidurAnswerLanguage.detect(question)
        let maxTokens = min(max(request.maxTokens, 64), Self.maximumGroundedMaxTokens)
        do {
            let fitted = try VidurGroundedFitter.fit(request.snippets, budget: Self.groundedInputTokenBudget) { texts in
                try grounded.groundedTokenCount(question: question, context: texts, history: request.history,
                                                language: language, maxSentences: request.maxSentences)
            }
            let output = try grounded.answer(question: question, context: fitted.texts, language: language,
                                             maxTokens: maxTokens, history: request.history,
                                             maxSentences: request.maxSentences)
            lastUsed = clock()
            scheduleIdleEviction()
            let cited = VidurGroundedParser.citedIndices(output.citationLabels, snippetCount: fitted.kept.count)
                .map { fitted.kept[$0] }
            let notDiscussed = VidurGroundedParser.isNotDiscussed(output.answer)
            let found = output.found && !output.answer.isEmpty && !notDiscussed
            return VidurGroundedResult(
                answer: found ? output.answer : VidurGroundedPrompt.notDiscussed(for: language),
                found: found, citedIndices: found ? cited : [], keptIndices: fitted.kept, language: language,
                usedWarmSession: warm, promptTokens: fitted.tokens, truncated: output.truncated)
        } catch {
            if case OfflineError.memoryBudget = error { evict() }
            else { scheduleIdleEviction() }
            throw error
        }
    }

    /// Writes Vidur's answer from retrieved context blocks and streams the reply text as it is written.
    ///
    /// The prompt is fitted to `VidurRagPromptBuilder.tokenBudget` with the model's own tokenizer. `onPartial`
    /// receives the reply so far (decoded, without block markers) after every token. The model's citations are
    /// validated against the blocks it was shown.
    public func answerRag(_ request: VidurRagRequest, model: VidurModel = VidurModel.selected,
                          onPartial: @escaping @Sendable (String) -> Void) async throws -> VidurRagModelResult {
        let question = request.input.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, question.utf8.count <= Self.maximumQuestionBytes,
              !request.input.retrieval.hits.isEmpty else {
            throw OfflineError.unavailable("Ask a short question after a transcript is available.")
        }
        try ensureNotProcessing()
        await acquire()
        defer { release() }
        try Task.checkCancellation()
        try ensureNotProcessing()
        guard resourceGate() else {
            throw OfflineError.unavailable("iPhone is too warm or in Low Power Mode. Vidur is using quick matches only.")
        }
        let (session, warm) = try await loadedSession(for: model)
        idleTask?.cancel()
        guard let rag = session as? VidurRagSession else {
            throw OfflineError.unavailable("The loaded model cannot write answers.")
        }
        do {
            let prompt = VidurRagPromptBuilder.build(request.input) { text in
                (try? rag.promptTokenCount(text)) ?? VidurRagPromptBuilder.estimateTokens(text)
            }
            let maxTokens = min(max(request.maxTokens, 48), VidurRagPromptBuilder.maximumOutputTokens)
            let output = try rag.generateRag(prompt: prompt.text, maxTokens: maxTokens, onText: { text in
                onPartial(VidurRagAnswerParser.clean(VidurRagAnswerParser.partialAnswer(from: text), streaming: true))
            })
            lastUsed = clock()
            scheduleIdleEviction()
            let cleaned = VidurRagAnswerParser.clean(output.answer)
            let found = output.found && !cleaned.isEmpty
            let cited = found ? VidurRagAnswerParser.citedBlocks(output.citationLabels, blockCount: prompt.blocks.count) : []
            let text = cleaned.isEmpty ? VidurGroundedPrompt.notDiscussed(for: prompt.language) : cleaned
            return VidurRagModelResult(answer: text, found: found, citedBlocks: cited, prompt: prompt,
                                       usedWarmSession: warm, truncated: output.truncated)
        } catch {
            if case OfflineError.memoryBudget = error { evict() }
            else { scheduleIdleEviction() }
            throw error
        }
    }
    /// Loads the model ahead of the first question. Best effort: returns false when it did not load.
    @discardableResult
    public func prewarm(model: VidurModel = VidurModel.selected) async -> Bool {
        guard !OfflineProcessingGate.isProcessing, resourceGate() else { return false }
        await acquire()
        defer { release() }
        guard !Task.isCancelled, !OfflineProcessingGate.isProcessing else { return false }
        do {
            _ = try await loadedSession(for: model)
            lastUsed = clock()
            scheduleIdleEviction()
            return true
        } catch { return false }
    }

    /// Drops the warm session and frees its memory.
    public func evict() {
        idleTask?.cancel()
        idleTask = nil
        guard cached != nil else { return }
        cached = nil
        evictionCount += 1
    }

    /// Evicts only when the session has been unused for the idle timeout.
    public func evictIfIdle() {
        guard cached != nil, clock().timeIntervalSince(lastUsed) >= idleTimeoutSeconds else { return }
        evict()
    }

    // MARK: Internals

    private func ensureNotProcessing() throws {
        guard !OfflineProcessingGate.isProcessing else {
            evict()
            throw OfflineError.unavailable("Vidur's model is paused while minutes are being generated.")
        }
    }

    private func loadedSession(for model: VidurModel) async throws -> (any MeetingAnalysisSession, Bool) {
        let profile = try profileLookup(model)
        let key = "\(profile.id)@\(profile.revision)"
        if let cached, cached.key == key { return (cached.session, true) }
        cached = nil // never hold two language models at once
        let folder = try await folderResolver(profile)
        try Task.checkCancellation()
        startObservingIfNeeded()
        let session = try sessionMaker(folder)
        cached = (key, session)
        sessionLoadCount += 1
        return (session, false)
    }

    private func scheduleIdleEviction() {
        idleTask?.cancel()
        let nanoseconds = UInt64(max(0, idleTimeoutSeconds) * 1_000_000_000)
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            await self?.evictIfIdle()
        }
    }

    private func startObservingIfNeeded() {
        guard observeSystemEvents, observers.isEmpty else { return }
        // UIKit names are spelled out so this file builds on macOS test hosts too.
        let names: [Notification.Name] = [
            OfflineProcessingGate.didBeginNotification,
            Notification.Name("UIApplicationDidReceiveMemoryWarningNotification"),
            Notification.Name("UIApplicationDidEnterBackgroundNotification")
        ]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { await self?.evict() }
            })
        }
    }

    private func acquire() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }
}

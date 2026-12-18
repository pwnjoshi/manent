import Foundation
import OfflineEngineKit
import os

/// Answers a Vidur question in tiers: saved minutes and transcript matches first, then an on-device model.
public enum VidurTieredAnswerService {
    /// The engine and model store answers come from.
    private struct Services: Sendable {
        let engine: VidurAnswerEngine
        let models: OfflineModelStore
    }

    /// The shared engine and model store until `ManentApp` hands over its environment's at launch.
    private static let services = OSAllocatedUnfairLock(initialState: Services(engine: .shared, models: .shared))

    /// Answers with `engine` and checks installs in `models` from now on.
    static func use(engine: VidurAnswerEngine, models: OfflineModelStore) {
        services.withLock { $0 = Services(engine: engine, models: models) }
    }

    private static var engine: VidurAnswerEngine { services.withLock { $0.engine } }
    private static var models: OfflineModelStore { services.withLock { $0.models } }

    /// True when the selected Vidur model is installed in the model store answers use.
    static func isModelInstalled() async -> Bool {
        await VidurAnswerService.isModelInstalled(models: models)
    }

    /// Name of the engine Tier 2 will use on this iPhone.
    public static var activeEngineName: String {
        AppleIntelligenceAnswerer.isAvailable ? "Apple Intelligence on-device" : "Qwen on-device"
    }

    public static var isAppleIntelligenceActive: Bool { AppleIntelligenceAnswerer.isAvailable }

    /// Loads the Qwen model ahead of the first question. Does nothing when Apple Intelligence is
    /// active, the model is not installed, or the device is busy.
    public static func prewarm() async {
        guard VidurDeepAnswerSetting.isEnabled, !AppleIntelligenceAnswerer.isAvailable,
              await VidurAnswerService.isModelInstalled(models: models) else { return }
        await engine.prewarm(model: VidurModel.selected)
    }

    public static func stream(_ request: VidurTieredRequest, hooks: VidurTieredHooks = .live) -> AsyncStream<VidurAnswerUpdate> {
        AsyncStream { continuation in
            let probe = VidurLatencyProbe()
            let task = Task {
                await run(request, hooks: hooks) { update in
                    probe.observe(update)
                    continuation.yield(update)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public static func run(_ request: VidurTieredRequest, hooks: VidurTieredHooks = .live,
                           emit: @escaping @Sendable (VidurAnswerUpdate) -> Void) async {
        let question = request.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else {
            emit(.init(stage: .final, tier: .none, answer: VidurAnswer(text: "Ask a question first.", kind: .failed)))
            return
        }
        guard question.utf8.count <= VidurAnswerService.maximumQuestionBytes else {
            emit(.init(stage: .final, tier: .none,
                       answer: VidurAnswer(text: "Ask a shorter question (300 characters or fewer).", kind: .failed)))
            return
        }
        let hasTranscript = request.sources.contains { !$0.turns.isEmpty }
        let allFacts = (request.facts.map { [$0] } ?? []) + request.additionalFacts
        let hasWider = request.widerScopes.contains { scope in
            scope.sources.contains { !$0.turns.isEmpty } || !scope.facts.isEmpty
        }
        guard hasTranscript || !allFacts.isEmpty || hasWider else {
            emit(.init(stage: .final, tier: .none,
                       answer: VidurAnswer(text: "There is no saved transcript to search yet.", kind: .notFound)))
            return
        }

        // Tiers 0 and 1: saved minutes, tasks, people and transcripts of every meeting in scope.
        // Pure in-memory search, so this takes milliseconds. A meeting that has not happened, or cannot
        // answer, hands the question to the wider scopes (its series, then every other meeting).
        let searched = search(question, request: request, facts: allFacts)
        let quick = searched.quick
        let scopeSources = searched.sources
        let scopeFacts = searched.facts
        let output = decorated(emit, note: searched.note)
        let usableRecords = searched.records.filter(\.hasContent)
        let modelQuestion = VidurQuestionNormalizer.normalize(question, records: usableRecords, names: request.selfNames)
        let quickAnswer = VidurAnswer(quick: quick)
        let found = quick.confidence != .notFound
        let quickTier: VidurAnswerTier = !found ? .none : (quick.intent == .topic ? .quote : .structured)
        guard !Task.isCancelled else { return }

        // The model writes the answer when the saved data found nothing, when the question asks "why" or
        // "how", when it is open ended ("what were the main concerns?"), and whenever the quick answer is a
        // transcript match: a loose line is turned into a plain sentence. Facts the minutes state outright
        // stay as they are, or are reworded naturally when the model is already warm. Without a model the
        // quick answer already is a short sentence written from the transcript, never a pasted quote.
        let openEnded = VidurRagRouting.isOpenEnded(question)
        let transcriptMatch = found && quick.intent == .topic
        // "Who owns the presentation?" is answered from a saved action or from the request found in the transcript
        // ("Varun asked Neha to send it"). The model never second-guesses a found owner.
        let ownerAnswered = found && quick.intent == .tasks && VidurRagRouting.isOwnerQuestion(question)
        let needsDeepAnswer = !ownerAnswered && (quick.confidence == .notFound
            || (quick.confidence == .partial && quick.wantsReasoning) || openEnded || transcriptMatch)
        guard needsDeepAnswer else {
            if found, request.allowRefinement, VidurRagRouting.canRephrase(quick.text), await hooks.rephraseAvailable() {
                output(.init(stage: .refining, tier: quickTier, answer: quickAnswer))
                let natural = await rephrased(quickAnswer: quickAnswer, question: modelQuestion, request: request,
                                              sources: scopeSources, facts: scopeFacts, hooks: hooks, emit: output)
                guard !Task.isCancelled else { return }
                if let natural {
                    let answer = VidurAnswer(text: natural, citations: quickAnswer.citations, kind: .generated,
                                             notice: nil, people: quickAnswer.people,
                                             relatedTasks: quickAnswer.relatedTasks, suggestions: quickAnswer.suggestions)
                    output(.init(stage: .final, tier: .generated, answer: answer))
                    return
                }
            }
            output(.init(stage: .final, tier: quickTier, answer: quickAnswer))
            return
        }
        guard request.allowRefinement, await hooks.refinementAvailable() else {
            let notice: String?
            if request.userDisabledRefinement {
                notice = "Turn on Deep answers in Settings, Vidur, for a full search."
            } else if !request.allowRefinement {
                notice = "Minutes are still being generated, so Vidur could only use quick matches."
            } else if found {
                notice = nil
            } else {
                notice = "Vidur's local model is not downloaded. " + VidurAnswerService.unavailableHint
            }
            output(.init(stage: .final, tier: quickTier, answer: quickAnswer.withNotice(notice)))
            return
        }
        guard !Task.isCancelled else { return }

        // Tier 2: the model reads the best minutes and transcript passages. A reliable quick answer stays on
        // screen while it works; an open ended question shows the search animation instead.
        output(.init(stage: .refining, tier: quickTier, answer: (found && !openEnded) ? quickAnswer : nil))
        let gate = VidurStreamGate()
        let input = VidurRefineInput(
            question: modelQuestion, sources: scopeSources, facts: scopeFacts, history: request.history,
            length: request.length, selfNames: request.selfNames,
            onPartial: { partial in
                guard gate.shouldEmit(partial) else { return }
                output(.init(stage: .refining, tier: .generated, answer: VidurAnswer(text: partial, kind: .generated)))
            })
        do {
            let refined = try await VidurDeadline.run(seconds: hooks.refineTimeout) { try await hooks.refine(input) }
            guard !Task.isCancelled else { return }
            if refined.kind == .notFound {
                let notice = found ? "Vidur\u{2019}s model found nothing more in your meetings."
                : "Searched the saved minutes and transcripts with the on-device model."
                output(.init(stage: .final, tier: quickTier, answer: quickAnswer.withNotice(notice)))
            } else {
                output(.init(stage: .final, tier: refined.kind == .generated ? .generated : quickTier, answer: refined))
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            let kept = quickAnswer.withNotice("Quick answer shown. Deep answer unavailable: \(error.localizedDescription)")
            output(.init(stage: .final, tier: quickTier, answer: kept))
        }
    }

    // MARK: Scope

    /// The meetings that were searched, their records and quick answer, and any wider-scope note.
    private struct Searched {
        let sources: [VidurSourceMeeting]
        let facts: [VidurMeetingFacts]
        let records: [VidurMeetingRecord]
        let quick: VidurQuickAnswer
        var note: String?
    }

    /// Searches the meeting in scope. When it has not happened yet (no transcript, notes or minutes) or has
    /// nothing on the question, the wider scopes are tried in order, and the answer says so in one line.
    private static func search(_ question: String, request: VidurTieredRequest,
                               facts allFacts: [VidurMeetingFacts]) -> Searched {
        func look(_ sources: [VidurSourceMeeting], _ facts: [VidurMeetingFacts], current: UUID?) -> Searched {
            let records = VidurRecordAdapter.records(facts: facts, sources: sources)
            let quick = VidurQuickAnswerer.answer(question: question, records: records, history: request.history,
                                                  selfNames: request.selfNames, currentMeetingID: current)
            return Searched(sources: sources, facts: facts, records: records, quick: quick, note: nil)
        }
        let here = look(request.sources, allFacts, current: request.facts?.meetingID)
        guard !request.widerScopes.isEmpty else { return here }
        let unrecorded = VidurScopeNote.isUnrecorded(here.records.filter(\.hasContent))
        let nothingHere = unrecorded || here.quick.foundNothing || here.quick.confidence == .notFound
        guard nothingHere else { return here }
        var last = here
        for wider in request.widerScopes {
            var candidate = look(wider.sources, wider.facts, current: nil)
            candidate.note = VidurScopeNote.note(unrecorded: unrecorded, isSeries: wider.kind == .series)
            if !candidate.quick.foundNothing, candidate.quick.confidence != .notFound { return candidate }
            last = candidate
        }
        return last
    }

    /// Puts the one-line scope note in front of every answer update when the search went wider.
    private static func decorated(_ emit: @escaping @Sendable (VidurAnswerUpdate) -> Void,
                                  note: String?) -> @Sendable (VidurAnswerUpdate) -> Void {
        guard let note else { return emit }
        return { update in
            guard let answer = update.answer else {
                emit(update)
                return
            }
            emit(VidurAnswerUpdate(stage: update.stage, tier: update.tier, answer: answer.withScopeNote(note)))
        }
    }

    /// Asks the model to say the verified quick answer naturally. Nil keeps the saved wording.
    private static func rephrased(quickAnswer: VidurAnswer, question: String, request: VidurTieredRequest,
                                  sources: [VidurSourceMeeting], facts: [VidurMeetingFacts], hooks: VidurTieredHooks,
                                  emit: @escaping @Sendable (VidurAnswerUpdate) -> Void) async -> String? {
        let gate = VidurStreamGate()
        let input = VidurRephraseInput(
            question: question, sources: sources, facts: facts, history: request.history,
            selfNames: request.selfNames, verifiedText: quickAnswer.text,
            onPartial: { partial in
                guard gate.shouldEmit(partial) else { return }
                emit(.init(stage: .refining, tier: .generated,
                           answer: VidurAnswer(text: partial, citations: quickAnswer.citations, kind: .generated,
                                               people: quickAnswer.people, relatedTasks: quickAnswer.relatedTasks)))
            })
        do {
            let seconds = min(hooks.refineTimeout, 12)
            return try await VidurDeadline.run(seconds: seconds) { try await hooks.rephrase(input) }
        } catch {
            return nil
        }
    }
    // MARK: Live Tier 2

    /// A reworded answer is only worth it when the model is already loaded and the iPhone is cool and not in
    /// Low Power Mode. Then it takes about five seconds. Otherwise the saved wording is shown at once.
    static func rephraseIsFast() async -> Bool {
        guard VidurDeepAnswerSetting.isEnabled, !AppleIntelligenceAnswerer.isAvailable else { return false }
        let info = ProcessInfo.processInfo
        guard !info.isLowPowerModeEnabled,
              info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return false }
        return await engine.isWarm
    }

    /// A short follow-up in English ("and Neha?") keeps the language of the previous question.
    static func answerLanguage(question: String, history: [VidurChatTurn]) -> VidurAnswerLanguage {
        let detected = VidurAnswerLanguage.detect(question)
        guard detected == .english, let previous = history.last,
              VidurGroundedRetriever.terms(question).count <= 3 else { return detected }
        return VidurAnswerLanguage.detect(previous.question)
    }

    /// The saved meetings as one search index, rebuilt only when their content changes, and the best
    /// chunks and facts for this question.
    static func ragRetrieval(question: String, sources: [VidurSourceMeeting], facts: [VidurMeetingFacts],
                             history: [VidurChatTurn], selfNames: [String], limit: Int) -> VidurRagRetrieval {
        let records = VidurRecordAdapter.records(facts: facts, sources: sources)
        let index = VidurRagIndexCache.index(for: records)
        return VidurRagRetriever.retrieve(
            VidurRagQuery(question: question, history: history, selfNames: selfNames, limit: limit), index: index)
    }

    static func liveRefine(_ input: VidurRefineInput) async throws -> VidurAnswer {
        let language = answerLanguage(question: input.question, history: input.history)
        if AppleIntelligenceAnswerer.isAvailable {
            let corpus = VidurSnippetBuilder.corpus(sources: input.sources, facts: input.facts)
            let names = input.facts.flatMap { $0.participantNames + $0.tasks.compactMap(\.owner) }
            let selected = VidurGroundedRetriever.select(question: input.question, history: input.history,
                                                         corpus: corpus, names: names)
            guard !selected.isEmpty else {
                return VidurAnswer(text: VidurGroundedPrompt.notDiscussed(for: language), kind: .notFound)
            }
            do {
                return try await appleRefine(question: input.question, selected: selected, language: language)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall through to the downloaded model when Apple Intelligence declines or fails.
                guard await VidurAnswerService.isModelInstalled(models: models) else { throw error }
            }
        }
        guard await VidurAnswerService.isModelInstalled(models: models) else {
            throw OfflineError.unavailable("Vidur's local model is not downloaded. " + VidurAnswerService.unavailableHint)
        }
        return try await ragRefine(input, language: language)
    }

    /// Retrieval augmented answer: index, hybrid retrieval, a fitted prompt, streamed generation, and sources
    /// taken from the blocks the model cited.
    static func ragRefine(_ input: VidurRefineInput, language: VidurAnswerLanguage) async throws -> VidurAnswer {
        let retrieval = ragRetrieval(question: input.question, sources: input.sources, facts: input.facts,
                                     history: input.history, selfNames: input.selfNames,
                                     limit: VidurRagRetriever.defaultLimit)
        guard !retrieval.isEmpty else {
            return VidurAnswer(text: VidurGroundedPrompt.notDiscussed(for: language), kind: .notFound)
        }
        let promptInput = VidurRagPromptInput(
            question: input.question, history: input.history, userName: input.selfNames.first ?? "", now: Date(),
            retrieval: retrieval, language: language)
        let allowTask = allowsTaskWord(question: input.question, retrieval: retrieval)
        let result = try await engine.answerRag(
            VidurRagRequest(input: promptInput), model: VidurModel.selected) { partial in
                input.onPartial?(VidurAnswerPolish.polish(partial, allowTask: allowTask))
            }
        guard result.found else { return VidurAnswer(text: result.answer, kind: .notFound) }
        let sources = VidurRagCitations.sources(for: result)
        let citations = sources.items.map { source in
            VidurCitation(meetingID: source.meetingID, meetingTitle: source.meetingTitle,
                          timestamp: source.timestamp ?? 0, quote: source.quote,
                          speaker: VidurAnswerPolish.chipSpeaker(source.speaker),
                          sourceLabel: source.label, hasTimestamp: source.timestamp != nil)
        }
        guard !citations.isEmpty else { throw VidurGroundingError.uncited }
        var notices: [String] = []
        if sources.inferred { notices.append("Sources are the closest matches to this answer.") }
        if !VidurRagGuard.isFaithful(answer: result.answer, evidence: [result.prompt.user] + input.selfNames) {
            notices.append("Check the sources: a detail may not match your meetings.")
        }
        var polished = VidurAnswerPolish.polish(result.answer, allowTask: allowTask)
        var shown = citations
        // A reply that says both "not approved" and "approve" about one subject is replaced by the saved decision or
        // open issue for that subject.
        if let fix = VidurContradictionGuard.fix(answer: polished, retrieval: retrieval) {
            polished = fix.text
            let chunk = fix.chunk
            shown = [VidurCitation(meetingID: chunk.meetingID, meetingTitle: chunk.meetingTitle,
                                   timestamp: chunk.timestamp ?? 0, quote: chunk.minutesText,
                                   speaker: VidurAnswerPolish.chipSpeaker(chunk.speaker),
                                   sourceLabel: chunk.kind.sourceLabel, hasTimestamp: chunk.timestamp != nil)]
        }
        return VidurAnswer(text: polished, citations: shown, kind: .generated,
                           notice: notices.isEmpty ? nil : notices.joined(separator: " "))
    }

    /// "Task" is only the right word when the question is about tasks or a saved action was retrieved.
    /// An undecided matter is an open issue.
    static func allowsTaskWord(question: String, retrieval: VidurRagRetrieval) -> Bool {
        let lowered = question.lowercased()
        if lowered.contains("task") || lowered.contains("action") || lowered.contains("todo") { return true }
        return retrieval.hits.contains { $0.kind == .action }
    }

    /// Says a verified quick answer naturally. Returns nil unless the reworded text keeps every fact.
    static func liveRephrase(_ input: VidurRephraseInput) async throws -> String? {
        guard await VidurAnswerService.isModelInstalled(models: models) else { return nil }
        let retrieval = ragRetrieval(question: input.question, sources: input.sources, facts: input.facts,
                                     history: input.history, selfNames: input.selfNames, limit: 3)
        guard !retrieval.isEmpty else { return nil }
        let language = answerLanguage(question: input.question, history: input.history)
        let promptInput = VidurRagPromptInput(
            question: input.question, history: input.history, userName: input.selfNames.first ?? "", now: Date(),
            retrieval: retrieval, language: language, verifiedAnswer: input.verifiedText)
        let result = try await engine.answerRag(
            VidurRagRequest(input: promptInput), model: VidurModel.selected) { partial in
                input.onPartial?(VidurAnswerPolish.polish(partial, allowTask: true))
            }
        guard result.found, !result.truncated else { return nil }
        let evidence = [result.prompt.user] + input.selfNames
        guard VidurRagGuard.isFaithful(answer: result.answer, evidence: evidence),
              VidurRagGuard.keepsFacts(answer: result.answer, verified: input.verifiedText) else { return nil }
        return VidurAnswerPolish.polish(result.answer, allowTask: true)
    }

    private static func appleRefine(question: String, selected: [VidurContextSnippet],
                                    language: VidurAnswerLanguage) async throws -> VidurAnswer {
        let shown = Array(selected.prefix(10))
        let reply = try await AppleIntelligenceAnswerer.answer(question: question, excerpts: shown.map(\.text))
        if AppleIntelligenceAnswerer.isNotDiscussed(reply) {
            return VidurAnswer(text: VidurGroundedPrompt.notDiscussed(for: language), kind: .notFound)
        }
        let preferred = shown.filter { $0.kind != .summary }
        let citations = (preferred.isEmpty ? shown : preferred).prefix(2).map {
            VidurGroundedAnswerBuilder.citation(from: $0, question: question)
        }
        return VidurAnswer(text: VidurAnswerPolish.polish(reply, allowTask: true), citations: citations, kind: .generated,
                           notice: "Written by Apple Intelligence on this iPhone from the sources below.")
    }
}

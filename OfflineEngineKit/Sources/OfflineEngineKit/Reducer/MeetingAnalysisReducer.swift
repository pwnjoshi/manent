import Foundation

/// A cleaned, evidence-preserving representation used by the app's minutes,
/// task review, export and Vidur surfaces.
public struct ReducedMeetingAnalysis: Sendable {
    public let executiveSummary: String
    public let discussion: [SupportedPoint]
    public let decisions: [SupportedPoint]
    /// Undecided, hypothetical or still-open matters. Never mixed into decisions.
    public let openIssues: [SupportedPoint]
    public let tasks: [SuggestedTask]
    public let checkpoint: MeetingAnalysisCheckpoint
    /// Topics the meeting covered, in order of appearance, derived from agenda statements,
    /// topic shifts and open issues. Short Title-case phrases for an editable agenda.
    public let agendaTopics: [String]
    /// Document-grade minutes: topics with outcomes, formal resolutions, contextual actions,
    /// formal open issues, suggested attendees and an English executive summary.
    public let minutes: MinutesContent
}

/// Converts independent chunk outputs into one coherent meeting record. It does
/// not invent facts: every retained or supplemented item carries an exact quote
/// from a transcript turn and remains subject to user review.
public enum MeetingAnalysisReducer {
    /// - Parameters:
    ///   - participants: Named attendees. Only these names (or a name written in the
    ///     sentence itself) can become a task owner.
    ///   - speakerNames: Maps a transcript speaker label to the attendee the user named,
    ///     so first-person commitments ("I will ...") can receive an owner.
    public static func reduce(_ checkpoint: MeetingAnalysisCheckpoint, participants: [String] = [],
                              speakerNames: [String: String] = [:], meetingDate: Date? = nil,
                              timeZone: TimeZone = TimeZone.current) -> ReducedMeetingAnalysis {
        let verifiedTurns = checkpoint.excludingUnresolvedCaptions(from: checkpoint.turns)
        // A vocative ("Pawan, ...") names the next voice; a self-introduction names the current one.
        // Names a person gave to voices, kept apart from the ones inferred below.
        let confirmedSpeakerNames = speakerNames
        let speakerNames = SpeakerNameInference.infer(turns: verifiedTurns, participants: participants,
                                                      speakerNames: speakerNames)
        let context = ExtractionContext(participants: participants, speakerNames: speakerNames)
        // Every check reads the spoken words. Where a Hindi turn has a checked English translation, the model's
        // English discussion and decisions may also be matched against that translation (`glossed`); task checks
        // never are, so translation cannot change which tasks are found.
        let grounding = Grounding(turns: verifiedTurns, translations: checkpoint.translations)
        let hindi = HindiMeetingExtractor.analyze(verifiedTurns, context: context)
        let verifiedAnalysis = checkpoint.analysis.map { $0.sanitized(against: verifiedTurns) }
        let generatedDiscussion = verifiedAnalysis.flatMap(\.discussion)
        let generatedDecisions = verifiedAnalysis.flatMap(\.decisions)
        let generatedOpenIssues = verifiedAnalysis.flatMap(\.openIssues)
        let generatedTasks = verifiedAnalysis.flatMap(\.tasks)

        // A decision needs evidence of an actual resolution. Prefer the
        // transcript extractor's wording when it found the same decision.
        var openCandidates = generatedOpenIssues.compactMap(cleanedPoint).filter {
            hasRelevantEvidence($0, grounding, glossed: true) && isUndecidedPoint($0, grounding)
        }
        let deterministicDecisions = explicitDecisions(in: verifiedTurns, hindi: hindi) + hindiDecisionPoints(hindi)
        let decisionSources = deterministicDecisions.flatMap(\.evidence)
        // Deterministic requests and commitments found in the transcript itself.
        let floorTasks = ActionExtractor.tasks(in: verifiedTurns, context: context, hindi: hindi)
        let requestSentences = Set(floorTasks.compactMap { $0.evidence.first }.map { normalize($0.quote) })
        var decisionCandidates: [SupportedPoint] = []
        for point in generatedDecisions.compactMap(cleanedPoint) {
            if isUndecidedPoint(point, grounding) || isRequestOnly(point, grounding, requestSentences) {
                continue
            } else if !point.evidence.contains(where: { citation in
                          decisionSources.contains { source in
                              source.turnID == citation.turnID &&
                                  !sentenceKeys([source], grounding).isDisjoint(with: sentenceKeys([citation], grounding))
                          }
                      }),
                      (focus(for: point.text, evidence: point.evidence, grounding, glossed: true).sentences
                        + grounding.glossSentences(for: point.evidence)).contains(where: DecisionExtractor.isDecision),
                      hasRelevantEvidence(point, grounding, glossed: true) {
                decisionCandidates.append(englishPoint(point))
            }
        }
        var discussionCandidates: [SupportedPoint] = []
        for point in generatedDiscussion.compactMap(cleanedPoint) {
            guard hasRelevantEvidence(point, grounding, glossed: true) else { continue }
            let cited = focus(for: point.text, evidence: point.evidence, grounding, glossed: true).sentences
            let gloss = grounding.glossSentences(for: point.evidence)
            if DecisionExtractor.isDecision(point.text), !(cited + gloss).contains(where: DecisionExtractor.isDecision) { continue }
            let clauses = point.text.components(separatedBy: " and ")
            let sourceWords = Set(cited.flatMap { stems($0).union(stems(HindiText.englishPhrase($0))) })
                .union(gloss.flatMap { stems($0) })
            guard clauses.allSatisfy({ !stems($0).isDisjoint(with: sourceWords) }) else { continue }
            if isUndecidedPoint(point, grounding) { openCandidates.append(point) } else { discussionCandidates.append(point) }
        }
        // An explicit "not decided" or "pending" wins over a model claim that the same matter was settled.
        let deterministicOpen = unresolvedOutcomes(in: verifiedTurns, hindi: hindi) + hindiOpenPoints(hindi)
        let openPool = openCandidates + deterministicOpen
        let openSubjects = openSubjectSets(openPool)
        decisionCandidates = decisionCandidates.filter { !claimsOpenMatterSettled($0, openSubjects, requireClaim: false) }
        discussionCandidates = discussionCandidates.filter { !claimsOpenMatterSettled($0, openSubjects, requireClaim: true) }

        var decisions = deduplicatePoints(decisionCandidates)
        // In a Devanagari transcript the model's decision and the grammar's decision about the same subject are
        // one decision, written with the grammar's wording.
        decisions = hindi.hasDevanagari
            ? mergeBySubject(model: decisions, deterministic: deterministicDecisions)
            : mergePoints(decisions, with: deterministicDecisions)
        decisions.removeAll { isContentlessDecision($0.text) }
        var seenDecisionQuotes = Set<String>()
        decisions = decisions.filter { point in
            let quotes = Set(point.evidence.map { $0.turnID + "|" + normalize($0.quote) })
            guard !quotes.isSubset(of: seenDecisionQuotes) else { return false }
            seenDecisionQuotes.formUnion(quotes)
            return true
        }

        decisions = removeRescindedDecisions(decisions, turns: verifiedTurns)
        var openIssues = deduplicateOpenIssues(openPool, grounding)
        decisions.removeAll { decision in
            openIssues.contains { nearDuplicate(decision.text, $0.text) || sharesFocus(decision, $0, grounding) }
        }

        var discussion = deduplicatePoints(discussionCandidates).compactMap { point -> SupportedPoint? in
            let text = teamVoice(strippedSpeakerPrefix(point.text))
            guard !isDiscussionNoise(text, turns: verifiedTurns), !isInstructionOrFragment(text) else { return nil }
            return SupportedPoint(text: text, evidence: point.evidence)
        }
        // Points from the discussion pass that still hold come first. A per-chunk point is kept only when it cites
        // other turns, is not a near repeat, and is not first- or second-person speech.
        if let written = checkpoint.writtenDiscussion, !written.isEmpty {
            let people = participants + speakerNames.values.sorted()
            let checked = MinutesDiscussionWriter.verified(written, turns: verifiedTurns,
                                                           translations: checkpoint.translations,
                                                           speakerNames: speakerNames, people: people)
            if !checked.isEmpty {
                let citedTurns = Set(checked.flatMap { $0.evidence.map(\.turnID) })
                let remaining = discussion.filter { point in
                    !point.evidence.contains { citedTurns.contains($0.turnID) }
                        && !checked.contains { nearDuplicate($0.text, point.text) }
                        && !MinutesRegex.matches(#"(?i)\b(?:we|our|us|i|you|your)\b"#, in: point.text)
                }
                discussion = checked + remaining
            }
        }
        discussion.removeAll { item in
            decisions.contains { nearDuplicate(item.text, $0.text) }
                || openIssues.contains { nearDuplicate(item.text, $0.text) || sharesFocus(item, $0, grounding) }
        }
        discussion = Array(discussion.prefix(16))
        decisions = Array(decisions.prefix(12))
        openIssues = Array(openIssues.prefix(12)).compactMap { point in
            openQuestionText(point.text).map { SupportedPoint(text: $0, evidence: point.evidence) }
        }

        var turnOrder: [String: Int] = [:]
        for (index, turn) in verifiedTurns.enumerated() where turnOrder[turn.id] == nil { turnOrder[turn.id] = index }
        // A sentence that settles or defers a matter is a decision or an open issue, never also a task.
        let settledSentences: Set<String> = hindi.hasDevanagari
            ? sentenceKeys(decisions.flatMap { $0.evidence } + openIssues.flatMap { $0.evidence }, grounding)
            : []
        let openMatters = openSubjectSets(openIssues)
        var modelTasks: [SuggestedTask] = []
        // With the two task steps available, their findings replace the per-chunk model tasks.
        for generated in checkpoint.taskFindings == nil ? generatedTasks : [] {
            guard let cleaned = cleanedTask(generated) else { continue }
            let focused = focus(for: cleaned.title, evidence: cleaned.evidence, grounding)
            let citedIDs = Set(cleaned.evidence.map(\.turnID))
            let sourceKeys = Set(focused.sentences.map(normalize))
            let extracted = floorTasks.filter { task in
                let shared = task.evidence.filter { citedIDs.contains($0.turnID) }
                return !sourceKeys.isDisjoint(with: sentenceKeys(shared, grounding))
            }
            let citedWords = Set(focused.sentences.flatMap { stems(HindiText.englishPhrase($0)) })
            let actionObjects = Set(verbAndObject(cleaned.title).object.map(stem))
            // The transcript extractor supplies assignments when it identifies the
            // actual assignee, including reviewed speakers and accepted requests.
            let deadline = TaskGrounding.verifiedDeadline(cleaned.deadlineText, in: focused.sentences)
            let candidate = SuggestedTask(title: cleaned.title, category: cleaned.category, owner: nil,
                                         deadlineText: deadline, priority: cleaned.priority, evidence: cleaned.evidence)
            guard focused.matched, !actionObjects.isDisjoint(with: citedWords),
                  TaskGrounding.claimDetailsMatch(cleaned.title, cited: focused.sentences),
                  !extracted.contains(where: { sameTask(candidate, $0, order: turnOrder) }),
                  !extracted.isEmpty || hasExplicitRequest(focused.sentences) || hasHindiRequestOrPromise(focused.sentences)
            else { continue }
            guard isGroundedCommitment(candidate, grounding) else { continue }
            guard !ActionExtractor.isRefusedRequest(evidence: candidate.evidence, in: verifiedTurns) else { continue }
            guard !overlapsSettled(candidate, settledSentences, grounding) else { continue }
            guard !isNonActionTask(candidate, grounding, openMatters) else { continue }
            modelTasks.append(englishTask(candidate))
        }
        var tasks: [SuggestedTask]
        if let findings = checkpoint.taskFindings {
            let owners = TaskFindingPlanner.candidateNames(turns: verifiedTurns, participants: participants,
                                                           speakerNames: speakerNames)
            let found = tasksFromFindings(findings, turns: verifiedTurns, floor: floorTasks, owners: owners,
                                          speakerNames: speakerNames,
                                          confirmedSpeakerNames: confirmedSpeakerNames)
            // A rule task on a sentence the model steps already handled is the same task; the checked finding wins.
            let handled = sentenceKeys(found.flatMap { $0.evidence.prefix(1) }, grounding)
            let remaining = floorTasks.filter { sentenceKeys(Array($0.evidence.prefix(1)), grounding).isDisjoint(with: handled) }
            tasks = mergeTasks(deduplicateTasks(found, order: turnOrder), with: remaining, order: turnOrder)
            tasks = tasks.map { task in
                SuggestedTask(title: tidyTaskTitle(task.title), category: task.category, owner: task.owner,
                              deadlineText: task.deadlineText, priority: task.priority, evidence: task.evidence)
            }
        } else {
            tasks = deduplicateTasks(modelTasks, order: turnOrder)
            tasks = mergeTasks(tasks, with: floorTasks, order: turnOrder)
        }
        tasks = supersedeReassignedTasks(tasks, order: turnOrder)
        tasks = Array(applyLaterTaskUpdates(reconcileExplicitTransfers(tasks, order: turnOrder),
                                      turns: verifiedTurns, order: turnOrder).prefix(24))
        tasks.removeAll { isClippedTaskTitle($0.title) }
        if checkpoint.taskFindings != nil {
            // A request the model steps turned into a task ("if you can find a lighter model ...") is not also an
            // open question.
            let taskSentences = sentenceKeys(tasks.flatMap { $0.evidence.prefix(1) }, grounding)
            openIssues.removeAll { issue in
                let keys = sentenceKeys(issue.evidence, grounding)
                return !keys.isEmpty && keys.isSubset(of: taskSentences)
            }
        }

        let ranked = (checkpoint.rankedOverviewFacts ?? []).filter { fact in
            discussion.contains { candidate in
                candidate.text == fact.text && candidate.evidence.elementsEqual(fact.evidence) { $0.turnID == $1.turnID && $0.quote == $1.quote }
            }
        }
        // The overview pass may return a copy edit of each fact it picked. A line replaces its fact only when it
        // keeps the fact's words in order and passes the overview sentence rules; the evidence stays the fact's.
        var overviewFacts = ranked
        if let lines = checkpoint.draftedOverviewLines, let picked = checkpoint.rankedOverviewFacts,
           lines.count == picked.count {
            let overviewNames = MinutesBuilder.overviewNames(turns: verifiedTurns, participants: participants,
                                                             speakerNames: speakerNames, tasks: tasks)
            for (fact, line) in zip(picked, lines) {
                guard let index = overviewFacts.firstIndex(where: { $0.text == fact.text }),
                      let checked = verifiedOverviewContext(line, source: overviewFacts[index],
                                                            turns: verifiedTurns, names: overviewNames) else { continue }
                overviewFacts[index] = checked
            }
        }
        let overviewDiscussion = overviewFacts.isEmpty ? discussion : overviewFacts
        var executiveSummary = composeExecutiveSummary(discussion: overviewDiscussion, decisions: decisions)
        var minutes = MinutesBuilder.build(MinutesBuilder.Input(
            turns: verifiedTurns, hindi: hindi, decisions: decisions, discussion: discussion, rankedDiscussion: overviewFacts,
            openIssues: openIssues, tasks: tasks,
            participants: participants, speakerNames: speakerNames, meetingDate: meetingDate, timeZone: timeZone))
        if !minutes.executiveSummary.isEmpty { executiveSummary = minutes.executiveSummary }
        // Captions that were never resolved were not sent for translation, so they are not counted as failures.
        minutes.languageNote = TranscriptTranslation.languageNote(turns: verifiedTurns,
                                                                  translations: checkpoint.translations)
        // The deterministic path is primary whenever it found structure, for any script. Model discussion
        // that copies the transcript, or is not English, never reaches Discussion or the summary.
        if hindi.isActive {
            let composed = composeMinutes(hindi, minutes: minutes)
            if HindiText.looksHindi(executiveSummary) {
                executiveSummary = hindiFallbackSummary
            }
            var merged = composed
            for point in discussion where !isTranscriptCopy(point, turns: verifiedTurns) {
                if !merged.contains(where: { nearDuplicate($0.text, point.text) }) { merged.append(point) }
            }
            discussion = Array(merged.prefix(16))
        }
        // The summary pass's paragraph replaces the template overview when the same facts it was written from still
        // support its opening sentence. Unsupported later sentences are dropped; see MinutesSummaryWriter.verify.
        if let written = checkpoint.writtenSummary {
            let facts = SummaryFacts.make(turns: verifiedTurns, participants: participants, speakerNames: speakerNames,
                                          discussion: discussion, decisions: decisions, tasks: tasks, minutes: minutes)
            if let verified = MinutesSummaryWriter.verify(written, facts: facts, turns: verifiedTurns) {
                let cited = uniqueEvidence((decisions + discussion).flatMap(\.evidence) + tasks.flatMap(\.evidence))
                executiveSummary = verified
                minutes = minutes.replacingSummary(verified, evidence: Array(cited.prefix(12)))
            }
        }
        // The stored checkpoint carries the document-grade wording: contextual action titles, formal
        // resolutions and formal open issues, each with its original evidence.
        var storedTasks: [SuggestedTask] = []
        for (index, task) in tasks.enumerated() {
            guard index < minutes.actions.count else { storedTasks.append(task); continue }
            let action = minutes.actions[index]
            storedTasks.append(SuggestedTask(title: action.title, category: task.category, owner: action.owner ?? task.owner,
                                             deadlineText: action.deadlineText ?? task.deadlineText, priority: task.priority,
                                             evidence: task.evidence))
        }
        var storedDecisions: [SupportedPoint] = []
        for (index, point) in decisions.enumerated() {
            let formal = index < minutes.resolutions.count ? minutes.resolutions[index].text : point.text
            storedDecisions.append(SupportedPoint(text: formal, evidence: point.evidence))
        }
        var storedOpen: [SupportedPoint] = []
        for (index, point) in openIssues.enumerated() {
            let formal = index < minutes.openIssues.count ? minutes.openIssues[index].text : point.text
            storedOpen.append(SupportedPoint(text: formal, evidence: point.evidence))
        }
        let stored = LocalAnalysisResult(discussion: discussion, decisions: storedDecisions, tasks: storedTasks,
                                         openIssues: storedOpen)
        var normalized = checkpoint
        normalized.analysis = [stored]
        normalized.analyzedChunks = 1
        normalized.chunkTurnIDs = [checkpoint.turns.map(\.id)]
        normalized.minutes = minutes
        return ReducedMeetingAnalysis(executiveSummary: executiveSummary, discussion: discussion,
                                      decisions: decisions, openIssues: openIssues, tasks: tasks,
                                      checkpoint: normalized, agendaTopics: hindi.agendaTopics, minutes: minutes)
    }

    private static let hindiFallbackSummary =
        "This meeting was held in Hindi. Review the decisions, tasks and open issues below, or open the transcript, for details."

    /// Discussion points composed from the deterministic findings. Devanagari and romanized Hindi use the
    /// outcome-oriented composer; other meetings use the rephrased topic bullets.
    private static func composeMinutes(_ hindi: HindiAnalysis, minutes: MinutesContent) -> [SupportedPoint] {
        if !hindi.decisions.isEmpty || !hindi.openIssues.isEmpty || !hindi.opinions.isEmpty {
            return MinutesComposer.discussion(hindi)
        }
        var points: [SupportedPoint] = []
        for topic in minutes.topics where !topic.evidence.isEmpty {
            let text = topic.title + ": " + topic.discussion.joined(separator: " ")
            points.append(SupportedPoint(text: text, evidence: topic.evidence))
        }
        return points
    }

    /// A model point that is not English or that nearly repeats a transcript sentence adds nothing to minutes.
    private static func isTranscriptCopy(_ point: SupportedPoint, turns: [AnalysisTurn]) -> Bool {
        isTranscriptCopy(text: point.text, turns: turns)
    }

    /// True when the text is not English or when at least 70% of its meaningful words sit in one transcript sentence.
    static func isTranscriptCopy(text: String, turns: [AnalysisTurn]) -> Bool {
        if HindiText.looksHindi(text) { return true }
        let tokens = meaningfulTokens(text)
        guard !tokens.isEmpty else { return false }
        for turn in turns {
            for sentence in sentences(in: turn.text) {
                let other = meaningfulTokens(sentence)
                if other.isEmpty { continue }
                let overlap = Double(tokens.intersection(other).count) / Double(tokens.count)
                if overlap >= 0.7 { return true }
            }
        }
        return false
    }

    private static let decisionFillerWords: Set<String> = ["final", "decided", "agreed", "finalized", "finalised", "approved", "settled", "done",
        "confirmed", "okay", "ok", "yes", "fine", "good", "hai", "hain", "ho", "gaya", "hua", "tay",
        "yahi", "yehi", "ye", "yeh", "yah"]

    /// "That is final." says a decision was settled but not which one.
    private static func isContentlessDecision(_ text: String) -> Bool {
        let tokens = meaningfulTokens(text)
        return tokens.isEmpty || tokens.isSubset(of: decisionFillerWords)
    }

    private static func hindiDecisionPoints(_ hindi: HindiAnalysis) -> [SupportedPoint] {
        hindi.decisions.map { SupportedPoint(text: polished($0.text), evidence: uniqueEvidence($0.evidence)) }
    }

    private static func hindiOpenPoints(_ hindi: HindiAnalysis) -> [SupportedPoint] {
        hindi.openIssues.map { SupportedPoint(text: polished($0.text), evidence: uniqueEvidence($0.evidence)) }
    }

    private static func cleanedPoint(_ point: SupportedPoint) -> SupportedPoint? {
        let text = polished(point.text)
        guard isSubstantive(text), !point.evidence.isEmpty else { return nil }
        return SupportedPoint(text: text, evidence: uniqueEvidence(point.evidence))
    }

    /// A diarization label ("S1", "Speaker 2", "SPEAKER_00") is not a person.
    /// Map it to the attendee the user linked it to, otherwise leave the owner empty.
    static func isSpeakerLabel(_ value: String, knownLabels: Set<String>) -> Bool {
        let normalized = normalize(value)
        if knownLabels.contains(normalized) { return true }
        let compact = normalized.replacingOccurrences(of: " ", with: "")
        return compact.range(of: #"^(s|speaker|spk|speaker_)?\d+$"#, options: .regularExpression) != nil
            || compact.range(of: #"^speaker_?\d+$"#, options: .regularExpression) != nil
            || compact.range(of: #"^s\d+$"#, options: .regularExpression) != nil
    }

    private static func cleanedTask(_ task: SuggestedTask) -> SuggestedTask? {
        let title = polishedTask(task.title)
        guard isSubstantive(title), !task.evidence.isEmpty else { return nil }
        return SuggestedTask(title: title, category: task.category, owner: cleanedOptional(task.owner),
                             deadlineText: cleanedOptional(plausibleDeadline(task.deadlineText)), priority: task.priority,
                             evidence: uniqueEvidence(task.evidence))
    }

    /// A small model sometimes copies Devanagari words into an English title. Loanwords are restored to
    /// English and any other word is spelled in Latin letters.
    private static func englishTask(_ task: SuggestedTask) -> SuggestedTask {
        guard HindiText.containsDevanagari(task.title) else { return task }
        return SuggestedTask(title: polishedTask(HindiText.englishPhrase(task.title)), category: task.category,
                             owner: task.owner, deadlineText: task.deadlineText, priority: task.priority,
                             evidence: task.evidence)
    }

    private static func englishPoint(_ point: SupportedPoint) -> SupportedPoint {
        guard HindiText.containsDevanagari(point.text) else { return point }
        return SupportedPoint(text: HindiText.englishPhrase(point.text), evidence: point.evidence)
    }

    /// A deadline is a time expression. Words a model copied from an undecided or negated sentence
    /// ("abhi tay nahi hua") are not one and are dropped.
    static func plausibleDeadline(_ value: String?) -> String? {
        guard let value = value else { return nil }
        let keys = HindiText.tokenize(value).map { $0.key }
        guard !keys.isEmpty else { return nil }
        let timeWords: Set<String> = [
            "kal", "parso", "aaj", "tak", "hafte", "mahine", "subah", "shaam", "raat", "tomorrow", "today", "tonight",
            "eod", "eow", "cob", "noon", "week", "month", "day", "days", "hour", "hours", "minutes", "morning",
            "evening", "afternoon", "weekend", "next", "end", "by", "before", "within", "after", "this"
        ]
        let statementWords: Set<String> = [
            "nahi", "nahin", "hua", "hui", "hai", "hain", "tha", "gaya", "tay", "decide", "decided", "pending", "not",
            "yet", "hoga", "karna"
        ]
        let hasTime = value.rangeOfCharacter(from: .decimalDigits) != nil
            || keys.contains { timeWords.contains($0) || HindiText.weekdays.contains($0) || HindiText.months.contains($0) }
        if hasTime { return value }
        return keys.contains { statementWords.contains($0) } ? nil : value
    }

    private static func sentenceKeys(_ evidence: [SourceEvidence], _ grounding: Grounding) -> Set<String> {
        var keys = Set<String>()
        for item in evidence {
            for sentence in grounding.sentences(for: [item]) { keys.insert(item.turnID + "\u{0}" + normalize(sentence)) }
        }
        return keys
    }

    private static func overlapsSettled(_ task: SuggestedTask, _ settled: Set<String>, _ grounding: Grounding) -> Bool {
        guard !settled.isEmpty else { return false }
        return !sentenceKeys(task.evidence, grounding).isDisjoint(with: settled)
    }

    private static func composeExecutiveSummary(discussion: [SupportedPoint], decisions: [SupportedPoint]) -> String {
        let discussion = discussion.filter { isSummaryContext($0.text) }
        var sentences: [String] = []
        if let first = discussion.first { sentences.append(first.text) }
        if decisions.isEmpty {
            sentences.append(contentsOf: discussion.dropFirst().prefix(2).map(\.text))
        } else {
            sentences.append(contentsOf: decisions.prefix(2).map(\.text))
        }
        return sentences.isEmpty ? "No substantive meeting outcomes were identified." : sentences.joined(separator: " ")
    }

    private static let contextFillers: Set<String> = ["basically", "actually", "um", "uh"]

    /// Checks the overview model's copy edit of one fact. It is kept only when it is short, English, states no
    /// detail the fact does not, and keeps every word of the fact in the same order (dropping "basically",
    /// "actually", "um" and "uh" is allowed), so names, numbers, negations and qualifiers survive. With `turns`
    /// and `names` it must also pass the shared overview sentence rules. The fact's evidence is kept.
    static func verifiedOverviewContext(_ draft: String, source: SupportedPoint, turns: [AnalysisTurn]? = nil,
                                        names: MinutesBuilder.OverviewNames? = nil) -> SupportedPoint? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 280, !text.contains("\n"), !HindiText.looksHindi(text),
              !source.evidence.isEmpty, isSummaryContext(text),
              TaskGrounding.claimDetailsMatch(text, cited: [source.text]) else { return nil }
        if let turns = turns, let names = names,
           !MinutesBuilder.isUsableOverviewSentence(text, turns: turns, names: names) { return nil }
        func words(_ value: String) -> [String] {
            clauseKey(value).split(separator: " ").map(String.init).filter { !contextFillers.contains($0) }
        }
        guard words(text) == words(source.text) else { return nil }
        return SupportedPoint(text: text, evidence: source.evidence)
    }

    private static let summaryAcknowledgements: Set<String> = ["yes", "yes i have been", "okay", "sure", "oh yeah"]

    static func isSummaryContext(_ text: String) -> Bool {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.hasSuffix("?"), !cleaned.hasSuffix("..."),
              !cleaned.hasSuffix("\u{2026}") else { return false }
        let key = clauseKey(cleaned)
        let opening = [
            " okay so ", " can i get a quick ", " let's get started ", " let's call it a day ",
            " so given this ", " given this we understand "
        ]
        // An instruction belongs in the action list once its evidence is checked, not in the overview.
        let directive = #"(?i)^(?:(?:and|also|then|please)\s+)+(?:look|check|review|send|work|allocate)\b"#
        guard MinutesRegex.firstMatch(directive, in: cleaned) == nil else { return false }
        // A clipped turn that opens with filler and an isolated activity or a vague reference has no clear subject.
        let fragment = #"(?i)^(?:(?:basically|just)\s+[a-z]+ing\b|(?:so\s+)?(?:that|it)(?:['\x{2019}]ll|\s+will)\b)"#
        guard MinutesRegex.firstMatch(fragment, in: cleaned) == nil else { return false }
        return !opening.contains { key.hasPrefix($0) } && !summaryAcknowledgements.contains(normalize(cleaned))
    }

    private static func deduplicatePoints(_ values: [SupportedPoint]) -> [SupportedPoint] {
        var result: [SupportedPoint] = []
        for value in values {
            if let index = result.firstIndex(where: { nearDuplicate($0.text, value.text) }) {
                let preferred = value.text.count > result[index].text.count ? value.text : result[index].text
                result[index] = SupportedPoint(text: preferred,
                    evidence: uniqueEvidence(result[index].evidence + value.evidence))
            } else {
                result.append(value)
            }
        }
        return result
    }

    private static func mergePoints(_ lhs: [SupportedPoint], with rhs: [SupportedPoint]) -> [SupportedPoint] {
        deduplicatePoints(lhs + rhs)
    }

    static func deduplicateTasks(_ values: [SuggestedTask], modelCount: Int = Int.max,
                                         order: [String: Int] = [:]) -> [SuggestedTask] {
        var result: [SuggestedTask] = []
        var overridden = Set<Int>()
        for (offset, task) in values.enumerated() {
            if let index = result.firstIndex(where: { sameTask($0, task, order: order) }) {
                let current = result[index]
                // Keep the version that carries more actionable detail (owner,
                // deadline); fill any remaining gaps from the other.
                let preferNew = completeness(task) > completeness(current)
                let primary = preferNew ? task : current
                let secondary = preferNew ? current : task
                let equal = completeness(task) == completeness(current)
                var title = equal && secondary.title.count > primary.title.count ? secondary.title : primary.title
                let other = title == primary.title ? secondary.title : primary.title
                // An English title beats one that still holds Devanagari, and the deterministic title beats
                // the model's when both describe the same Hindi sentence.
                if HindiText.containsDevanagari(title), !HindiText.containsDevanagari(other) { title = other }
                var deadline = primary.deadlineText ?? secondary.deadlineText
                if offset >= modelCount, index < modelCount, !overridden.contains(index), isHindiGrounded(task) {
                    title = task.title
                    overridden.insert(index)
                    // The deterministic deadline keeps the spoken form ("फ्राइडे तक") that the minutes translate.
                    if let spoken = task.deadlineText, let model = deadline, deadlineKey(spoken) == deadlineKey(model) {
                        deadline = spoken
                    }
                }
                result[index] = SuggestedTask(
                    title: title,
                    category: primary.category == "Other" ? secondary.category : primary.category,
                    owner: primary.owner ?? secondary.owner,
                    deadlineText: deadline,
                    priority: primary.priority ?? secondary.priority,
                    evidence: uniqueEvidence(primary.evidence + secondary.evidence)
                )
            } else {
                result.append(task)
            }
        }
        return result
    }

    /// Resolve an explicit later handoff when exactly one earlier action has
    /// the same verb and deliverable. Keep both quotes for review.
    private static func reconcileExplicitTransfers(
        _ tasks: [SuggestedTask], order: [String: Int]
    ) -> [SuggestedTask] {
        func position(_ task: SuggestedTask) -> Int {
            task.evidence.compactMap { order[$0.turnID] }.min() ?? Int.max
        }
        let chronological = tasks.enumerated().sorted { lhs, rhs in
            let left = position(lhs.element), right = position(rhs.element)
            return left == right ? lhs.offset < rhs.offset : left < right
        }
        var result: [SuggestedTask] = []
        for (_, task) in chronological {
            let explicitTransfer = task.evidence.contains { clauseKey($0.quote).hasSuffix(" instead ") }
            guard explicitTransfer, let owner = task.owner else {
                result.append(task)
                continue
            }
            let title = task.title.replacingOccurrences(of: #"(?i)[,\s]+instead[.!?]*$"#, with: "", options: .regularExpression)
            let deliverable = verbAndObject(title)
            let related = result.indices.filter { index in
                let earlier = result[index]
                guard let previousOwner = earlier.owner, normalize(previousOwner) != normalize(owner),
                      position(earlier) < position(task) else { return false }
                let previous = verbAndObject(earlier.title)
                return !deliverable.verb.isEmpty && !deliverable.object.isEmpty
                    && previous.verb == deliverable.verb && previous.object == deliverable.object
            }
            guard related.count == 1, let index = related.first else {
                result.append(task)
                continue
            }
            result[index] = SuggestedTask(title: title, category: task.category, owner: owner,
                deadlineText: task.deadlineText, priority: task.priority,
                evidence: uniqueEvidence(task.evidence + result[index].evidence))
        }
        return result
    }

    private static let completionVerbs = ["sent": "send", "shared": "share", "submitted": "submit",
        "delivered": "deliver", "published": "publish", "booked": "book"]

    /// Apply updates to an unambiguous named deliverable after its latest assignment.
    private static func applyLaterTaskUpdates(
        _ tasks: [SuggestedTask], turns: [AnalysisTurn], order: [String: Int]
    ) -> [SuggestedTask] {
        var updated = tasks
        var closed = Set<Int>()
        let deadlineChange = #"(?i)^(.+?) (?:is now due|has been moved to|is due instead on) (.+)$"#
        for (turn, pieces) in zip(turns, ActionExtractor.sentencePieces(turns)) {
            guard let position = order[turn.id] else { continue }
            for sentence in pieces {
                let text = ActionExtractor.core(sentence)
                let changedSubject = MinutesRegex.firstMatch(deadlineChange, in: text, group: 1)
                let deadline = MinutesRegex.firstMatch(deadlineChange, in: text, group: 2).flatMap {
                    MinutesRegex.firstMatch(DueDateResolver.datePhrasePattern, in: $0) == $0 ? $0 : nil
                }
                let closingSubject = MinutesRegex.firstMatch(
                    #"(?i)^(.+?) (?:has been|was|is) (?:already )?(?:cancelled|canceled|completed|sent|shared|submitted|delivered|published|booked)$"#,
                    in: text, group: 1)
                guard let subject = deadline == nil ? closingSubject : changedSubject else { continue }
                let words = normalize(subject).split(separator: " ").map(String.init)
                let object = Set(words.filter { !objectFiller.contains($0) }.map(stem))
                guard !object.isEmpty else { continue }
                let verb = normalize(text).split(separator: " ").last.flatMap { completionVerbs[String($0)] }
                let requiredClass = verb.map { verbClasses[$0] ?? $0 }
                let candidates = updated.indices.filter { index in
                    guard !closed.contains(index),
                          let latest = updated[index].evidence.compactMap({ order[$0.turnID] }).max(),
                          latest < position else { return false }
                    let task = verbAndObject(updated[index].title)
                    return task.object == object && (requiredClass == nil || requiredClass == task.verb)
                }
                guard candidates.count == 1, let index = candidates.first else { continue }
                if let deadline {
                    let task = updated[index]
                    updated[index] = SuggestedTask(title: task.title, category: task.category, owner: task.owner,
                        deadlineText: deadline, priority: task.priority,
                        evidence: task.evidence + [SourceEvidence(turnID: turn.id, quote: sentence)])
                } else {
                    closed.insert(index)
                }
            }
        }
        return updated.enumerated().compactMap { closed.contains($0.offset) ? nil : $0.element }
    }
}

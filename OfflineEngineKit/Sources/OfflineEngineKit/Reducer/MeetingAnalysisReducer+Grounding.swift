import Foundation

extension MeetingAnalysisReducer {
    // MARK: - Grounding

    /// Resolves a model quote (often only a fragment such as "change the design")
    /// to the whole transcript sentence that contains it, because the negation
    /// that governs a fragment lives in the surrounding sentence.
    struct Grounding {
        let turns: [String: AnalysisTurn]
        /// Checked English text of translated turns, by turn ID. Only used where a check asks for it.
        let english: [String: String]

        init(turns: [AnalysisTurn], translations: [TurnTranslation]? = nil) {
            self.turns = Dictionary(turns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var english: [String: String] = [:]
            for item in translations ?? [] where english[item.turnID] == nil {
                guard let turn = self.turns[item.turnID], turn.text == item.source, !item.english.isEmpty else { continue }
                english[item.turnID] = item.english
            }
            self.english = english
        }

        /// Sentences of the English translation of every cited turn that has one.
        func glossSentences(for evidence: [SourceEvidence]) -> [String] {
            guard !english.isEmpty else { return [] }
            var seen = Set<String>()
            return evidence.compactMap { item in seen.insert(item.turnID).inserted ? english[item.turnID] : nil }
                .flatMap { MeetingAnalysisReducer.sentences(in: $0) }
        }

        /// The English translation of the turn that holds `sentence`, among the cited turns.
        func gloss(of sentence: String, in evidence: [SourceEvidence]) -> String? {
            guard !english.isEmpty else { return nil }
            return evidence.lazy.compactMap { item -> String? in
                guard let text = english[item.turnID], self.turns[item.turnID]?.text.contains(sentence) == true else { return nil }
                return text
            }.first
        }

        func sentences(for evidence: [SourceEvidence]) -> [String] {
            var result: [String] = []
            for item in evidence {
                var expanded: [String] = []
                if let text = turns[item.turnID]?.text, let quoteRange = text.range(of: item.quote) {
                    text.enumerateSubstrings(in: text.startIndex..<text.endIndex,
                                             options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
                        if range.overlaps(quoteRange) {
                            let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !value.isEmpty { expanded.append(value) }
                        }
                    }
                }
                if expanded.isEmpty { expanded = MeetingAnalysisReducer.sentences(in: item.quote) }
                result.append(contentsOf: expanded)
            }
            return result
        }
    }

    struct Focus {
        /// Sentences that best support the claim.
        let sentences: [String]
        /// False when no sentence shares a word with the claim.
        let matched: Bool
        /// Every sentence cited by the claim.
        let all: [String]
    }

    /// - Parameter glossed: also score each cited sentence by the English translation of its turn, for model
    ///   points written from the English processing transcript. Off for tasks.
    static func focus(for text: String, evidence: [SourceEvidence], _ grounding: Grounding,
                              glossed: Bool = false) -> Focus {
        let target = stems(text)
        let all = grounding.sentences(for: evidence)
        let scores = all.map { sentence -> Int in
            var words = stems(sentence).union(stems(HindiText.englishPhrase(sentence)))
            if glossed, let gloss = grounding.gloss(of: sentence, in: evidence) { words.formUnion(stems(gloss)) }
            return target.intersection(words).count
        }
        let best = scores.max() ?? 0
        guard best > 0 else { return Focus(sentences: all, matched: false, all: all) }
        var supporting: [String] = []
        for (index, sentence) in all.enumerated() where scores[index] == best { supporting.append(sentence) }
        return Focus(sentences: supporting, matched: true, all: all)
    }

    static func hasRelevantEvidence(_ point: SupportedPoint, _ grounding: Grounding,
                                            glossed: Bool = false) -> Bool {
        let found = focus(for: point.text, evidence: point.evidence, grounding, glossed: glossed)
        // A checked translation keeps every number of its source, so its digits may support the claim's.
        let gloss = glossed ? grounding.glossSentences(for: point.evidence) : []
        return found.matched && TaskGrounding.claimDetailsMatch(point.text, cited: found.sentences + gloss)
    }

    static func isUndecidedPoint(_ point: SupportedPoint, _ grounding: Grounding) -> Bool {
        let found = focus(for: point.text, evidence: point.evidence, grounding)
        guard !found.sentences.isEmpty else { return false }
        return found.sentences.allSatisfy(isUndecidedSentence)
    }

    static func isRequestOnly(_ point: SupportedPoint, _ grounding: Grounding,
                                      _ requestSentences: Set<String>) -> Bool {
        let found = focus(for: point.text, evidence: point.evidence, grounding)
        guard !found.all.isEmpty else { return false }
        return found.all.allSatisfy { requestSentences.contains(normalize($0)) && !DecisionExtractor.isDecision($0) }
    }

    private static func focusKeys(_ point: SupportedPoint, _ grounding: Grounding) -> Set<String> {
        let found = focus(for: point.text, evidence: point.evidence, grounding)
        // A claim that cites exactly one sentence is about that sentence, even
        // when the model paraphrased it with different words.
        guard found.matched || found.all.count == 1 else { return [] }
        return Set(found.sentences.map(normalize))
    }

    static func sharesFocus(_ lhs: SupportedPoint, _ rhs: SupportedPoint, _ grounding: Grounding) -> Bool {
        !focusKeys(lhs, grounding).isDisjoint(with: focusKeys(rhs, grounding))
    }

    static func deduplicateOpenIssues(_ values: [SupportedPoint], _ grounding: Grounding) -> [SupportedPoint] {
        var result: [SupportedPoint] = []
        for value in values {
            if let index = result.firstIndex(where: { nearDuplicate($0.text, value.text) || sharesFocus($0, value, grounding) }) {
                let preferred = value.text.count > result[index].text.count ? value.text : result[index].text
                result[index] = SupportedPoint(text: preferred,
                    evidence: uniqueEvidence(result[index].evidence + value.evidence))
            } else {
                result.append(value)
            }
        }
        return result
    }

    private static let decideVerbs = Set(["decide", "determine", "choose", "settle", "resolve", "tay"])

    /// A task needs a definite commitment behind it. It is rejected when the
    /// sentence that best supports it is negated, undecided, hypothetical or
    /// cancelled, and a "decide ..." task is never created from an undecided point.
    static func isGroundedCommitment(_ task: SuggestedTask, _ grounding: Grounding) -> Bool {
        let found = focus(for: task.title, evidence: task.evidence, grounding)
        guard !found.all.isEmpty else { return false }
        if found.matched {
            if found.sentences.allSatisfy(isNonCommittalSentence) { return false }
        } else if found.all.count > 1, found.all.contains(where: isNonCommittalSentence) {
            // The title matches none of several cited sentences, one of which is
            // non-committal: it is more likely invented from that sentence.
            return false
        }
        let first = normalize(task.title).split(separator: " ").first.map(String.init) ?? ""
        if decideVerbs.contains(first) {
            if !found.matched || found.all.contains(where: isUndecidedSentence) { return false }
        }
        return true
    }
}

import Foundation

extension MeetingAnalysisReducer {
    // MARK: - Open matters

    /// Words that describe the state of a matter ("not yet decided", "pending"), not the matter itself.
    private static let matterStatusWords: Set<String> = [
        "not", "yet", "pending", "still", "open", "undecided", "decision", "decide", "deciding", "discussed",
        "discussion", "reached", "taken", "up", "next", "remain", "remains", "has", "have", "been", "hasn",
        "haven", "tbd", "deferred", "defer", "later", "also", "too", "no", "was", "were", "raised"
    ]

    /// Stemmed content words of a decision, an open issue or a claim, without dates and status words.
    private static func subjectStems(_ text: String) -> Set<String> {
        var result = Set<String>()
        for word in decisionTokens(text) where !matterStatusWords.contains(word) {
            if HindiText.months.contains(word) { continue }
            if word.allSatisfy({ $0.isNumber }) { continue }
            result.insert(stem(word))
        }
        return result
    }

    static func openSubjectSets(_ points: [SupportedPoint]) -> [Set<String>] {
        var result: [Set<String>] = []
        for point in points {
            let subject = subjectStems(point.text)
            if !subject.isEmpty { result.append(subject) }
        }
        return result
    }

    /// The same matter: identical subjects, or one subject of two or more words inside the other.
    private static func sameMatter(_ lhs: Set<String>, _ rhs: Set<String>) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        guard min(lhs.count, rhs.count) >= 2 else { return false }
        return lhs.isSubset(of: rhs) || rhs.isSubset(of: lhs)
    }

    private static let outcomeClaims = ["agreed", "decided", "resolved", "approved", "adopted", "finaliz", "go with", "going with",
        "selected", "chosen", "settled", "confirmed", "will be"]

    private static let outcomeNegations = ["not ", "no decision", "n't", "undecided", "pending", "yet to", "unresolved", "open"]

    /// A positive statement that something was agreed, decided or adopted.
    private static func assertsOutcome(_ text: String) -> Bool {
        let lower = text.lowercased()
        for marker in outcomeNegations where lower.contains(marker) { return false }
        for marker in outcomeClaims where lower.contains(marker) { return true }
        return false
    }

    /// True when a model decision (or an "agreed" discussion point) is about a matter the meeting left open.
    static func claimsOpenMatterSettled(_ point: SupportedPoint, _ matters: [Set<String>],
                                                requireClaim: Bool) -> Bool {
        if requireClaim, !assertsOutcome(point.text) { return false }
        let claim = subjectStems(point.text)
        for matter in matters where sameMatter(claim, matter) { return true }
        // A model decision only needs to touch the open matter ("the current design be adopted" while the
        // design change is pending). The wording differs from the open issue, so subset matching misses it.
        if !requireClaim {
            for matter in matters where !claim.intersection(matter).subtracting(genericMatterStems).isEmpty { return true }
        }
        return false
    }

    /// Stems too common to tie a decision to one open matter.
    private static let genericMatterStems: Set<String> = [
        "meeting", "next", "today", "tomorrow", "week", "plan", "team", "work", "item", "point", "issue", "time"
    ]

    private static let discussionVerbs: Set<String> = [
        "discuss", "decide", "determine", "deliberate", "debate", "brainstorm", "consider", "settle"
    ]
    private static let outcomeVerbs: Set<String> = ["handle", "finalize", "finalise", "settle", "resolve", "decide", "set", "fix"]

    private static let titleLeadWords: Set<String> = ["to", "please", "also", "then"]

    private static func titleWords(_ title: String) -> [String] {
        var words: [String] = []
        for piece in title.split(whereSeparator: { $0.isWhitespace }) {
            let word = String(piece).lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if !word.isEmpty { words.append(word) }
        }
        while words.count > 1, let first = words.first, titleLeadWords.contains(first) { words.removeFirst() }
        return words
    }

    private static func isDiscussionTitle(_ title: String) -> Bool {
        let words = titleWords(title)
        guard let first = words.first else { return false }
        if discussionVerbs.contains(first) { return true }
        return first == "talk" && words.count > 1 && words[1] == "about"
    }

    /// Someone is asked or promises to do it ("can you", "please", "I'll", "needs to").
    static func hasExplicitRequest(_ sentences: [String]) -> Bool {
        let pattern = #"(?i)\b(?:(?:can|could|would|will)\s+you|please|i'll|i\s+will|you'll|you\s+will|(?:needs?|has|have)\s+to|must|action\s+item)\b"#
        guard let regex = RegexCache.regex(pattern) else { return false }
        for raw in sentences {
            let sentence = raw.replacingOccurrences(of: "\u{2019}", with: "'")
            let range = NSRange(sentence.startIndex..<sentence.endIndex, in: sentence)
            if regex.firstMatch(in: sentence, options: [], range: range) != nil { return true }
        }
        return false
    }

    /// "Discuss X", "talk about X" and "decide X" describe the conversation, not an action, unless someone is
    /// explicitly asked to do it. A task that only restates a matter the meeting left open is not an action either.
    static func isNonActionTask(_ task: SuggestedTask, _ grounding: Grounding, _ matters: [Set<String>]) -> Bool {
        let parts = verbAndObject(task.title)
        if isDiscussionTitle(task.title) {
            if !hasExplicitRequest(grounding.sentences(for: task.evidence)) { return true }
            for matter in matters where !matter.isDisjoint(with: parts.object) { return true }
            return false
        }
        guard !parts.object.isEmpty else { return false }
        if parts.verb.isEmpty || outcomeVerbs.contains(parts.verb) {
            for matter in matters where parts.object.isSubset(of: matter) { return true }
            return false
        }
        // A concrete task about a matter the meeting left open ("send the design change proposal" when the
        // design change is undecided) needs someone to be asked or to promise it in the cited sentences.
        let touchesOpenMatter = matters.contains { !$0.isDisjoint(with: parts.object) }
        guard touchesOpenMatter else { return false }
        let cited = grounding.sentences(for: task.evidence)
        return !hasExplicitRequest(cited) && !hasHindiRequestOrPromise(cited)
    }

    private static let hindiRequestCues = ["\u{0938}\u{0915}\u{0924}\u{0947} \u{0939}\u{094B}", "\u{0938}\u{0915}\u{0924}\u{0940} \u{0939}\u{094B}",
        "\u{0926}\u{094B}\u{0917}\u{0947}", "\u{0926}\u{094B}\u{0917}\u{0940}",
        "\u{0926}\u{0942}\u{0902}\u{0917}\u{093E}", "\u{0926}\u{0942}\u{0902}\u{0917}\u{0940}",
        "\u{0926}\u{0942}\u{0901}\u{0917}\u{093E}", "\u{0926}\u{0942}\u{0901}\u{0917}\u{0940}",
        "\u{0915}\u{0930}\u{094B}\u{0917}\u{0947}", "\u{0915}\u{0930}\u{094B}\u{0917}\u{0940}",
        "\u{092D}\u{0947}\u{091C} \u{0926}\u{094B}",
        "sakte ho", "sakti ho", "doge", "dogi", "dunga", "dungi", "karoge", "karogi", "bhej do", "kar do"]

    /// Hindi and Hinglish requests and promises ("kya tum ... kar sakte ho", "main bhej dunga", "bhej do").
    static func hasHindiRequestOrPromise(_ sentences: [String]) -> Bool {
        for sentence in sentences {
            let lower = sentence.lowercased()
            if hindiRequestCues.contains(where: { lower.contains($0) }) { return true }
        }
        return false
    }

    static func stems(_ text: String) -> Set<String> {
        Set(meaningfulTokens(text).map(stem))
    }

    static func stem(_ word: String) -> String {
        for suffix in ["ing", "ed", "es", "s", "e"] where word.count - suffix.count >= 3 && word.hasSuffix(suffix) {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    static func category(for title: String) -> String {
        let lower = title.lowercased()
        if ["research", "investigate", "check"].contains(where: lower.contains) { return "Research" }
        if ["review", "approve"].contains(where: lower.contains) { return "Review/Approve" }
        if ["create", "update", "prepare", "draft"].contains(where: lower.contains) { return "Create/Update" }
        if ["schedule", "contact", "call", "email", "organize", "arrange"].contains(where: lower.contains) { return "Coordination" }
        return "Follow-up"
    }
}

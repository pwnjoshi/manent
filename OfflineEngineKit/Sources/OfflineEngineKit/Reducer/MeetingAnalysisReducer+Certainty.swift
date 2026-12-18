import Foundation

extension MeetingAnalysisReducer {
    // MARK: - Certainty of a sentence

    /// Lowercased, punctuation-free form padded with single spaces so a marker
    /// can be matched as whole words. Apostrophes are kept ("haven't").
    static func clauseKey(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        var result = " "
        var previousWasSpace = true
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "'" {
                result.unicodeScalars.append(scalar)
                previousWasSpace = false
            } else if !previousWasSpace {
                result.append(" ")
                previousWasSpace = true
            }
        }
        if !result.hasSuffix(" ") { result.append(" ") }
        return result
    }

    private static let undecidedMarkers: [String] = [
        "not decided", "not yet decided", "haven't decided", "have not decided", "havent decided",
        "hasn't decided", "has not decided", "hasn't been decided", "has not been decided",
        "not been decided", "didn't decide", "did not decide", "yet to decide", "yet to be decided",
        "to be decided", "still deciding", "undecided", "no decision", "tbd", "not finalized",
        "not finalised", "not agreed", "not yet agreed", "haven't agreed", "have not agreed",
        "not sure whether", "not sure if", "unsure", "open question", "remains open", "still open",
        "needs further discussion", "should we", "shall we", "could we", "would we", "what if", "if we",
        "whether", "maybe", "perhaps", "might",
        "decide nahi", "decide nahin", "tay nahi", "tay nahin", "fix nahi", "final nahi", "pata nahi",
        "shayad", "kya hum", "kya humein",
        "defer", "deferred", "deferring", "put off the decision", "decision is deferred", "decision deferred",
        "taken up at the next meeting", "taken up in the next meeting",
        "baad mein decide karenge", "agli meeting mein decide karenge",
        "\u{0924}\u{092F} \u{0928}\u{0939}\u{0940}\u{0902}", "\u{0924}\u{092F} \u{0928}\u{0939}\u{0940}",
        "\u{0936}\u{093E}\u{092F}\u{0926}"
    ]

    private static let commitmentBlockers: [String] = [
        "won't", "wont", "will not", "not going to", "don't", "do not", "doesn't", "does not", "didn't",
        "cannot", "can't", "never", "no need", "not needed", "not required", "cancelled", "canceled",
        "cancel ho", "cancel kar", "cancel hua", "postponed", "put on hold", "on hold", "dropped",
        "not this week", "not today", "not tomorrow", "not now", "already completed", "already done",
        "already sent", "nahi", "nahin", "mat", "if", "unless", "agar",
        "\u{0928}\u{0939}\u{0940}\u{0902}", "\u{0928}\u{0939}\u{0940}", "\u{0930}\u{0926}\u{094D}\u{0926}"
    ]

    /// Undecided, hypothetical or explicitly open ("not decided", "should we").
    static func isUndecidedSentence(_ sentence: String) -> Bool {
        let key = clauseKey(sentence)
        let markers = undecidedMarkers.filter { key.contains(" " + $0 + " ") }
        guard !markers.isEmpty else { return false }
        // "I want you to find a lighter model, if we have one" asks someone to do work. A hedge inside a request
        // ("if we", "maybe") doesn't leave a matter open; only an explicit phrase ("not decided") does.
        if isWorkRequest(sentence) { return markers.contains { !hedgeMarkers.contains($0) } }
        return true
    }

    /// Hedges that make a statement tentative without saying a decision is outstanding.
    private static let hedgeMarkers: Set<String> = [
        "should we", "shall we", "could we", "would we", "what if", "if we", "whether", "maybe", "perhaps", "might",
        "shayad", "kya hum", "kya humein", "\u{0936}\u{093E}\u{092F}\u{0926}"
    ]

    /// True when the sentence asks a listener to do something ("I want you to …", "if you can …", "… would be
    /// appreciated").
    static func isWorkRequest(_ sentence: String) -> Bool {
        MinutesRegex.firstMatch(
            #"(?i)\b(?:i\s+(?:want|need|would\s+like|'d\s+like)\s+you\s+to|(?:can|could|would|will)\s+you|if\s+you\s+(?:can|could)|please|would\s+be\s+(?:really\s+|much\s+)?appreciated|i\s+would\s+love\s+(?:it\s+)?if\s+you)\b"#,
            in: sentence.replacingOccurrences(of: "\u{2019}", with: "'")) != nil
    }

    /// True when a sentence cannot support a definite future commitment.
    static func isNonCommittalSentence(_ sentence: String) -> Bool {
        if isUndecidedSentence(sentence) { return true }
        let key = clauseKey(sentence)
        return commitmentBlockers.contains { key.contains(" " + $0 + " ") }
    }
}

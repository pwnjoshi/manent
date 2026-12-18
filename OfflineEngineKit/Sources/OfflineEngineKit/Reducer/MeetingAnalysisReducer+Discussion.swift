import Foundation
import NaturalLanguage

/// What may stand as a Discussion point. The minutes model sometimes returns a transcript line instead of a
/// rephrased point: a question, a line that opens by addressing someone, a "Name: ..." quote, or the time of the next
/// meeting (which has its own section). Such lines are speech, not minutes.
extension MeetingAnalysisReducer {
    /// "Lena: the budget is final." -> "The budget is final." A one-word label before a colon is a speaker, not part of
    /// the point.
    static func strippedSpeakerPrefix(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = MinutesRegex.firstMatch(#"^\p{Lu}[\p{L}'\-]{1,20}:\s+"#, in: trimmed) else { return trimmed }
        let rest = String(trimmed.dropFirst(match.count))
        guard rest.split(separator: " ").count >= 3 else { return trimmed }
        return HindiText.capitalizeFirst(rest)
    }

    /// True for a point that is speech rather than minutes.
    static func isDiscussionNoise(_ text: String, turns: [AnalysisTurn]) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.hasSuffix("?") { return true }
        // "Iris, where are you with it?" or "Omar, you continue with the compost survey." An opener such as "Basically," is not a name.
        if let lead = MinutesRegex.firstMatch(#"^\p{Lu}[\p{L}'\-]{1,20}(?=,\s)"#, in: trimmed) {
            let word = lead.lowercased()
            if !word.hasSuffix("ly"), !sentenceOpeners.contains(word) { return true }
        }
        if MinutesRegex.matches(#"(?i)\bnext meeting\b"#, in: trimmed) { return true }
        if MinutesRegex.matches(#"(?i)^the (?:main |next )?action items? (?:is|are|was|were)\b"#, in: trimmed) {
            return true
        }
        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        return wordCount >= 4 && MinutesBuilder.isSpokenFragment(trimmed, turns: turns)
    }

    /// Capitalized words that open a sentence with a comma without addressing anyone.
    private static let sentenceOpeners: Set<String> = [
        "okay", "ok", "yes", "yeah", "no", "so", "well", "also", "now", "then", "first", "second", "next", "finally",
        "however", "sure", "right", "great", "thanks", "sorry", "hi", "hello", "alright", "again", "today", "meanwhile",
        "overall", "still", "anyway", "besides", "otherwise", "instead", "here", "there", "therefore", "thus", "hence",
        "currently", "initially", "later", "earlier", "tomorrow", "yesterday", "unfortunately", "fortunately"
    ]

    /// An open issue as a subject rather than half a question: "Should we hold the medal ceremony now or should we do," ->
    /// "Whether to hold the medal ceremony now." Text that is neither a "Should we ..." question nor cut off is returned
    /// unchanged; nil when nothing meaningful is left.
    static func openQuestionText(_ text: String) -> String? {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var value = original
        let tail = #"(?i)[,\s]+(?:or|and)\s+(?:should|shall|can|could|will|would|do|does|did|is|are)\s+(?:we|i|you|they)(?:\s+(?:do|go|have|be))?\s*[,.?!]*$"#
        let cutOff = MinutesRegex.matches(tail, in: value)
        if cutOff { value = MinutesRegex.replace(tail, in: value) }
        let lead = MinutesRegex.firstMatch(#"(?i)^(?:should|shall|can|could|do|will)\s+we\s+"#, in: value)
        guard cutOff || lead != nil else { return original }
        if let lead { value = "Whether to " + String(value.dropFirst(lead.count)) }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-.?!"))
        guard value.split(separator: " ").count >= 3 else { return nil }
        return value + "."
    }

    /// "We should sort out the referee rota." -> "The team should sort out the referee rota." Minutes are written in the
    /// third person; other text is returned unchanged.
    static func teamVoice(_ text: String) -> String {
        let forms: [(String, String)] = [
            (#"^[Ww]e should\b"#, "The team should"), (#"^[Ww]e need to\b"#, "The team needs to"),
            (#"^[Ww]e must\b"#, "The team must"), (#"^[Ww]e have to\b"#, "The team has to"),
            (#"^[Ww]e can\b"#, "The team can"), (#"^[Ww]e will\b"#, "The team will")
        ]
        for (pattern, replacement) in forms where MinutesRegex.matches(pattern, in: text) {
            return MinutesRegex.replace(pattern, in: text, with: replacement)
        }
        return text
    }

    /// True for a line that tells someone what to do ("Carry on with the raffle.") or has no main verb ("Older
    /// players such as captains coaching juniors."). Neither reads as a discussion point; work belongs in Actions.
    /// Words are tagged with the system's NaturalLanguage tagger; a verb after "to" or ending in "-ing" is not a main
    /// verb. Hindi or very short text is left to the other checks.
    static func isInstructionOrFragment(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !HindiText.looksHindi(trimmed), trimmed.split(separator: " ").count >= 2 else { return false }
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = trimmed
        var words: [(word: String, tag: NLTag?)] = []
        tagger.enumerateTags(in: trimmed.startIndex..<trimmed.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            words.append((String(trimmed[range]), tag))
            return true
        }
        guard let first = words.first else { return false }
        // "Carry on with the raffle." starts with a verb and has no subject.
        if first.tag == .verb, !first.word.lowercased().hasSuffix("ing"), first.word.first?.isUppercase == true {
            return true
        }
        let hasMainVerb = words.indices.contains { index in
            guard words[index].tag == .verb else { return false }
            let word = words[index].word.lowercased()
            let afterTo = index > 0 && words[index - 1].word.lowercased() == "to"
            return !word.hasSuffix("ing") && !afterTo
        }
        return !hasMainVerb
    }

    /// A Latin-script task title of one word ("Recommend") is a clipped request with no object.
    static func isClippedTaskTitle(_ title: String) -> Bool {
        guard !HindiText.looksHindi(title) else { return false }
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.count < 2
    }
}

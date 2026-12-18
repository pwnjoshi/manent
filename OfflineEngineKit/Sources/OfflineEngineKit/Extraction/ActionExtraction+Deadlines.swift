import Foundation

extension ActionExtractor {
    // MARK: - Deadlines

    static let deadlinePattern: String = {
        let days = "monday|tuesday|wednesday|thursday|friday|saturday|sunday"
        let hdays = "somwar|somvar|mangalwar|mangalvar|budhwar|budhvar|guruwar|guruvar|shukrawar|shukravar|shanivar|shaniwar|ravivar|raviwar"
        let months = "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"
        let alternatives: [String] = [
            #"by\s+(?:the\s+)?end\s+of\s+(?:the\s+)?(?:day|week|month|today)"#,
            #"by\s+\d{1,2}(?::\d{2})?\s*(?:am|pm)"#,
            #"by\s+(?:the\s+)?\d{1,2}(?:st|nd|rd|th)(?:\s+(?:of\s+)?(?:\#(months)))?"#,
            #"by\s+(?:the\s+)?\d{1,2}\s+(?:of\s+)?(?:\#(months))"#,
            #"by\s+(?:eod|eow|cob|noon|tomorrow|tonight|today|next\s+(?:week|month)|(?:next\s+)?(?:\#(days)))"#,
            #"(?:on|for)\s+(?:\#(days))"#,
            #"(?:next|this|coming)\s+(?:week|month|weekend|\#(days))"#,
            #"this\s+(?:afternoon|evening|morning)"#,
            #"tomorrow(?:\s+(?:morning|afternoon|evening|night))?"#,
            #"tonight|today|eod|eow|cob"#,
            #"end\s+of\s+(?:the\s+)?(?:day|week|month)"#,
            #"(?:in|within)\s+(?:a|an|\d+|one|two|three|four|five|a\s+couple\s+of|a\s+few)\s+(?:minutes?|hours?|days?|weeks?|months?)"#,
            #"before\s+(?:the\s+)?(?:meeting|weekend|\#(days))"#,
            #"(?:kal|aaj|parso|shaam|subah|raat)\s+tak"#,
            #"(?:agle|agli|is|iss)\s+(?:hafte|haftay|mahine|saal)(?:\s+tak)?"#,
            #"agle\s+(?:\#(hdays)|\#(days))(?:\s+tak)?"#,
            #"(?:\#(hdays)|\#(days))\s+tak"#,
            #"kal|aaj|parso"#,
            "\u{0915}\u{0932}\\s+\u{0924}\u{0915}|\u{0906}\u{091C}\\s+\u{0924}\u{0915}|\u{092A}\u{0930}\u{0938}\u{094B}\u{0902}\\s+\u{0924}\u{0915}|\u{0936}\u{093E}\u{092E}\\s+\u{0924}\u{0915}|\u{0938}\u{0941}\u{092C}\u{0939}\\s+\u{0924}\u{0915}",
            "\u{0905}\u{0917}\u{0932}\u{0947}\\s+\u{0939}\u{092B}\\u093C?\\u094D\u{0924}\u{0947}(?:\\s+\u{0924}\u{0915})?",
            "\u{0915}\u{0932}|\u{0906}\u{091C}|\u{092A}\u{0930}\u{0938}\u{094B}\u{0902}"
        ]
        return #"(?i)(?<![\p{L}\p{M}])(?:"# + alternatives.joined(separator: "|") + #")(?![\p{L}\p{M}'])"#
    }()

    /// Separates the first deadline phrase (verbatim) from the rest of a text.
    static func splitDeadline(_ text: String) -> (text: String, deadline: String?) {
        guard let regex = RegexCache.regex(deadlinePattern) else { return (text, nil) }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let found = Range(match.range, in: text) else { return (text, nil) }
        var rest = text
        rest.removeSubrange(found)
        return (rest, String(text[found]))
    }
}

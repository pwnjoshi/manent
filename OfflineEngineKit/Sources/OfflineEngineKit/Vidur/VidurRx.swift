import Foundation

enum VidurRx {
    static func regex(_ pattern: String) -> NSRegularExpression? {
        RegexCache.regex(pattern, options: [.caseInsensitive])
    }

    /// Captures of the first match. Index 0 is the whole match. Unmatched groups are empty strings.
    static func captures(_ pattern: String, in text: String) -> [String]? {
        guard let expression = regex(pattern) else { return nil }
        let ns = text as NSString
        guard let match = expression.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        var result: [String] = []
        for index in 0..<match.numberOfRanges {
            let range = match.range(at: index)
            result.append(range.location == NSNotFound ? "" : ns.substring(with: range))
        }
        return result
    }

    static func matches(_ pattern: String, _ text: String) -> Bool { captures(pattern, in: text) != nil }

    /// Removes the first match from `text` and returns its captures.
    static func take(_ pattern: String, from text: inout String) -> [String]? {
        guard let expression = regex(pattern) else { return nil }
        let ns = text as NSString
        guard let match = expression.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        var result: [String] = []
        for index in 0..<match.numberOfRanges {
            let range = match.range(at: index)
            result.append(range.location == NSNotFound ? "" : ns.substring(with: range))
        }
        text = ns.replacingCharacters(in: match.range, with: " ")
        return result
    }

    /// Replaces every match.
    static func replacing(_ pattern: String, in text: String, with template: String = " ") -> String {
        guard let expression = regex(pattern) else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return expression.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    /// Collapses spaces and trims spaces and punctuation from both ends.
    static func tidy(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?-\u{2013}\u{2014}"))
    }
}

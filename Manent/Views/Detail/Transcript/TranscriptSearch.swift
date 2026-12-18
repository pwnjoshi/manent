import SwiftUI

/// Case-insensitive transcript search with match highlighting.
enum TranscriptSearch {
    static func isActive(_ query: String) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func matches(_ text: String, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Number of lines that contain the query.
    static func matchingLineCount(in segments: [TranscriptSegment], query: String) -> Int {
        guard isActive(query) else { return segments.count }
        return segments.filter { matches($0.text, query: query) }.count
    }

    /// The text with every occurrence of the query marked with a purple background.
    static func highlighted(_ text: String, query: String) -> AttributedString {
        var result = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return result }
        var ranges: [Range<AttributedString.Index>] = []
        var cursor = result.startIndex
        while cursor < result.endIndex,
              let found = result[cursor...].range(of: needle, options: .caseInsensitive) {
            ranges.append(found)
            cursor = found.upperBound
        }
        for range in ranges {
            result[range].backgroundColor = Theme.Colors.manentAccent.opacity(0.28)
        }
        return result
    }
}

import Foundation

public struct VidurNamedItem: Sendable, Equatable {
    public let id: UUID
    public let title: String
    public let date: Date

    public init(id: UUID, title: String, date: Date) {
        self.id = id
        self.title = title
        self.date = date
    }
}

public enum VidurTitleMatcher {
    private static let stopWords: Set<String> = ["the", "a", "an", "of", "for", "to", "and", "my", "our", "on", "in", "with"]

    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !stopWords.contains($0) }
    }

    private static func wordsMatch(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        guard min(lhs.count, rhs.count) >= 3 else { return false }
        return lhs.hasPrefix(rhs) || rhs.hasPrefix(lhs)
    }

    /// The item whose title best fits `query`. Ties go to the most recent item that is not in the future
    /// when `preferLast` is set, otherwise to the item closest to `now`. Nil when nothing fits well enough.
    public static func best(query: String, in items: [VidurNamedItem], preferLast: Bool = false,
                            now: Date = Date()) -> VidurNamedItem? {
        guard !items.isEmpty else { return nil }
        let queryWords = words(query)
        var candidates = items
        if !queryWords.isEmpty {
            var scored: [(item: VidurNamedItem, score: Double)] = []
            for item in items {
                let titleWords = words(item.title)
                let hits = queryWords.filter { word in titleWords.contains { wordsMatch($0, word) } }.count
                let score = Double(hits) / Double(queryWords.count)
                if score >= 0.5 { scored.append((item, score)) }
            }
            guard let top = scored.map({ $0.score }).max() else { return nil }
            candidates = scored.filter { $0.score == top }.map { $0.item }
        }
        if preferLast {
            let past = candidates.filter { $0.date <= now }
            let pool = past.isEmpty ? candidates : past
            return pool.max { $0.date < $1.date }
        }
        return candidates.min { abs($0.date.timeIntervalSince(now)) < abs($1.date.timeIntervalSince(now)) }
    }
}

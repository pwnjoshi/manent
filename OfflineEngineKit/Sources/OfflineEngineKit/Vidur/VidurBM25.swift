import Foundation

public struct VidurRankedHit: Sendable, Equatable {
    public let index: Int
    public let score: Double
    public init(index: Int, score: Double) { self.index = index; self.score = score }
}

public enum VidurBM25 {
    /// Okapi BM25 over pre-tokenized documents. Returns only documents that match at least one
    /// query token, best first; ties keep document order.
    public static func rank(queryTokens: [String], documents: [[String]], limit: Int,
                            k1: Double = 1.2, b: Double = 0.75) -> [VidurRankedHit] {
        let query = Array(Set(queryTokens))
        guard !query.isEmpty, !documents.isEmpty, limit > 0 else { return [] }
        let count = Double(documents.count)
        let averageLength = max(1.0, Double(documents.reduce(0) { $0 + $1.count }) / count)
        var documentFrequency: [String: Int] = [:]
        var frequencies: [[String: Int]] = []
        frequencies.reserveCapacity(documents.count)
        let wanted = Set(query)
        for document in documents {
            var local: [String: Int] = [:]
            for token in document where wanted.contains(token) { local[token, default: 0] += 1 }
            for token in local.keys { documentFrequency[token, default: 0] += 1 }
            frequencies.append(local)
        }
        var hits: [VidurRankedHit] = []
        for (index, local) in frequencies.enumerated() where !local.isEmpty {
            let length = Double(documents[index].count)
            var score = 0.0
            for token in query {
                guard let tf = local[token].map(Double.init), let df = documentFrequency[token].map(Double.init) else { continue }
                let idf = log(1.0 + (count - df + 0.5) / (df + 0.5))
                score += idf * (tf * (k1 + 1)) / (tf + k1 * (1 - b + b * length / averageLength))
            }
            if score > 0 { hits.append(VidurRankedHit(index: index, score: score)) }
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        return Array(hits.prefix(limit))
    }
}

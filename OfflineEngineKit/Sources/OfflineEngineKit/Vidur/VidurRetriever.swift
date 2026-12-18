import Foundation

enum VidurRetriever {
    static func rankTurns(question: String, turns: [AnalysisTurn], limit: Int) -> [VidurRankedHit] {
        VidurBM25.rank(queryTokens: VidurTokenizer.tokens(question),
                       documents: turns.map { VidurTokenizer.tokens($0.text) }, limit: limit)
    }

    /// Meeting prefix of ids shaped like "m3t14" so a window never straddles two meetings.
    static func meetingKey(_ id: String) -> String {
        guard id.hasPrefix("m"), let separator = id.firstIndex(of: "t") else { return "" }
        return String(id[id.startIndex..<separator])
    }

    /// The best-matching turn plus neighbours from the same meeting, at most `maxBytes` of text.
    /// A single oversized turn is cut at a word boundary; the cut text is still a substring of
    /// the original, so evidence quotes remain valid against the full turn.
    static func window(question: String, turns: [AnalysisTurn], maxBytes: Int = 900) -> [AnalysisTurn] {
        guard let top = rankTurns(question: question, turns: turns, limit: 1).first else { return [] }
        return window(around: top.index, turns: turns, maxBytes: maxBytes)
    }

    static func window(around index: Int, turns: [AnalysisTurn], maxBytes: Int) -> [AnalysisTurn] {
        guard turns.indices.contains(index), maxBytes > 0 else { return [] }
        let key = meetingKey(turns[index].id)
        var chosen = [clipped(turns[index], maxBytes: maxBytes)]
        var used = chosen[0].text.utf8.count
        var low = index - 1, high = index + 1
        var preferPrevious = true
        while low >= 0 || high < turns.count {
            let candidateIndex: Int
            if preferPrevious, low >= 0 { candidateIndex = low; low -= 1 }
            else if high < turns.count { candidateIndex = high; high += 1 }
            else { candidateIndex = low; low -= 1 }
            preferPrevious.toggle()
            guard candidateIndex >= 0, candidateIndex < turns.count else { continue }
            let candidate = turns[candidateIndex]
            guard meetingKey(candidate.id) == key else { continue }
            let size = candidate.text.utf8.count
            guard used + size <= maxBytes else { break }
            if candidateIndex < index { chosen.insert(candidate, at: 0) } else { chosen.append(candidate) }
            used += size
        }
        return chosen
    }

    static func clipped(_ turn: AnalysisTurn, maxBytes: Int) -> AnalysisTurn {
        guard turn.text.utf8.count > maxBytes else { return turn }
        var text = ""
        var bytes = 0
        for character in turn.text {
            let size = String(character).utf8.count
            if bytes + size > maxBytes { break }
            text.append(character)
            bytes += size
        }
        if let space = text.lastIndex(of: " "), text.distance(from: text.startIndex, to: space) > text.count / 2 {
            text = String(text[text.startIndex..<space])
        }
        return AnalysisTurn(id: turn.id, text: text, start: turn.start, end: turn.end, speaker: turn.speaker)
    }
}

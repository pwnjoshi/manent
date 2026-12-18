import Foundation

/// The discussion pass: the language model rewrites what the meeting talked about as minutes-style points, each citing
/// the transcript lines it came from, and every point is then checked against those lines.
///
/// The per-chunk minutes model often returns a spoken line instead of a point ("And Omar, you carry on with the raffle,
/// right?"), and the reducer rightly drops those, which can leave Discussion nearly empty. This pass reads the
/// transcript (English, or the checked English of Hindi turns) a window at a time and writes up to five points per
/// window. `isSupported` keeps a point only when its words come from the lines it cites, it adds no name, number or
/// date, it names a person only if that person spoke or was named in those lines, and it is not a decision, a task, a
/// question, first-person speech or a guessed pronoun. Points are stored unchecked in the checkpoint and checked on
/// every reduce, so a rule change applies to saved meetings too.
enum MinutesDiscussionWriter {
    /// One transcript line as the model reads it.
    struct Line: Equatable, Sendable {
        let turnID: String
        let speaker: String?
        let text: String
    }

    /// The minutes model runs with 1,280 input tokens; the instructions take about 230, so a window holds about
    /// 3,000 characters of English. A window that still does not fit is split in half by the pipeline.
    static let maxLinesPerWindow = 30
    static let maxCharactersPerWindow = 2_800
    static let maxWindows = 6
    static let maxPoints = 8

    /// The meeting split into windows the model can read in one call, in order. Empty lines are skipped. A meeting
    /// longer than `maxWindows` windows is covered by its first windows only; the rest keeps the per-chunk points.
    static func windows(_ lines: [Line]) -> [[Line]] {
        var result: [[Line]] = []
        var current: [Line] = []
        var characters = 0
        var previousCharacters = 0
        for line in lines where !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let size = size(of: line)
            if !current.isEmpty && (current.count >= maxLinesPerWindow || characters + size > maxCharactersPerWindow) {
                result.append(current)
                previousCharacters = characters
                current = []
                characters = 0
            }
            current.append(line)
            characters += size
        }
        // A few closing lines ("Alright, perfect." "9pm works.") give the model nothing to write about, and it then
        // copies the example from its instructions. They join the window before when that still fits.
        if !current.isEmpty, !result.isEmpty, current.count < minTailLines,
           previousCharacters + characters <= maxCharactersPerWindow {
            result[result.count - 1] += current
        } else if !current.isEmpty {
            result.append(current)
        }
        return Array(result.prefix(maxWindows))
    }

    /// Fewer closing lines than this are folded into the window before.
    static let minTailLines = 8

    private static func size(of line: Line) -> Int { line.text.count + (line.speaker?.count ?? 7) + 8 }

    /// "L3 [Lena] The pilot moved to two schools." Unknown speakers read "[Speaker]".
    static func promptLines(_ window: [Line]) -> [String] {
        window.enumerated().map { index, line in
            let speaker = line.speaker.map { $0.replacingOccurrences(of: "]", with: "") } ?? "Speaker"
            return "L\(index + 1) [\(speaker)] " + line.text.replacingOccurrences(of: "\n", with: " ")
        }
    }

    /// The model's answer as stored points. `lines` are 1-based line numbers of `window`; evidence quotes the whole
    /// original turn, so it is always present in the turn it cites.
    static func points(from answer: [(text: String, lines: [Int])], window: [Line],
                       originals: [String: AnalysisTurn]) -> [SupportedPoint] {
        answer.compactMap { item in
            var seen = Set<String>()
            let evidence = item.lines.compactMap { number -> SourceEvidence? in
                guard window.indices.contains(number - 1) else { return nil }
                let id = window[number - 1].turnID
                guard let turn = originals[id], seen.insert(id).inserted else { return nil }
                return SourceEvidence(turnID: id, quote: turn.text)
            }
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return evidence.isEmpty || text.isEmpty ? nil : SupportedPoint(text: text, evidence: evidence)
        }
    }

    // MARK: - Checking a written point

    private static let gendered = #"(?i)\b(?:he|she|him|his|her|hers|himself|herself)\b"#
    private static let firstOrSecondPerson = #"(?i)\b(?:we|we're|we'll|our|us|you|your|i|i'm|i'll|me|my)\b"#
    /// Decisions, tasks (including advice and instructions such as "was advised to" or "should") and the next meeting
    /// have their own sections.
    private static let ownSection =
        #"(?i)\b(?:decid\w*|decision\w*|agree\w*|resolv\w*|approv\w*|finali[sz]\w*|chose|chosen|select\w*|instruct\w*|assign\w*|tasked|task|responsib\w*|request\w*|asked \p{L}+ to|advis\w*|should|must|needs? to|needed to|told|urg\w*|next meeting)\b"#
    /// Reporting verbs and other words a rewrite adds around the content; they are not checked against the lines.
    private static let framingWords: Set<String> = [
        "reported", "report", "reports", "mentioned", "mention", "noted", "note", "discussed", "discuss", "suggested",
        "suggest", "said", "talked", "raised", "explained", "described", "considered", "consider", "provided", "details",
        "detail", "shared", "stated", "outlined", "highlighted", "pointed", "observed", "added", "asked", "about",
        "that", "this", "these", "those", "there", "their", "with", "from", "into", "which", "were", "was", "been",
        "being", "have", "has", "had", "also", "meeting", "team", "option", "options", "possible", "possibility",
        "potential", "current", "currently", "regarding", "concerning", "approach", "including", "such", "more",
        "most", "less", "than", "between", "whether", "other", "another", "using", "used"
    ]
    private static let commonCapitalized: Set<String> = ["the", "a", "an", "it", "they", "this", "there", "both", "all"]

    private static func stem(_ word: String) -> String {
        for suffix in ["ing", "ed", "es", "s", "ly"] where word.count > suffix.count + 3 && word.hasSuffix(suffix) {
            return String(word.dropLast(suffix.count))
        }
        return word
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "." })
            .map { piece -> String in
                var word = String(piece).trimmingCharacters(in: CharacterSet(charactersIn: "'."))
                if word.lowercased().hasSuffix("'s") { word = String(word.dropLast(2)) }
                return word
            }
            .filter { !$0.isEmpty }
    }

    /// True when the point may stand in Discussion. `sources` are the texts of the cited lines (spoken and, for Hindi
    /// turns, their checked English); `speakers` are the names of the people who spoke those lines; `people` are every
    /// known name in the meeting.
    static func isSupported(_ text: String, sources: [String], speakers: [String], people: [String]) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 15, trimmed.count <= 260, trimmed.hasSuffix("."), !trimmed.contains("?"),
              !trimmed.contains("\""), !trimmed.contains("\u{201C}"), !trimmed.contains("["),
              MinutesRegex.firstMatch(#"\bL\d+\b"#, in: trimmed) == nil,
              MinutesSummaryWriter.split(trimmed).count == 1, !HindiText.looksHindi(trimmed) else { return false }
        guard !MinutesRegex.matches(gendered, in: trimmed), !MinutesRegex.matches(firstOrSecondPerson, in: trimmed),
              !MinutesRegex.matches(ownSection, in: trimmed) else { return false }
        let source = sources.joined(separator: "\n").lowercased()
        // A point that is one of its lines, apart from case and punctuation, is speech, not a rewrite.
        let normalizedPoint = words(trimmed.lowercased()).joined(separator: " ")
        if sources.contains(where: { words($0.lowercased()).joined(separator: " ") == normalizedPoint }) { return false }

        let speakerWords = Set(speakers.flatMap { words($0.lowercased()) })
        let personWords = Set(people.flatMap { words($0.lowercased()) })
        let sourceStems = Set(words(source).map(stem))
        var content = 0
        var grounded = 0
        for (index, word) in words(trimmed).enumerated() {
            let lower = word.lowercased()
            if word.contains(where: \.isNumber) {
                guard source.contains(lower) else { return false }
                continue
            }
            if WordLists.calendarWords.contains(lower), !source.contains(lower) { return false }
            if personWords.contains(lower) {
                // A person named in the point spoke a cited line or is named in one.
                guard speakerWords.contains(lower) || source.contains(lower) else { return false }
                continue
            }
            if word.first?.isUppercase == true, index > 0, !commonCapitalized.contains(lower), !source.contains(lower) {
                return false
            }
            guard lower.count > 3, !framingWords.contains(lower) else { continue }
            content += 1
            if sourceStems.contains(stem(lower)) { grounded += 1 }
        }
        // At least half of the point's own words come from the lines it cites.
        return content >= 2 && Double(grounded) / Double(content) >= 0.5
    }

    /// The written points that pass `isSupported`, without near repeats, at most `maxPoints`.
    static func verified(_ points: [SupportedPoint], turns: [AnalysisTurn], translations: [TurnTranslation]?,
                         speakerNames: [String: String], people: [String]) -> [SupportedPoint] {
        var turnByID: [String: AnalysisTurn] = [:]
        for turn in turns where turnByID[turn.id] == nil { turnByID[turn.id] = turn }
        var english: [String: String] = [:]
        for item in translations ?? [] where english[item.turnID] == nil { english[item.turnID] = item.english }
        var kept: [SupportedPoint] = []
        for point in points {
            let cited = point.evidence.compactMap { turnByID[$0.turnID] }
            guard !cited.isEmpty, cited.count == point.evidence.count,
                  point.evidence.allSatisfy({ item in turnByID[item.turnID]?.text.contains(item.quote) == true })
            else { continue }
            let sources = cited.map(\.text) + cited.compactMap { english[$0.id] }
            let speakers = cited.compactMap { turn in turn.speaker.map { speakerNames[$0] ?? $0 } }
            guard isSupported(point.text, sources: sources, speakers: speakers, people: people),
                  !kept.contains(where: { MinutesSummaryWriter.repeats(point.text, $0.text, names: people) })
            else { continue }
            kept.append(point)
            if kept.count == maxPoints { break }
        }
        return kept
    }
}

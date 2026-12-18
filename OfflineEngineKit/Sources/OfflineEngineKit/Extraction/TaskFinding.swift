import Foundation

/// A task the language model found in two narrow steps:
/// 1. it picks the transcript lines that ask, assign or promise future work and writes a short title;
/// 2. for each line it chooses the responsible person from a fixed list of names (or nobody).
/// Code checks both answers: the line is an exact transcript substring and the owner is on the list.
struct TaskFinding: Codable, Sendable, Equatable {
    let turnID: String
    /// Exact substring of the cited turn's text.
    let sentence: String
    let title: String
    /// One of the meeting's candidate names, or nil when nobody specific is responsible.
    let owner: String?

    init(turnID: String, sentence: String, title: String, owner: String?) {
        self.turnID = turnID; self.sentence = sentence; self.title = title; self.owner = owner
    }
}

/// What a line does, as the model classifies it in step 2. Only assignments and promises become tasks.
/// A small model is more reliable choosing a category than answering a bare yes/no.
enum TaskLineKind: String, CaseIterable, Sendable {
    case assignment, promise, report, question, summary, scheduling, other
    var isTask: Bool { self == .assignment || self == .promise }
}

/// Step 2 answer for one marked line.
struct TaskLineReview: Equatable, Sendable {
    let kind: TaskLineKind
    let title: String
    /// One of the names the session was given, or nil.
    let owner: String?
}

/// Counters for one run of the task steps. Numbers only, never text, so they are safe to log and report.
struct TaskStepCounts: Codable, Equatable, Sendable {
    /// Step-1 calls, including the halves of a window that failed whole.
    var windows = 0
    /// Step-1 calls that answered every line.
    var windowsAnswered = 0
    /// Lines that no step-1 call answered, so step 2 never saw them.
    var linesUnanswered = 0
    var lines = 0
    var marked = 0
    /// Step-2 calls made, and those that threw or returned no usable answer.
    var reviews = 0
    var reviewFailures = 0
    /// Step-2 answers by kind (`TaskLineKind` raw values).
    var kinds: [String: Int] = [:]
    var findings = 0
    /// Time the steps spent waiting for the phone to cool, in milliseconds. Nil when they never waited.
    var coolingWaitMs: Int? = nil

    init() {}
}

/// How the task steps wait out heat. At iOS thermal state "serious" the model refuses work. Skipping the steps then
/// leaves only the transcript rules, which miss assignments that name nobody ("you can take the seed order"), so the
/// steps wait for the phone to cool instead. After `limit` they stop waiting and the call is allowed to fail.
struct TaskStepCooling: Sendable {
    var isTooWarm: @Sendable () -> Bool = { DeviceConditions.isTooWarm }
    var pollInterval: Duration = .seconds(15)
    var limit: Duration = .seconds(600)

    /// Waits until the phone is cool or `limit` has passed. Returns the time waited in milliseconds.
    func waitUntilCool() async throws -> Int {
        guard isTooWarm() else { return 0 }
        let clock = ContinuousClock()
        let start = clock.now
        while isTooWarm(), clock.now - start < limit {
            try await Task.sleep(for: pollInterval)
        }
        let waited = clock.now - start
        return Int(waited.components.seconds) * 1_000 + Int(waited.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// The counts of the most recent task-step run in this process.
enum TaskStepDiagnostics {
    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var latest: TaskStepCounts?
    }
    private static let store = Store()

    static func lastRun() -> TaskStepCounts? {
        store.lock.lock()
        defer { store.lock.unlock() }
        return store.latest
    }

    static func reset() {
        store.lock.lock()
        store.latest = nil
        store.lock.unlock()
    }

    static func record(_ counts: TaskStepCounts) {
        store.lock.lock()
        store.latest = counts
        store.lock.unlock()
    }
}

/// Pure helpers for the two task steps. No model calls here, so every rule is unit tested.
enum TaskFindingPlanner {
    struct Line: Equatable {
        let turnID: String
        let sentence: String
        let speaker: String?
    }

    /// Lines longer than this are cut in the prompt only; the stored sentence stays whole.
    static let promptLineCharacters = 280
    /// Prompt bytes of lines per step-1 call. The compact model reads 1,280 input tokens including instructions.
    static let windowBytes = 1_700
    /// Step 1 answers every line of a window. In windows of 20 or more lines the 1.7B model's verdicts were close
    /// calls that flipped between runtimes (CPU, GPU, batch size); eight lines keep each verdict local and stable.
    static let maxLinesPerWindow = 8
    /// Step-2 calls per meeting are bounded so a long meeting cannot add minutes of model time.
    static let maxFindings = 16
    static let maxNames = 12
    static let contextBefore = 6
    static let contextAfter = 3

    /// Every sentence of every non-empty turn, in order, each an exact substring of its turn.
    static func lines(_ turns: [AnalysisTurn]) -> [Line] {
        var result: [Line] = []
        for (turn, pieces) in zip(turns, ActionExtractor.sentencePieces(turns)) {
            for piece in pieces where piece.split(whereSeparator: { $0.isWhitespace }).count >= 2 {
                guard turn.text.contains(piece) else { continue }
                result.append(Line(turnID: turn.id, sentence: piece, speaker: turn.speaker))
            }
        }
        return result
    }

    /// Consecutive index ranges whose prompt text fits one step-1 call.
    static func windows(_ lines: [Line], speakerNames: [String: String],
                        maxBytes: Int = windowBytes, maxLines: Int = maxLinesPerWindow) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        var bytes = 0
        for index in lines.indices {
            let size = promptText(lines[index], speakerNames: speakerNames).utf8.count + 6
            if index > start, bytes + size > maxBytes || index - start >= maxLines {
                ranges.append(start..<index)
                start = index
                bytes = 0
            }
            bytes += size
        }
        if start < lines.count { ranges.append(start..<lines.count) }
        return ranges
    }

    /// "[Neha] text" or "[Speaker 2] text", romanized and bounded for the prompt.
    static func promptText(_ line: Line, speakerNames: [String: String]) -> String {
        let text = HindiRomanizer.romanize(line.sentence)
        let bounded = text.count > promptLineCharacters ? String(text.prefix(promptLineCharacters)) + "…" : text
        return "[\(speakerTag(line.speaker, speakerNames: speakerNames))] \(bounded)"
    }

    static func speakerTag(_ label: String?, speakerNames: [String: String]) -> String {
        guard let label, !label.isEmpty else { return "Unknown" }
        if let name = speakerNames[label], !name.isEmpty { return HindiRomanizer.romanize(name) }
        let digits = label.filter(\.isNumber)
        if SpeakerNameInference.isGenericLabel(label), !digits.isEmpty { return "Speaker \(digits)" }
        return label
    }

    /// People who can own a task: named attendees, names the user gave to voices, and names spoken in the
    /// meeting. Generic voice labels never qualify. Order is stable; duplicates differ only in case.
    static func candidateNames(turns: [AnalysisTurn], participants: [String], speakerNames: [String: String]) -> [String] {
        var names: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isGrammarSafe(name), !SpeakerNameInference.isGenericLabel(name) else { return }
            // A spoken mention that only differs in case or is the first name of an attendee adds nothing.
            let key = name.lowercased()
            if seen.contains(key) { return }
            if names.contains(where: { $0.lowercased().split(separator: " ").first.map(String.init) == key }) { return }
            seen.insert(key)
            names.append(name)
        }
        participants.forEach(add)
        speakerNames.values.sorted().forEach(add)
        for mention in NameMentions.scan(turns) {
            let latin = HindiText.containsDevanagari(mention.name) ? HindiRomanizer.romanize(mention.name) : mention.name
            add(latin.prefix(1).uppercased() + String(latin.dropFirst()))
        }
        spokenPeople(turns).forEach(add)
        return Array(names.prefix(maxNames))
    }

    /// Words before or after a name that show it refers to a person: "for Neha", "Neha will", "Rahul is".
    private static let personBefore: Set<String> = ["for", "with", "to", "and", "ask", "tell", "tells", "asked", "told", "thanks", "thank"]
    private static let personAfter: Set<String> = ["will", "is", "was", "should", "can", "could", "would", "has", "you", "and", "ko", "ne"]
    /// Everyday words that are capitalised at the start of a sentence and are never a person ("Our use case ...").
    private static let commonCapitalised: Set<String> = [
        "our", "your", "their", "his", "her", "its", "my", "mine", "yours", "ours", "theirs", "him", "them", "us",
        "this", "these", "those", "what", "where", "when", "how", "why", "who", "whom", "whose", "which", "whatever",
        "some", "any", "every", "each", "many", "most", "more", "much", "such", "other", "another", "same", "own",
        "currently", "recently", "today", "tomorrow", "yesterday", "maybe", "please", "also", "even", "just", "only",
        "really", "very", "still", "already", "again", "never", "always", "sometimes", "usually", "probably",
        "everyone", "someone", "anyone", "nobody", "everything", "something", "anything", "nothing", "since", "until",
        "though", "although", "unless", "whether", "either", "neither", "both", "few", "several", "here", "there",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "first", "second", "third",
        "fourth", "fifth", "last", "next", "previous", "former", "latter", "half", "whole", "none", "lot", "lots"
    ]

    /// Names spoken without a direct address. Speech recognition often writes "for Neha" or "neha will", which
    /// the vocative scan does not see. A capitalised word counts when it is a plausible name, occurs at least twice
    /// (in any case), and stands at least once in a person position; "the Figma site" never does.
    static func spokenPeople(_ turns: [AnalysisTurn]) -> [String] {
        var display: [String: String] = [:]
        var order: [String] = []
        var count: [String: Int] = [:]
        var personLike = Set<String>()
        for turn in turns {
            let tokens = HindiText.tokenize(turn.text).filter { !$0.isDevanagari }
            for (index, token) in tokens.enumerated() {
                let key = token.raw.lowercased()
                count[key, default: 0] += 1
                if display[key] == nil, !commonCapitalised.contains(key), NameMentions.isNameToken(token) {
                    display[key] = NameMentions.displayName(token)
                    order.append(key)
                }
                let before = index > 0 ? tokens[index - 1].raw.lowercased() : ""
                let after = index + 1 < tokens.count ? tokens[index + 1].raw.lowercased() : ""
                if personBefore.contains(before) || personAfter.contains(after) || token.commaAfter { personLike.insert(key) }
            }
        }
        return order.filter { (count[$0] ?? 0) >= 2 && personLike.contains($0) }.compactMap { display[$0] }
    }

    /// Names go into a grammar string literal, so only letters (any script), marks, spaces, apostrophes,
    /// hyphens and dots are allowed.
    static func isGrammarSafe(_ name: String) -> Bool {
        guard (2...40).contains(name.count) else { return false }
        let allowed = CharacterSet.letters.union(.nonBaseCharacters).union(CharacterSet(charactersIn: " '-."))
        return name.unicodeScalars.allSatisfy { allowed.contains($0) }
            && name.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    /// Step 1 grammar: one "yes"/"no" for every line, in order. Listing lines freely made the model enumerate
    /// all of them until it ran out of output; a forced verdict per line keeps it selective and always finishes.
    static func lineVerdictGrammar(count: Int) -> String {
        let items = (1...max(1, count)).map { "\"\\\"L\($0)\\\":\" ws verdict" }.joined(separator: " \",\" ws ")
        return """
        root ::= "{" ws \(items) ws "}"
        verdict ::= "\\"yes\\"" | "\\"no\\""
        ws ::= [ \\t\\n\\r]?
        """
    }

    /// Step 1 output budget: about 8 tokens per line plus the braces.
    static func lineVerdictTokens(count: Int) -> Int { 12 * count + 24 }

    /// Step 2 grammar: the line's kind, a short title, and an owner that can only be one of `names` or null.
    static func reviewGrammar(names: [String]) -> String {
        let owners = (names.filter(isGrammarSafe).map { "\"\\\"\($0)\\\"\"" } + ["\"null\""]).joined(separator: " | ")
        let kinds = TaskLineKind.allCases.map { "\"\\\"\($0.rawValue)\\\"\"" }.joined(separator: " | ")
        return """
        root ::= "{" ws "\\"kind\\":" ws kind "," ws "\\"title\\":" ws title "," ws "\\"owner\\":" ws owner ws "}"
        kind ::= \(kinds)
        owner ::= \(owners)
        title ::= "\\"" char{1,80} "\\""
        char ::= [^\\x22\\\\\\x00-\\x1F]
        ws ::= [ \\t\\n\\r]?
        """
    }

    /// The canonical candidate for a model answer, or nil when it is not one of the names.
    static func verifiedOwner(_ raw: String?, names: [String]) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return names.first { $0.compare(raw, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Lines around `index` for the owner step: who was addressed and who spoke last decide what "you" means.
    static func ownerContext(_ lines: [Line], index: Int, speakerNames: [String: String])
        -> (before: [String], line: String, after: [String]) {
        let before = lines[max(0, index - contextBefore)..<index].map { promptText($0, speakerNames: speakerNames) }
        let afterEnd = min(lines.count, index + 1 + contextAfter)
        let after = lines[(index + 1)..<afterEnd].map { promptText($0, speakerNames: speakerNames) }
        return (before, promptText(lines[index], speakerNames: speakerNames), after)
    }

    /// Indices of the lines step 1 marked, or nil when the answer does not cover the window line for line.
    static func markedIndices(_ marks: [Bool], window: Range<Int>) -> [Int]? {
        guard marks.count == window.count else { return nil }
        return zip(window, marks).compactMap { $0.1 ? $0.0 : nil }
    }
}

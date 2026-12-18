import Foundation

/// Names the reducer may attach to extracted tasks. Everything is optional: with
/// an empty context the extractor still finds tasks but only uses names that are
/// written in the sentence itself.
struct ExtractionContext {
    /// Named meeting attendees (never generic labels such as "Speaker 1").
    var participants: [String] = []
    /// Maps a transcript speaker label to the attendee name the user gave it.
    var speakerNames: [String: String] = [:]
}

/// Grounded, deterministic extraction of requests, assignments and commitments
/// in English, Hinglish (Latin) and Hindi (Devanagari). Every task quotes the
/// exact transcript sentence it came from and stays a suggestion for review.
enum ActionExtractor {
    // MARK: - Public entry point

    static func tasks(in turns: [AnalysisTurn], context: ExtractionContext) -> [SuggestedTask] {
        tasks(in: turns, context: context, hindi: HindiMeetingExtractor.analyze(turns, context: context))
    }

    static func tasks(in turns: [AnalysisTurn], context: ExtractionContext, hindi: HindiAnalysis) -> [SuggestedTask] {
        let rules = englishRules()
        let pieces = sentencePieces(turns)
        var keyed: [HindiKeyedTask] = hindi.tasks
        for (turnIndex, turn) in turns.enumerated() {
            for (sentenceIndex, sentence) in pieces[turnIndex].enumerated() {
                guard !hindi.isClaimed(sentence) else { continue }
                guard !MeetingAnalysisReducer.isNonCommittalSentence(sentence) else { continue }
                guard var task = extract(sentence, turn: turn, rules: rules, context: context) else { continue }
                let outcome = replies(turns: turns, pieces: pieces, turnIndex: turnIndex,
                                      sentenceIndex: sentenceIndex, requestIsQuestion: sentence.hasSuffix("?"))
                if outcome.refused { continue }
                if let accepted = outcome.acceptance {
                    task = SuggestedTask(title: task.title, category: task.category, owner: task.owner,
                        deadlineText: task.deadlineText, priority: task.priority,
                        evidence: task.evidence + [accepted])
                }
                keyed.append(HindiKeyedTask(turn: turnIndex, piece: sentenceIndex, task: task))
            }
        }
        var ordered: [(offset: Int, element: HindiKeyedTask)] = []
        for (offset, item) in keyed.enumerated() { ordered.append((offset, item)) }
        ordered.sort { lhs, rhs in
            if lhs.element.turn != rhs.element.turn { return lhs.element.turn < rhs.element.turn }
            if lhs.element.piece != rhs.element.piece { return lhs.element.piece < rhs.element.piece }
            return lhs.offset < rhs.offset
        }
        return ordered.map { $0.element.task }
    }

    /// True when the sentence that grounds a (model-proposed) task was a request that
    /// the next speaker explicitly declined ("I can't", "nahi ho payega").
    static func isRefusedRequest(evidence: [SourceEvidence], in turns: [AnalysisTurn]) -> Bool {
        guard let first = evidence.first, let turnIndex = turns.firstIndex(where: { $0.id == first.turnID }) else { return false }
        let pieces = sentencePieces(turns)
        guard let sentenceIndex = pieces[turnIndex].firstIndex(where: { $0.contains(first.quote) || first.quote.contains($0) }) else {
            return false
        }
        let sentence = pieces[turnIndex][sentenceIndex]
        return replies(turns: turns, pieces: pieces, turnIndex: turnIndex, sentenceIndex: sentenceIndex,
                       requestIsQuestion: sentence.hasSuffix("?")).refused
    }

    static func sentencePieces(_ turns: [AnalysisTurn]) -> [[String]] {
        turns.map { turn in
            MeetingAnalysisReducer.sentences(in: turn.text).flatMap { sentence in
                sentence.components(separatedBy: "\u{0964}")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .flatMap { splitRunOn($0) }
            }
        }
    }

    private static let runOnPattern = #"(?i)\s+(?=(?:now\s+)?(?:let's|let\u2019s|lets|okay|alright|thanks|thank\s+you)\b)"#

    /// Whisper sometimes drops sentence punctuation. A long English stretch with no punctuation at all is
    /// cut before the usual sentence openers ("okay", "now let's", "thank you"). Pieces stay exact substrings.
    private static func splitRunOn(_ piece: String) -> [String] {
        guard !HindiText.containsDevanagari(piece),
              piece.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?,;:")) == nil,
              piece.split(whereSeparator: { $0.isWhitespace }).count >= 10,
              let regex = RegexCache.regex(runOnPattern) else { return [piece] }
        let range = NSRange(piece.startIndex..<piece.endIndex, in: piece)
        var result: [String] = []
        var start = piece.startIndex
        for match in regex.matches(in: piece, options: [], range: range) {
            guard let cut = Range(match.range, in: piece) else { continue }
            let head = piece[start..<cut.lowerBound]
            guard head.split(whereSeparator: { $0.isWhitespace }).count >= 3 else { continue }
            result.append(String(head).trimmingCharacters(in: .whitespacesAndNewlines))
            start = cut.upperBound
        }
        let tail = String(piece[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result.isEmpty ? [piece] : result
    }

    // MARK: - Replies (acceptance and refusal)

    struct Reply { let turnID: String; let sentence: String }

    static func replies(turns: [AnalysisTurn], pieces: [[String]], turnIndex: Int, sentenceIndex: Int,
                                requestIsQuestion: Bool) -> (refused: Bool, acceptance: SourceEvidence?) {
        if isCancelled(turns: turns, pieces: pieces, turnIndex: turnIndex, sentenceIndex: sentenceIndex) { return (true, nil) }
        for reply in replyWindow(turns: turns, pieces: pieces, turnIndex: turnIndex, sentenceIndex: sentenceIndex) {
            if isRefusal(reply.sentence, requestIsQuestion: requestIsQuestion) { return (true, nil) }
            if isAcceptance(reply.sentence) { return (false, SourceEvidence(turnID: reply.turnID, quote: reply.sentence)) }
        }
        return (false, nil)
    }

    private static func replyWindow(turns: [AnalysisTurn], pieces: [[String]], turnIndex: Int,
                                    sentenceIndex: Int) -> [Reply] {
        var replies: [Reply] = []
        let requester = turns[turnIndex].speaker
        let sameTurn = pieces[turnIndex].dropFirst(sentenceIndex + 1).prefix(2)
        for sentence in sameTurn { replies.append(Reply(turnID: turns[turnIndex].id, sentence: sentence)) }
        var next = turnIndex + 1
        var taken = 0
        while next < turns.count, taken < 2 {
            let candidate = turns[next]
            // A reply from the requester's own voice is not an acceptance.
            if requester == nil || candidate.speaker == nil || candidate.speaker != requester {
                for sentence in pieces[next].prefix(3) { replies.append(Reply(turnID: candidate.id, sentence: sentence)) }
            }
            taken += 1
            next += 1
        }
        return replies
    }

    private static func wordCount(_ sentence: String) -> Int {
        sentence.split(whereSeparator: { $0.isWhitespace }).count
    }

    // MARK: - Cancellation

    /// Whole-clause cancellations. The clause must be the cancellation and nothing else, so "Rahul, cancel that
    /// booking" (a new request) never cancels an earlier task.
    private static let cancellationClauses: Set<String> = Set<String>([
        "never mind", "nevermind", "forget it", "forget that", "scrap that", "scrap it", "cancel that", "cancel it",
        "cancel this", "drop that", "drop it", "ignore that", "ignore it", "leave it", "leave that", "no need",
        "no need now", "not needed", "not needed now", "not needed anymore", "no longer needed", "no longer required",
        "that is cancelled", "that's cancelled", "that is canceled", "that's canceled", "it is cancelled",
        "it's cancelled", "never mind that", "forget about it", "skip that", "skip it", "no longer necessary",
        "rehne do", "rehne de", "rahne do", "rahne de", "chhod do", "chod do", "chhodo", "chodo", "chhor do",
        "zaroorat nahi", "zaroorat nahi hai", "ab zaroorat nahi", "ab zaroorat nahi hai", "jarurat nahi",
        "jarurat nahi hai", "ab jarurat nahi", "ab jarurat nahi hai", "ab nahi chahiye", "nahi chahiye",
        "cancel kar do", "cancel karo", "cancel ho gaya", "cancel hai", "ye cancel hai", "wo cancel hai",
        "yeh cancel hai", "woh cancel hai", "cancel kar diya",
        "\u{0930}\u{0939}\u{0928}\u{0947} \u{0926}\u{094B}", "\u{0930}\u{0939}\u{0928}\u{0947} \u{0926}\u{0940}\u{091C}\u{093F}\u{090F}"
    ])
    private static let cancellationLead: Set<String> = Set<String>([
        "actually", "wait", "sorry", "okay", "ok", "oh", "hmm", "arre", "are", "haan", "accha", "achha", "ji", "listen",
        "so", "and", "but", "well", "no", "nahi", "yaar", "hold", "on", "sir"
    ])
    private static let cancellationTail: Set<String> = Set<String>(["please", "yaar", "ji", "na", "now", "bhai", "anyway", "then", "sir"])

    static func isCancellation(_ sentence: String) -> Bool {
        guard wordCount(sentence) <= 8 else { return false }
        var words = MeetingAnalysisReducer.clauseKey(sentence).split(separator: " ").map(String.init)
        // Peel leading and trailing filler words, then compare the whole remaining clause.
        // "No." / "Nahi" alone is a refusal, handled elsewhere; "no need" keeps its "no" because the phrase list has it.
        while let first = words.first, cancellationLead.contains(first), words.count > 1 {
            if words.count >= 2, cancellationClauses.contains(words.joined(separator: " ")) { break }
            words.removeFirst()
        }
        while let last = words.last, cancellationTail.contains(last), words.count > 1 { words.removeLast() }
        return cancellationClauses.contains(words.joined(separator: " "))
    }

    /// True when the request or promise in `pieces[turnIndex][sentenceIndex]` is withdrawn in the same turn
    /// or in the next two turns, by anyone ("never mind", "rehne do", "cancel that").
    static func isCancelled(turns: [AnalysisTurn], pieces: [[String]], turnIndex: Int, sentenceIndex: Int) -> Bool {
        guard turnIndex < pieces.count else { return false }
        for sentence in pieces[turnIndex].dropFirst(sentenceIndex + 1).prefix(2) where isCancellation(sentence) { return true }
        var next = turnIndex + 1
        while next < pieces.count, next <= turnIndex + 2 {
            for sentence in pieces[next].prefix(3) where isCancellation(sentence) { return true }
            next += 1
        }
        return false
    }

    private static let refusalPhrases: [String] = [
        "can't do", "cant do", "cannot do", "can't take", "can't handle", "won't be able", "not able to do",
        "unable to do", "i won't", "i can't", "i cannot", "no i can't", "sorry i can't", "not possible",
        "nahi ho payega", "nahi ho paega", "nahi ho payegi", "nahi kar paunga", "nahi kar paungi",
        "nahi kar sakta", "nahi kar sakti", "nahi kar sakunga", "nahi kar sakungi", "mujhse nahi",
        "mere se nahi", "nahi ho sakta", "main nahi kar", "mai nahi kar",
        "\u{092E}\u{0941}\u{091D}\u{0938}\u{0947} \u{0928}\u{0939}\u{0940}\u{0902}",
        "\u{0928}\u{0939}\u{0940}\u{0902} \u{0939}\u{094B} \u{092A}\u{093E}\u{090F}\u{0917}\u{093E}",
        "\u{0928}\u{0939}\u{0940}\u{0902} \u{0915}\u{0930} \u{092A}\u{093E}\u{090A}\u{0902}\u{0917}\u{093E}"
    ]
    private static let exactRefusals: Set<String> = Set<String>(["no", "nope", "no sorry", "sorry no", "cant", "can't", "cannot", "nahi", "nahin"])

    static func isRefusal(_ sentence: String, requestIsQuestion: Bool = true) -> Bool {
        guard wordCount(sentence) <= 9 else { return false }
        if HindiText.isRefusal(sentence) { return true }
        let key = MeetingAnalysisReducer.clauseKey(sentence)
        // A bare "No." only declines a question; after a statement it means something else.
        if requestIsQuestion, exactRefusals.contains(key.trimmingCharacters(in: .whitespaces)) { return true }
        return refusalPhrases.contains { key.contains(" " + $0 + " ") }
    }

    private static let acceptancePhrases: [String] = [
        "sure", "okay", "ok", "yes", "yeah", "yep", "will do", "i'll do it", "i will do it", "i'll take care",
        "on it", "done", "got it", "no problem", "absolutely", "definitely", "of course", "i'll handle it",
        "haan", "haanji", "han", "ji", "theek hai", "thik hai", "ho jayega", "kar dunga", "kar dungi",
        "kar deta hoon", "bhej dunga", "bhej dungi", "bana dunga", "bana dungi", "kar lunga", "kar lungi",
        "main kar dunga", "mai kar dunga", "bilkul",
        "\u{0939}\u{093E}\u{0901}", "\u{0939}\u{093E}\u{0902}", "\u{0920}\u{0940}\u{0915} \u{0939}\u{0948}",
        "\u{0915}\u{0930} \u{0926}\u{0942}\u{0902}\u{0917}\u{093E}", "\u{0915}\u{0930} \u{0926}\u{0942}\u{0901}\u{0917}\u{093E}",
        "\u{0939}\u{094B} \u{091C}\u{093E}\u{090F}\u{0917}\u{093E}"
    ]

    static func isAcceptance(_ sentence: String) -> Bool {
        guard wordCount(sentence) <= 8, !isRefusal(sentence, requestIsQuestion: true),
              !MeetingAnalysisReducer.isNonCommittalSentence(sentence) else { return false }
        if HindiText.hasAcceptanceCue(sentence) { return true }
        let key = MeetingAnalysisReducer.clauseKey(sentence)
        return acceptancePhrases.contains { key.contains(" " + $0 + " ") }
    }

    // MARK: - Sentence normalisation

    static func replace(_ pattern: String, in text: String, with template: String = "",
                                options: NSRegularExpression.Options = [.caseInsensitive]) -> String {
        guard let regex = RegexCache.regex(pattern, options: options) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    /// Strips conversational lead-ins ("Okay, so", "Hi,", "Action item:") and end punctuation.
    static func core(_ sentence: String) -> String {
        var text = sentence.replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".!?\u{0964}\u{2026}\"\u{201C}\u{201D} "))
        text = replace(#"^(?:action\s+items?|action|todo|to-do|task|follow[- ]?up)\s*[:\-]\s*"#, in: text)
        // Hesitation sounds anywhere ("i will work on the uh budget") are not words of the task.
        text = replace(#"(?i)(?<![\p{L}'])(?:u+h+|u+m+|e+r+m+|h+m+)(?![\p{L}'])[,]?\s*"#, in: text)
        text = replace(#"^(?:(?:okay|ok|so|and|also|alright|right|then|well|now|yeah|yes|sure|great|cool|perfect|actually|haan|haanji|achha|accha|toh|chalo|ji|hi|hey|hello|namaste)[,]?\s+)+"#, in: text)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Names

    private static func isDevanagari(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x0900 && scalar.value <= 0x097F
    }

    static func isGenericSpeakerLabel(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("speaker ") || lower == "speaker" || lower.hasPrefix("unknown")
    }

    /// Returns the display name for a token that is used as a person, or nil when
    /// the token is not demonstrably a name. Never invents a name.
    static func resolveOwner(_ raw: String, context: ExtractionContext) -> String? {
        let cleaned = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard cleaned.count >= 2, !isGenericSpeakerLabel(cleaned) else { return nil }
        let key = cleaned.lowercased()
        let people = context.participants.filter { !isGenericSpeakerLabel($0) }
        if let exact = people.first(where: { $0.lowercased() == key }) { return exact }
        let firstNameMatches = people.filter {
            ($0.split(separator: " ").first.map { String($0).lowercased() } ?? "") == key
        }
        if firstNameMatches.count == 1 { return firstNameMatches[0] }
        for word in cleaned.split(separator: " ") where WordLists.nameStopwords.contains(String(word).lowercased()) { return nil }
        guard let first = cleaned.unicodeScalars.first else { return nil }
        if isDevanagari(first) { return HindiText.isKnownWord(cleaned) ? nil : cleaned }
        guard CharacterSet.uppercaseLetters.contains(first) else { return nil }
        return cleaned
    }

    // MARK: - Verbs

    private static let actionVerbs: Set<String> = Set<String>([
        "send", "share", "prepare", "create", "update", "review", "approve", "confirm", "schedule", "contact",
        "check", "provide", "complete", "submit", "draft", "follow", "call", "email", "deliver", "finalize",
        "finalise", "investigate", "resolve", "book", "organize", "organise", "arrange", "handle", "make", "write",
        "set", "fix", "order", "buy", "bring", "collect", "compile", "circulate", "post", "upload", "ping", "remind",
        "coordinate", "reach", "talk", "plan", "document", "test", "ship", "publish", "forward", "setup", "prep",
        "get", "find", "build", "design", "run", "pay", "file", "raise", "take", "finish", "work", "look", "reply",
        "respond", "sign", "cancel", "reschedule", "move", "summarize", "summarise", "gather", "track", "clean",
        "add", "remove", "verify", "validate", "prioritize", "assign", "escalate", "negotiate", "present", "demo",
        "record", "print", "dispatch", "install", "register", "apply", "renew", "notify", "inform", "tell", "ask",
        "message", "text", "research", "own", "lead", "drive", "setup", "sync", "walk", "continue"
    ])
    private static let leadingAdverbs: Set<String> = Set<String>([
        "also", "then", "just", "please", "kindly", "first", "quickly", "definitely", "personally", "still", "now",
        "soon", "again", "immediately", "go", "ahead"
    ])

    static func startsWithVerb(_ action: String) -> Bool {
        let words = action.split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased().trimmingCharacters(in: .punctuationCharacters) }
        for (index, lower) in words.enumerated() {
            // "go through the report" / "go over the totals" is work; "go ahead and send" is not the verb.
            if lower == "go", index + 1 < words.count, goParticles.contains(words[index + 1]) { return true }
            if leadingAdverbs.contains(lower) { continue }
            return actionVerbs.contains(lower)
        }
        return false
    }

    private static let goParticles: Set<String> = ["through", "over", "further", "back"]

    /// "audits the invoices" -> "audit the invoices": a recommendation names the person in the third
    /// person, so its verb carries an -s. Only a word whose base form is a known action verb is changed.
    static func baseFormFirstVerb(_ action: String) -> String {
        guard let first = action.split(whereSeparator: { $0.isWhitespace }).first else { return action }
        let word = String(first)
        let lower = word.lowercased()
        guard !isVerbWord(lower), lower.hasSuffix("s"), lower.count > 3 else { return action }
        var candidates: [String] = []
        if lower.hasSuffix("ies") { candidates.append(String(lower.dropLast(3)) + "y") }
        if lower.hasSuffix("es") { candidates.append(String(lower.dropLast(2))) }
        candidates.append(String(lower.dropLast()))
        guard let base = candidates.first(where: { isVerbWord($0) || $0 == "go" }) else { return action }
        // A second verb joined by "and" agrees with the first: "audits the invoices and files" -> "and file".
        var rest = action.dropFirst(word.count).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        for index in rest.indices.dropFirst() where rest[index - 1].lowercased() == "and" {
            let next = rest[index]
            if next.count > 3, next.lowercased().hasSuffix("s"), !isVerbWord(next),
               isVerbWord(String(next.lowercased().dropLast())) {
                rest[index] = String(next.dropLast())
            }
        }
        return base + rest.joined(separator: " ")
    }

    static func isVerbWord(_ word: String) -> Bool {
        actionVerbs.contains(word.lowercased().trimmingCharacters(in: .punctuationCharacters))
    }
}

import Foundation

/// Deterministic English minutes text built from structured extraction results.
/// Used for Hindi and Hinglish meetings, where a small model's own summary is unreliable.
enum MinutesComposer {
    // MARK: - Helpers

    static func list(_ items: [String]) -> String {
        if items.count <= 1 { return items.first ?? "" }
        if items.count == 2 { return items[0] + " and " + items[1] }
        return items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
    }

    /// English form of a deadline written in Hindi or Hinglish ("कल तक" -> "by tomorrow").
    static func englishDeadline(_ verbatim: String) -> String {
        let tokens = HindiText.tokenize(verbatim)
        let keys = tokens.map { $0.key }
        let hasTak = keys.contains("tak") || keys.contains("by")
        if !HindiText.containsDevanagari(verbatim), !keys.contains("tak") { return verbatim }
        for (index, key) in keys.enumerated() {
            if Int(key) != nil, index + 1 < keys.count, HindiText.months.contains(keys[index + 1]) {
                return (hasTak ? "by " : "on ") + key + " " + HindiText.capitalizeFirst(keys[index + 1])
            }
        }
        for key in keys where HindiText.weekdays.contains(key) {
            let day = HindiText.capitalizeFirst(key)
            if keys.contains("agle") { return (hasTak ? "by next " : "next ") + day }
            return (hasTak ? "by " : "on ") + day
        }
        if keys.contains("kal") { return hasTak ? "by tomorrow" : "tomorrow" }
        if keys.contains("parso") { return hasTak ? "by the day after tomorrow" : "the day after tomorrow" }
        if keys.contains("aaj") { return hasTak ? "by today" : "today" }
        if keys.contains("hafte") { return hasTak ? "by next week" : "next week" }
        if keys.contains("mahine") { return hasTak ? "by next month" : "next month" }
        return verbatim
    }

    private static let uninformativeWords: Set<String> = ["date", "the", "on", "go", "with", "finalize", "set", "to", "not", "yet", "decided",
        "is", "still", "pending", "be", "discussed", "in", "next", "meeting", "a", "of"]

    static func words(_ text: String) -> Set<String> {
        var result = Set<String>()
        for piece in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let word = String(piece)
            if !uninformativeWords.contains(word) { result.insert(word) }
        }
        return result
    }

    static func related(_ topic: String, _ text: String) -> Bool {
        let left = words(topic)
        let right = words(text)
        return !left.isDisjoint(with: right)
    }

    static func unique(_ evidence: [SourceEvidence]) -> [SourceEvidence] {
        var seen = Set<String>()
        return evidence.filter { seen.insert($0.turnID + "\u{0}" + $0.quote).inserted }
    }

    static func stripPeriod(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    // MARK: - Summary

    private static let leadingDeadlineWords: Set<String> = ["tomorrow", "today", "tonight", "eod", "eow", "cob"]

    /// A deadline as the summary reads it: translated to English, a repeated word removed and "by" in front of a
    /// bare day or date ("Friday" -> "by Friday", "by Friday Friday" -> "by Friday").
    static func summaryDeadline(_ deadline: String) -> String {
        let english = englishDeadline(deadline).trimmingCharacters(in: .whitespacesAndNewlines)
        var words: [String] = []
        for piece in english.split(whereSeparator: { $0.isWhitespace }) {
            let word = String(piece)
            if let last = words.last, last.lowercased() == word.lowercased() { continue }
            words.append(word)
        }
        guard let first = words.first?.lowercased() else { return "" }
        let joined = words.joined(separator: " ")
        let isDay = HindiText.weekdays.contains(first) || HindiText.months.contains(first)
        let startsWithDigit = first.first?.isNumber == true
        if isDay || startsWithDigit || leadingDeadlineWords.contains(first) { return "by " + joined }
        return joined
    }

    /// An action title without spoken tag questions: "Compare the vendors, right, which is cheaper" ->
    /// "Compare the vendors, which is cheaper"; "Send the totals, okay" -> "Send the totals".
    static func actionTitle(_ title: String) -> String {
        let tags = #"(?i),\s*(?:right|okay|ok|you know)\s*(?=,|$)"#
        var text = MinutesRegex.replace(tags, in: title)
        text = MinutesRegex.replace(#"^,\s*"#, in: text)
        text = MinutesRegex.replace(#",\s*,"#, in: text, with: ",")
        return text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",")))
    }

    private static let followUpGerunds: [String: String] = [
        "book": "booking", "check": "checking", "collect": "collecting", "compare": "comparing",
        "complete": "completing", "continue": "continuing", "draft": "drafting", "evaluate": "evaluating",
        "finalize": "finalizing", "finish": "finishing", "fix": "fixing", "narrow": "narrowing", "plan": "planning",
        "prepare": "preparing", "refine": "refining", "research": "researching", "review": "reviewing",
        "schedule": "scheduling", "send": "sending", "share": "sharing", "test": "testing", "update": "updating",
        "write": "writing"
    ]

    /// One sentence for the overview that groups the follow-up work without owners or deadlines (those stay on
    /// the individual actions): "Follow-up work covers preparing the agenda and sending the deck." When a title
    /// does not start with a known verb, "Next steps are to prepare the agenda and ...".
    static func followUpSentence(_ titles: [String]) -> String {
        guard !titles.isEmpty else { return "" }
        let phrases = titles.compactMap { title -> String? in
            let words = title.split(separator: " ", maxSplits: 1)
            guard words.count == 2, let gerund = followUpGerunds[words[0].lowercased()] else { return nil }
            return gerund + " " + words[1]
        }
        if phrases.count == titles.count {
            return "Follow-up work covers " + list(phrases) + "."
        }
        return "Next steps are to " + list(titles) + "."
    }

    /// "Pawan will prepare the agenda by Friday". A deadline written inside the title is moved out of it, so the
    /// deadline is said once.
    static func taskLine(_ task: SuggestedTask) -> String {
        let split = ActionExtractor.splitDeadline(task.title)
        var base = task.title
        var spoken = task.deadlineText
        if let found = split.deadline {
            let tail = task.title.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            let rest = split.text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-")))
            if tail.lowercased().hasSuffix(found.lowercased()), rest.count >= 3 {
                base = rest
                if spoken == nil { spoken = found }
            }
        }
        let title = HindiText.lowercaseFirst(actionTitle(base))
        var line: String
        if let owner = task.owner { line = owner + " will " + title } else { line = "To do: " + title }
        if let deadline = spoken {
            let phrase = summaryDeadline(deadline)
            if !phrase.isEmpty { line += " " + phrase }
        }
        return line
    }

    private static let workTopicTail: Set<String> = ["part", "parts", "side", "bit", "piece", "work", "stuff", "thing", "things"]

    private static let workTopicDeterminers: Set<String> = ["the", "a", "an", "some", "your", "our", "their", "his", "her", "this",
        "that", "these", "those"]

    private static let workTopicLeadWords: Set<String> = [
        "do", "complete", "continue", "go", "further", "focus", "focusing", "more", "on", "with", "look",
        "looking", "for", "into", "at", "finish", "work", "working", "understand", "research", "narrow", "down",
        "find", "handle", "take", "over", "keep", "start", "get", "make", "sure", "prepare", "review", "check",
        "explore", "study", "improve", "send", "share", "write", "draft", "plan", "fix", "test", "update"
    ]

    /// Verbs that can be left over when a clipped action title is stripped to its subject.
    private static let workTopicVerbs: Set<String> = [
        "recommend", "discuss", "decide", "think", "see", "say", "talk", "ask", "tell", "try", "use", "need", "want",
        "know", "come", "help", "suggest", "consider", "join", "call", "meet", "follow", "proceed", "resume", "move",
        "build", "create", "add", "remove", "change", "finalize", "confirm", "approve", "decided", "done"
    ]

    /// A work subject as the overview names it: "the seed swap", but "spare pots" and "plot photos" without
    /// an article, and a name or acronym ("GPS", "API") as it is.
    static func withArticle(_ topic: String) -> String {
        let trimmed = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return trimmed }
        let lead = trimmed.split(separator: " ").first.map { String($0).lowercased() } ?? ""
        if first.isUppercase || workTopicDeterminers.contains(lead) { return trimmed }
        let last = trimmed.split(separator: " ").last.map(String.init) ?? trimmed
        if last.count > 3, last.hasSuffix("s"), !last.hasSuffix("ss") { return trimmed }
        return "the " + trimmed
    }

    /// Subjects named by the agreed work, for an overview when nobody stated an agenda: "Do the sync part" -> "sync",
    /// "Look further into the delivery rota" -> "delivery rota". The leading verbs, determiners and
    /// words like "part" are dropped; a phrase still longer than four words is left out.
    static func workTopics(_ titles: [String]) -> [String] {
        var topics: [String] = []
        var seen = Set<String>()
        for title in titles {
            for clause in title.components(separatedBy: " and ") {
                var words = clause.split(separator: " ")
                    .map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                    .filter { !$0.isEmpty }
                while let first = words.first, workTopicLeadWords.contains(first.lowercased()) { words.removeFirst() }
                while let first = words.first, workTopicDeterminers.contains(first.lowercased()) { words.removeFirst() }
                while let last = words.last, workTopicTail.contains(last.lowercased()) { words.removeLast() }
                guard !words.isEmpty, words.count <= 4 else { continue }
                // A title that was only a verb ("Recommend") names no subject.
                if words.count == 1, workTopicVerbs.contains(words[0].lowercased()) { continue }
                let phrase = words.joined(separator: " ")
                if seen.insert(phrase.lowercased()).inserted { topics.append(phrase) }
            }
        }
        return Array(topics.prefix(4))
    }

    /// - Parameter sharedArticle: true writes "discussed the launch date, vendor and budget" (agenda titles); false
    ///   expects each topic to carry its own article already (`withArticle`).
    static func executiveSummary(names: [String], topics: [String], decisionPhrases: [String],
                                 tasks: [SuggestedTask], openSubjects: [String], sharedArticle: Bool = true) -> String {
        var sentences: [String] = []
        if !topics.isEmpty {
            let subject = names.isEmpty ? "The meeting covered" : list(names) + " discussed"
            let lowered = topics.map { HindiText.lowercaseFirst($0) }
            sentences.append(subject + (sharedArticle ? " the " : " ") + list(lowered) + ".")
        }
        if !decisionPhrases.isEmpty {
            let lead = names.count > 1 ? "They decided to " : "The meeting resolved to "
            sentences.append(lead + list(decisionPhrases.map { HindiText.lowercaseFirst(stripPeriod($0)) }) + ".")
        }
        if !tasks.isEmpty {
            var lines: [String] = []
            for task in tasks.prefix(4) { lines.append(taskLine(task)) }
            sentences.append(contentsOf: lines.map {
                HindiText.capitalizeFirst(stripPeriod($0)) + "."
            })
            if tasks.count == 5 { sentences.append("There is one more action.") }
            if tasks.count > 5 { sentences.append("There are \(tasks.count - 4) more actions.") }
        }
        if !openSubjects.isEmpty {
            let lowered = openSubjects.map { HindiText.lowercaseFirst($0) }
            sentences.append("The " + list(lowered) + (lowered.count == 1 ? " remains open." : " remain open."))
        }
        return sentences.joined(separator: " ")
    }

    // MARK: - Discussion

    static func discussion(_ hindi: HindiAnalysis) -> [SupportedPoint] {
        var points: [SupportedPoint] = []
        for topic in hindi.topics {
            var evidence: [SourceEvidence] = [topic.evidence]
            var outcome = ""
            if let decision = hindi.decisions.first(where: { related(topic.title, $0.text) }) {
                evidence += decision.evidence
                let opinion = hindi.opinions.first(where: { related(topic.title, $0.subject) && related($0.subject, decision.text) })
                if let opinion = opinion {
                    evidence.append(opinion.evidence)
                    let reason = opinion.reason.map { " for " + $0 } ?? ""
                    outcome = opinion.subject + " preferred" + reason + "; selected"
                } else if decision.proposed, let detail = decision.detail {
                    outcome = "proposed " + detail + " and finalized"
                } else {
                    outcome = "decided to " + HindiText.lowercaseFirst(stripPeriod(decision.text))
                }
            } else if let issue = hindi.openIssues.first(where: { related(topic.title, $0.subject) }) {
                evidence += issue.evidence
                outcome = "not yet decided"
                if issue.nextMeeting { outcome += "; to be discussed in the next meeting" }
                if issue.pending && !issue.undecided { outcome = "still pending" }
            } else if let opinion = hindi.opinions.first(where: { related(topic.title, $0.subject) }) {
                evidence.append(opinion.evidence)
                outcome = opinion.subject + " preferred" + (opinion.reason.map { " for " + $0 } ?? "")
            } else {
                outcome = "discussed"
            }
            points.append(SupportedPoint(text: topic.title + ": " + outcome + ".", evidence: unique(evidence)))
        }
        return points
    }
}

import Foundation

/// The facts the summary pass may use: the checked results of one meeting, never its transcript.
///
/// The minutes model reads only these facts and writes two to four sentences. `MinutesSummaryWriter.verify` then
/// checks the result sentence by sentence against the same facts, so a fluent summary can never say more than the
/// minutes below it. Empty lists are left out of the prompt entirely: a small model asked about an empty list tends to
/// write "No decisions were made."
struct SummaryFacts: Equatable, Sendable {
    var people: [String] = []
    var topics: [String] = []
    var discussion: [String] = []
    var decisions: [String] = []
    /// "Lena will check the crash logs" or "The team will book the hall". Deadlines stay on the actions.
    var followUp: [String] = []
    var open: [String] = []

    /// Too little to summarize: the deterministic overview is used as it is.
    var isThin: Bool { topics.isEmpty && discussion.isEmpty && decisions.isEmpty && followUp.isEmpty }

    /// Every fact as one lowercased text, for checking that a summary word came from the facts.
    var searchableText: String {
        (people + topics + discussion + decisions + followUp + open).joined(separator: "\n").lowercased()
    }

    /// The prompt's JSON object, keys in reading order and empty lists left out.
    func json() throws -> String {
        let encoder = JSONEncoder()
        var parts: [String] = []
        for (key, values) in [("people", people), ("topics", topics), ("discussion", discussion),
                              ("decisions", decisions), ("followUp", followUp), ("open", open)] where !values.isEmpty {
            parts.append("\"\(key)\":" + String(decoding: try encoder.encode(values), as: UTF8.self))
        }
        return "{" + parts.joined(separator: ",") + "}"
    }

    /// Collects the facts from the reduced meeting: attendees and task owners, topic titles, overview-worthy discussion,
    /// decisions without their conversational lead-in, who will do what, and the subjects left open.
    static func make(turns: [AnalysisTurn], participants: [String], speakerNames: [String: String],
                     discussion: [SupportedPoint], decisions: [SupportedPoint], tasks: [SuggestedTask],
                     minutes: MinutesContent) -> SummaryFacts {
        var facts = SummaryFacts()
        func addPerson(_ raw: String) {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  !SpeakerNameInference.isGenericLabel(name), !facts.people.contains(name) else { return }
            facts.people.append(name)
        }
        for name in participants { addPerson(name) }
        for name in speakerNames.values.sorted() { addPerson(name) }
        for owner in tasks.compactMap(\.owner) { addPerson(owner) }
        facts.people = Array(facts.people.prefix(10))

        facts.topics = Array(minutes.topics.map(\.title).filter { !HindiText.looksHindi($0) }.prefix(5))

        // The model rewrites each point in the third person, so "We should focus on ..." is a usable fact here even
        // though the template overview may not quote it.
        facts.discussion = Array(discussion.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !HindiText.looksHindi($0) && $0.utf8.count <= 280
                && MeetingAnalysisReducer.isSummaryContext($0)
                && !MinutesBuilder.isSpokenFragment($0, turns: turns)
        }.prefix(5))

        facts.decisions = Array(decisions.map(\.text).filter { !HindiText.looksHindi($0) }.map {
            HindiText.capitalizeFirst(MinutesComposer.stripPeriod(MinutesBuilder.shortPhrase($0))) + "."
        }.prefix(5))

        facts.followUp = Array(tasks.compactMap { task -> String? in
            let title = ActionExtractor.splitDeadline(MinutesComposer.actionTitle(task.title)).text
            let work = HindiText.lowercaseFirst(MinutesComposer.stripPeriod(title))
            guard work.split(separator: " ").count >= 2, !HindiText.looksHindi(work) else { return nil }
            if let owner = task.owner, !owner.isEmpty { return owner + " will " + work }
            // Without an owner the model tends to invent one ("the team deciding to ..."); name the team instead.
            return "The team will " + work
        }.prefix(6))

        facts.open = Array(minutes.openIssues.map(\.subject).filter {
            !HindiText.looksHindi($0) && $0.count <= 80
        }.prefix(4))
        return facts
    }
}

/// Checks the summary the model wrote from `SummaryFacts`. Sentences are judged one at a time; a sentence that adds a
/// name, number or date, claims a decision when none was made, guesses someone's pronouns, talks about the minutes
/// instead of the meeting, or copies the transcript is dropped. The summary is used only when its opening sentence
/// survives, so the paragraph still begins with what the meeting covered; otherwise the caller keeps the
/// deterministic overview.
enum MinutesSummaryWriter {
    static let maxSentences = 5

    static func verify(_ draft: String, facts: SummaryFacts, turns: [AnalysisTurn]) -> String? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\n"), !HindiText.looksHindi(text), !facts.isThin else { return nil }
        let sentences = split(text)
        guard let first = sentences.first, isSupported(first, facts: facts, turns: turns) else { return nil }
        var kept = [first]
        for sentence in sentences.dropFirst() where kept.count < maxSentences {
            // The opening sentence previews the subjects, so only later sentences count as repeats.
            guard isSupported(sentence, facts: facts, turns: turns),
                  !kept.dropFirst().contains(where: { repeats(sentence, $0, names: facts.people) }) else { continue }
            kept.append(sentence)
        }
        let result = kept.joined(separator: " ")
        return result.count >= 30 ? result : nil
    }

    /// Sentences ending in a full stop or exclamation mark; a decimal point or an abbreviation such as "e.g." does not
    /// end a sentence because the next character is not a space followed by a capital letter.
    static func split(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            guard ".!?".contains(character) else { continue }
            let nextIndex = index + 1
            let atEnd = nextIndex >= characters.count
            let breaks = atEnd || (characters[nextIndex] == " " && nextIndex + 1 < characters.count
                                   && characters[nextIndex + 1].isUppercase)
            if breaks {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }
        return sentences
    }

    /// A sentence at least half of whose content words were already said ("Follow-up work includes Sara booking the
    /// hall" after "Sara was assigned to book the hall"). Names are left out, since they recur in good sentences too;
    /// words are compared by a rough stem ("booking" and "book").
    static func repeats(_ sentence: String, _ earlier: String, names: [String] = []) -> Bool {
        let nameWords = Set(names.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
        func stem(_ word: String) -> String {
            for suffix in ["ing", "ed", "es", "s"] where word.count > suffix.count + 3 && word.hasSuffix(suffix) {
                return String(word.dropLast(suffix.count))
            }
            return word
        }
        func words(_ text: String) -> Set<String> {
            Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                .filter { $0.count > 3 && !nameWords.contains($0) }.map(stem))
        }
        let own = words(sentence)
        guard own.count >= 5 else { return false }
        return Double(own.intersection(words(earlier)).count) / Double(own.count) >= 0.5
    }

    /// Commentary on what the facts lack ("The meeting did not leave any open items.") says nothing about the meeting.
    private static let absence =
        #"(?i)\b(?:did not (?:leave|make|reach|specify|mention)|no (?:open|further|other|specific) (?:items|issues|questions|decisions|details)|were not (?:specified|mentioned))\b"#

    private static let gendered = #"(?i)\b(?:he|she|him|his|her|hers|himself|herself)\b"#
    private static let meta = #"(?i)\b(?:these facts|the facts|the minutes|action list|action items?|json|transcript)\b"#
    /// A claim that something was decided. "did not resolve" and "not yet agreed" are not claims.
    private static let decisionWords =
        #"(?i)(?<!not )(?<!n't )(?<!not yet )\b(?:decid\w*|decision\w*|agree\w*|resolv\w*|approv\w*|finali[sz]\w*)\b"#
    /// Filler that sounds like a summary but says nothing: "Follow-up work was shared out to each participant, with
    /// the goal of finishing the necessary steps." Applied only to sentences that name nobody.
    private static let vague =
        #"(?i)\b(?:each individual|every individual|individual tasks|the necessary tasks|necessary steps|various tasks|specific tasks|with the goal of|clear division|all necessary|ensure that all|each participant|every participant)\b"#
    /// Capitalized words a summary sentence may open with or use without them appearing in the facts.
    private static let commonCapitalized: Set<String> = [
        "the", "a", "an", "it", "they", "this", "these", "there", "follow", "follow-up", "next", "work", "meeting",
        "members", "team", "participants", "attendees", "discussion", "decisions", "in", "on", "at", "for", "with",
        "after", "before", "during", "finally", "also", "both", "all", "open", "remaining", "i", "and", "but"
    ]

    /// True when every claim-like token of the sentence can be found in the facts.
    static func isSupported(_ sentence: String, facts: SummaryFacts, turns: [AnalysisTurn]) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12, trimmed.count <= 420, !trimmed.hasSuffix("?"),
              !trimmed.contains("\""), !trimmed.contains("\u{201C}") else { return false }
        guard !MinutesRegex.matches(gendered, in: trimmed), !MinutesRegex.matches(meta, in: trimmed),
              !MinutesRegex.matches(absence, in: trimmed) else { return false }
        // Filler is dropped only when the sentence names nobody: "assign specific tasks: Lena will ..." still informs.
        if MinutesRegex.matches(vague, in: trimmed) {
            let lowered = trimmed.lowercased()
            let namesSomeone = facts.people.contains { person in
                person.lowercased().split(separator: " ").contains { lowered.contains($0) }
            }
            if !namesSomeone { return false }
        }
        if facts.decisions.isEmpty, MinutesRegex.matches(decisionWords, in: trimmed) { return false }
        let source = facts.searchableText
        for raw in trimmed.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "'" }) {
            var word = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "-'"))
            if word.lowercased().hasSuffix("'s") { word = String(word.dropLast(2)) }
            guard !word.isEmpty else { continue }
            let lower = word.lowercased()
            if word.contains(where: \.isNumber) {
                guard source.contains(lower) else { return false }
            } else if WordLists.calendarWords.contains(lower), !source.contains(lower) {
                return false
            } else if word.first?.isUppercase == true, !commonCapitalized.contains(lower), !source.contains(lower) {
                // A name, product or place the facts never mention.
                return false
            }
        }
        return !MeetingAnalysisReducer.isTranscriptCopy(text: trimmed, turns: turns)
    }
}

import Foundation

extension MeetingAnalysisReducer {
    // MARK: - Tasks from the two model steps

    /// Tasks from the model's task steps, after code checks: the sentence must be in the transcript, the request must
    /// not have been refused or cancelled, the title's object words must come from the sentence, and the owner must
    /// be one of the meeting's names. A rule owner is used when the model chose nobody, or when the rule's name is
    /// spoken in the sentence itself ("Neha, you continue ...").
    /// - Parameter confirmedSpeakerNames: names a person gave to voices. Unlike `speakerNames`, which also holds names
    ///   guessed from the conversation, these are certain enough to say who gave an instruction.
    static func tasksFromFindings(_ findings: [TaskFinding], turns: [AnalysisTurn], floor: [SuggestedTask],
                                          owners: [String], speakerNames: [String: String] = [:],
                                          confirmedSpeakerNames: [String: String] = [:]) -> [SuggestedTask] {
        let texts = Dictionary(turns.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        let speakers = Dictionary(turns.map { ($0.id, $0.speaker) }, uniquingKeysWith: { first, _ in first })
        var result: [SuggestedTask] = []
        // The line before, by the same speaker, so a sentence the recogniser split in two keeps its owner.
        var previous: (label: String?, owner: String?)?
        for finding in findings {
            let sentence = finding.sentence
            let label = speakers[finding.turnID] ?? nil
            // Who said the line, when that is known for sure: a name a person gave the voice, or a voice label that
            // is already a name. A name only guessed from the conversation is not enough to clear an owner.
            let speakerName = label.flatMap { value in
                confirmedSpeakerNames[value] ?? (SpeakerNameInference.isGenericLabel(value) ? nil : value)
            }
            guard !sentence.isEmpty, let text = texts[finding.turnID], text.contains(sentence) else { continue }
            let evidence = [SourceEvidence(turnID: finding.turnID, quote: sentence)]
            guard !ActionExtractor.isRefusedRequest(evidence: evidence, in: turns) else { continue }
            // "Yes, I'll take it" accepts the request before it, which is already the task.
            guard !isShortAcknowledgement(sentence) else { continue }
            // "Did everyone see the email?" asks for information; only "can you ...?" style questions request work.
            guard !isNonRequestQuestion(sentence) else { continue }
            let rule = floor.first { task in
                guard let first = task.evidence.first, first.turnID == finding.turnID else { return false }
                return first.quote.contains(sentence) || sentence.contains(first.quote)
            }
            var owner = TaskFindingPlanner.verifiedOwner(finding.owner, names: owners)
            // The person giving an instruction is not the one doing it. The model often names the speaker of
            // "Also look for some spare pots"; unless the line is the speaker's own promise, that is a guess.
            if let chosen = owner, let speakerName, sameOwner(chosen, speakerName), !isFirstPersonLine(sentence) {
                owner = nil
            }
            if let ruleOwner = rule?.owner, owner == nil || namedIn(sentence, ruleOwner) { owner = ruleOwner }
            // A person named at the start of the line is the one being told ("Yusuf, can you ...", "Ben will ...").
            if let addressed = openingName(sentence, names: owners) ?? soleNamedPerson(sentence, names: owners) {
                owner = addressed
            }
            // "I should take the seed order" belongs to whoever said it. With no name in the line, a different person
            // chosen by the model is a guess, so the owner is the speaker's name when known and otherwise left empty.
            if isFirstPersonLine(sentence), !owners.contains(where: { namedIn(sentence, $0) }) {
                owner = label.flatMap { speakerNames[$0] }
            }
            // "and looks for some spare pots in the shed" continues "I would recommend that Iris goes through the
            // seed packets" when the same person said both: it is the same request, so it has the same owner.
            if owner == nil, isContinuation(sentence), let previous, label != nil, previous.label == label,
               let inherited = previous.owner {
                owner = inherited
            }
            previous = (label, owner)
            guard let title = groundedTitle(finding.title, sentence: sentence, names: owners) ?? rule?.title,
                  isSubstantive(title) else { continue }
            let deadline = rule?.deadlineText ?? ActionExtractor.splitDeadline(ActionExtractor.core(sentence)).deadline
            let support = rule.map { Array($0.evidence.dropFirst()) } ?? []
            result.append(SuggestedTask(title: title, category: category(for: title), owner: owner,
                                        deadlineText: deadline, priority: nil, evidence: uniqueEvidence(evidence + support)))
        }
        return result
    }

    /// Two spellings of one person: "Lena" and "Lena Fox", any case.
    static func sameOwner(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalize(lhs), right = normalize(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        if left == right { return true }
        return left.split(separator: " ").first == right.split(separator: " ").first
    }

    /// A line that carries on the previous sentence of the same speaker: it starts in lower case with "and", "also"
    /// or "then" and a verb in the third person ("and looks for ...", "also checks ...").
    static func isContinuation(_ sentence: String) -> Bool {
        let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.range(of: #"^(?:and|also|then)\s+(?:also\s+)?[a-z]{2,}s\b"#, options: .regularExpression) != nil
    }

    /// The model's title when its object words come from the sentence (one may be missing in a long title); nil when
    /// the model invented it ("Find the best model" from "out of which X was the best").
    private static func groundedTitle(_ raw: String, sentence: String, names: [String] = []) -> String? {
        let english = HindiText.containsDevanagari(raw) ? HindiText.englishPhrase(raw) : raw
        let title = tidyTaskTitle(cleanFindingTitle(polishedTask(english), names: names))
        guard isSubstantive(title), TaskGrounding.claimDetailsMatch(title, cited: [sentence]) else { return nil }
        // Compare meaningful words only: small words such as "at" or "in" are not counted on either side.
        let meaningful = stems(title)
        let object = verbAndObject(title).object.filter { meaningful.contains($0) }
        guard !object.isEmpty else { return nil }
        let source = stems(sentence).union(stems(HindiText.englishPhrase(sentence)))
            .union(stems(HindiRomanizer.romanize(sentence)))
        let supported = object.filter { source.contains($0) }.count
        let allowedMissing = object.count >= 4 ? 1 : 0
        return supported >= object.count - allowedMissing ? title : nil
    }

    /// Turns a model title that narrates the assignment into the instruction itself: drops people's names and a
    /// leading "recommend that", "assign", "will be", and puts the first verb in its base form.
    /// "Recommend that Maya goes through the delivery rota" -> "Go through the delivery rota".
    static func cleanFindingTitle(_ title: String, names: [String]) -> String {
        var text = title
        for name in names where !name.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            text = text.replacingOccurrences(of: #"(?i)\b"# + escaped + #"\b(?:'s)?"#, with: "", options: .regularExpression)
        }
        let leads = [
            #"(?i)^\s*(?:recommend|suggest|ask|tell|assign|request)(?:s|ed)?\s+(?:that\s+)?(?:to\s+)?"#,
            #"(?i)^\s*(?:will\s+be|will|should\s+be|should|is\s+going\s+to|are\s+going\s+to|to)\s+"#
        ]
        for pattern in leads {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        var words = text.split(separator: " ").map(String.init)
        if let first = words.first {
            words[0] = baseVerb(first)
        }
        let cleaned = polishedTask(words.joined(separator: " "))
        return isSubstantive(cleaned) ? cleaned : title
    }

    private static let irregularVerbs = ["goes": "go", "does": "do", "has": "have", "doing": "do", "going": "go", "having": "have"]

    /// "goes" -> "go", "looks" -> "look", "doing" -> "do", "handling" -> "handle". Unknown words stay as they are.
    private static func baseVerb(_ word: String) -> String {
        let lower = word.lowercased()
        if let base = irregularVerbs[lower] { return base }
        if lower.hasSuffix("ing"), lower.count > 5 {
            let stem = String(lower.dropLast(3))
            if ActionExtractor.isVerbWord(stem) { return stem }
            if ActionExtractor.isVerbWord(stem + "e") { return stem + "e" }
            if let last = stem.last, stem.count >= 3, stem.dropLast().last == last,
               ActionExtractor.isVerbWord(String(stem.dropLast())) { return String(stem.dropLast()) }
        }
        if lower.hasSuffix("es"), ActionExtractor.isVerbWord(String(lower.dropLast(2))) { return String(lower.dropLast(2)) }
        if lower.hasSuffix("s"), !lower.hasSuffix("ss"), ActionExtractor.isVerbWord(String(lower.dropLast())) {
            return String(lower.dropLast())
        }
        return word
    }

    private static let acknowledgementOpeners: Set<String> = [
        "yes", "yeah", "yep", "sure", "okay", "ok", "haan", "han", "haanji", "theek", "thik", "ji", "done", "fine",
        "alright", "will", "absolutely", "definitely"
    ]

    /// A reply of up to six words that opens with "yes", "sure", "haan" and does not itself ask anyone for anything.
    static func isShortAcknowledgement(_ sentence: String) -> Bool {
        let words = normalize(sentence).split(separator: " ").map(String.init)
        guard let first = words.first, words.count <= 6, acknowledgementOpeners.contains(first) else { return false }
        return !words.contains("please") && !words.contains("you")
    }

    /// A question that asks for information. Tag endings ("..., right?", "na?") make an instruction, not a question,
    /// and "can / could / will / would you ...?" or "please" questions do request work.
    static func isNonRequestQuestion(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let untagged = trimmed.replacingOccurrences(
            of: #"(?i)[,\s]+(?:right|okay|ok|na|no|theek hai|thik hai|yeah)\s*\?\s*$"#, with: ".", options: .regularExpression)
        guard untagged.hasSuffix("?") else { return false }
        return untagged.range(of: #"(?i)\b(?:can|could|will|would)\s+you\b|\bplease\b"#, options: .regularExpression) == nil
    }

    /// The candidate named at the very start of the line, as an address ("Ben, ...") or as the subject of an
    /// assignment ("Ben will ...", "Ben should ...", "Ben to ...").
    static func openingName(_ sentence: String, names: [String]) -> String? {
        let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        for name in names where !name.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            let lead = #"(?i)^(?:(?:and|so|okay|ok|now|then|also)[,\s]+)?"# + escaped
            if text.range(of: lead + #"\s*,"#, options: .regularExpression) != nil
                || text.range(of: lead + #"\s+(?:will|should|is\s+going\s+to|to)\b"#, options: .regularExpression) != nil {
                return name
            }
        }
        return nil
    }

    /// The one candidate the line itself names ("I would recommend that Maya looks at ..."), unless the name is only
    /// the receiver ("share them with Maya", "send it to Maya"). Two or more names leave the model's choice alone.
    static func soleNamedPerson(_ sentence: String, names: [String]) -> String? {
        var found: [String] = []
        for name in names where !name.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            let pattern = #"(?i)(?<!\bwith )(?<!\bto )(?<!\bfrom )(?<!\babout )(?<!\bby )\b"# + escaped + #"\b"#
            if sentence.range(of: pattern, options: .regularExpression) != nil { found.append(name) }
        }
        return found.count == 1 ? found[0] : nil
    }

    /// True when the speaker is the one who will do the work: "I'll send it", "Actually, I want that I should take
    /// the seed order". "I want you to ..." asks someone else, so it is not one.
    static func isFirstPersonLine(_ sentence: String) -> Bool {
        let text = ActionExtractor.core(sentence).lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let lead = #"^(?:(?:actually|honestly|basically|personally)[,]?\s+)?"#
        let selfForms = #"(?:i'll|i\s+will|i'm\s+going\s+to|i\s+am\s+going\s+to|let\s+me|i\s+(?:should|can|could|shall|must)|i\s+(?:want|need|would\s+like)\s+to|i'd\s+like\s+to|i\s+(?:want|think|feel|wish)\s+(?:that\s+)?i)\b"#
        return text.range(of: lead + selfForms, options: .regularExpression) != nil
    }

    private static func namedIn(_ sentence: String, _ name: String) -> Bool {
        guard let first = normalize(name).split(separator: " ").first else { return false }
        return normalize(sentence).split(separator: " ").contains(first)
    }

    /// Spoken filler left in a task title: repeated words, ", right,", a trailing "which ..." aside, "your",
    /// and closers such as "as you said".
    static func tidyTaskTitle(_ title: String) -> String {
        var text = title
        let steps: [(String, String)] = [
            (#"(?i)\b([\p{L}']+)(?:\s+\1\b)+"#, "$1"),
            (#"(?i),\s*(?:right|okay|ok|you know|i mean)\s*(?=,|$)"#, ""),
            (#"(?i),\s*(?:which|because|since)\b.*$"#, ""),
            (#"(?i)\byour(?:self)?\b\s*"#, ""),
            (#"(?i)\s+(?:as\s+you\s+said|as\s+we\s+discussed|whatever\s+we\s+discussed.*|from\s+now\s+on)$"#, "")
        ]
        for (pattern, template) in steps {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let tidy = polishedTask(text)
        return isSubstantive(tidy) ? tidy : title
    }

    /// A later swap ("you take the checkout screens, and Neha will do the vendor review") replaces the earlier owner of the
    /// same work. It applies only when the earlier owner is given other work at that point, so two people asked to
    /// do similar things both keep their tasks.
    static func supersedeReassignedTasks(_ tasks: [SuggestedTask], order: [String: Int]) -> [SuggestedTask] {
        func position(_ task: SuggestedTask) -> Int { task.evidence.compactMap { order[$0.turnID] }.min() ?? Int.max }
        func overlaps(_ lhs: Set<String>, _ rhs: Set<String>) -> Bool {
            let shared = lhs.intersection(rhs).count
            return shared > 0 && Double(shared) / Double(max(1, min(lhs.count, rhs.count))) >= 0.5
        }
        var dropped = Set<Int>()
        var reassignments = Set<Int>()
        for (index, earlier) in tasks.enumerated() {
            guard let earlierOwner = earlier.owner, position(earlier) != Int.max else { continue }
            let work = workTopic(earlier.title)
            guard !work.isEmpty else { continue }
            let replacing = tasks.indices.filter { other in
                let later = tasks[other]
                guard other != index, let laterOwner = later.owner, normalize(laterOwner) != normalize(earlierOwner),
                      position(later) != Int.max, position(later) > position(earlier),
                      overlaps(work, workTopic(later.title)) else { return false }
                return tasks.indices.contains { next in
                    next != index && tasks[next].owner.map(normalize) == normalize(earlierOwner)
                        && position(tasks[next]) > position(earlier) && abs(position(tasks[next]) - position(later)) <= 2
                }
            }
            if !replacing.isEmpty {
                dropped.insert(index)
                reassignments.formUnion(replacing)
            }
        }
        // The swap is the final word on that work: an earlier task on the same work that already names the new
        // owner (the model can attach a pre-swap line to either person) is a restatement of the swapped task.
        for (index, earlier) in tasks.enumerated() where !dropped.contains(index) && !reassignments.contains(index) {
            guard let owner = earlier.owner, position(earlier) != Int.max else { continue }
            let work = workTopic(earlier.title)
            guard !work.isEmpty else { continue }
            let restated = reassignments.contains { later in
                tasks[later].owner.map(normalize) == normalize(owner) && position(tasks[later]) > position(earlier)
                    && overlaps(work, workTopic(tasks[later].title))
            }
            if restated { dropped.insert(index) }
        }
        return tasks.enumerated().compactMap { dropped.contains($0.offset) ? nil : $0.element }
    }

    /// Words that name what a task is about. A swap is usually spoken loosely, so the leading verb (known or
    /// not) and words that only describe the amount or kind of work are left out: "Polish the checkout page
    /// fully" and "Do the checkout page bit" are both about the checkout page.
    static func workTopic(_ title: String) -> Set<String> {
        var words: [String] = []
        for piece in HindiText.englishPhrase(title).split(whereSeparator: { $0.isWhitespace }) {
            let word = String(piece).lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if !word.isEmpty { words.append(word) }
        }
        if words.count > 1 { words.removeFirst() }
        return Set(words.filter { !objectFiller.contains($0) && !genericWork.contains($0) }.map(stem))
            .subtracting(genericWork.map(stem))
    }

    private static let genericWork: Set<String> = [
        "do", "doing", "done", "part", "parts", "side", "work", "thing", "things", "stuff", "bit", "piece",
        "complete", "completely", "whole", "entire", "full", "fully", "next", "best", "better", "good", "new",
        "more", "further", "again", "continue", "finding", "find", "redesign", "design", "make", "sure", "all",
        "everything", "something", "it", "them", "as", "you", "said", "discussed", "whatever", "we", "about"
    ]

    static func isHindiGrounded(_ task: SuggestedTask) -> Bool {
        task.evidence.contains { HindiText.containsDevanagari($0.quote) }
    }

    static func mergeTasks(_ lhs: [SuggestedTask], with rhs: [SuggestedTask],
                                   order: [String: Int] = [:]) -> [SuggestedTask] {
        deduplicateTasks(lhs + rhs, modelCount: lhs.count, order: order)
    }

    /// A rescission invalidates the previous outcome without implying a replacement.
    static func removeRescindedDecisions(_ decisions: [SupportedPoint], turns: [AnalysisTurn]) -> [SupportedPoint] {
        var latestRescission: [String: Int] = [:]
        var turnIndex: [String: Int] = [:]
        for (index, turn) in turns.enumerated() {
            turnIndex[turn.id] = index
            for sentence in sentences(in: turn.text) {
                let text = ActionExtractor.core(sentence)
                guard let subject = MinutesRegex.firstMatch(
                    #"(?i)^we (?:rescinded|reversed|withdrew) (?:our|the) decision to (.+)$"#,
                    in: text, group: 1) else { continue }
                latestRescission[normalize(subject)] = index
            }
        }
        return decisions.filter { decision in
            let short = MinutesBuilder.splitReason(MinutesBuilder.shortPhrase(decision.text)).head
            guard let rescinded = latestRescission[normalize(short)],
                  let confirmed = decision.evidence.compactMap({ turnIndex[$0.turnID] }).max() else { return true }
            return confirmed >= rescinded
        }
    }

    /// Settled outcomes only: see `DecisionExtractor` for the accepted markers and the
    /// question, conditional, negation and undecided exclusions.
    static func explicitDecisions(in turns: [AnalysisTurn], hindi: HindiAnalysis) -> [SupportedPoint] {
        turns.flatMap { turn in
            sentences(in: turn.text).flatMap { sentence in
                sentence.components(separatedBy: "\u{0964}").compactMap { piece -> SupportedPoint? in
                    let quote = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !quote.isEmpty, !hindi.isClaimed(quote), DecisionExtractor.isDecision(quote) else { return nil }
                    let text = polished(DecisionExtractor.minuteText(quote))
                    guard isSubstantive(text) else { return nil }
                    return SupportedPoint(text: text, evidence: [SourceEvidence(turnID: turn.id, quote: quote)])
                }
            }
        }
    }

    private static let unresolvedMarkers = ["not decided", "no decision", "remains open", "still open", "pending approval",
        "not yet agreed", "deferred until", "needs further discussion"]

    static func unresolvedOutcomes(in turns: [AnalysisTurn], hindi: HindiAnalysis) -> [SupportedPoint] {
        return groundedSentences(in: turns) { sentence in
            if hindi.isClaimed(sentence) { return false }
            let lower = sentence.lowercased()
            return unresolvedMarkers.contains(where: lower.contains) || isUndecidedSentence(sentence)
        }
    }

    private static func groundedSentences(in turns: [AnalysisTurn], matching predicate: (String) -> Bool) -> [SupportedPoint] {
        turns.flatMap { turn in
            sentences(in: turn.text).compactMap { sentence in
                guard predicate(sentence), isSubstantive(sentence) else { return nil }
                return SupportedPoint(text: polished(sentence),
                                      evidence: [SourceEvidence(turnID: turn.id, quote: sentence)])
            }
        }
    }

    static func sentences(in text: String) -> [String] {
        var values: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) {
            _, range, _, _ in
            let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { values.append(value) }
        }
        if values.isEmpty {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { values = [value] }
        }
        return values
    }

    static func polished(_ value: String) -> String {
        var text = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: #"^(?:[-•*]|\d+[.)])\s*"#, with: "", options: .regularExpression)
        // A clipped sentence ending in a comma or dash ("... or should we do,") would otherwise read ",.".
        text = text.replacingOccurrences(of: #"[\s,;:\-\x{2013}\x{2014}]+$"#, with: "", options: .regularExpression)
        guard let last = text.last else { return text }
        if !".!?".contains(last) { text.append(".") }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func polishedTask(_ value: String) -> String {
        var text = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        text = text.replacingOccurrences(of: #"^(?:to|please)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        guard !text.isEmpty else { return text }
        text = text.prefix(1).uppercased() + text.dropFirst()
        return text
    }

    static func cleanedOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let cleaned = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func uniqueEvidence(_ values: [SourceEvidence]) -> [SourceEvidence] {
        var seen = Set<String>()
        return values.filter { seen.insert("\($0.turnID)\u{0}\($0.quote)").inserted }
    }

    static func nearDuplicate(_ lhs: String, _ rhs: String) -> Bool {
        let left = meaningfulTokens(lhs), right = meaningfulTokens(rhs)
        guard !left.isEmpty, !right.isEmpty else { return normalize(lhs) == normalize(rhs) }
        let intersection = left.intersection(right).count
        let union = left.union(right).count
        return Double(intersection) / Double(max(1, union)) >= 0.68
            || (min(left.count, right.count) >= 4 && (left.isSubset(of: right) || right.isSubset(of: left)))
    }

    static func sameTask(_ lhs: SuggestedTask, _ rhs: SuggestedTask, order: [String: Int] = [:]) -> Bool {
        let ownersMatch = normalize(lhs.owner ?? "") == normalize(rhs.owner ?? "")
            || lhs.owner == nil || rhs.owner == nil
        guard ownersMatch else { return false }
        if nearDuplicate(lhs.title, rhs.title) { return true }
        if sameObjectNearby(lhs, rhs, order: order) { return true }
        // Tasks that cite the same transcript turn and share their action words
        // are one commitment phrased twice, even when the titles differ.
        let shared = sharedEvidence(lhs.evidence, rhs.evidence)
        guard shared.sameTurn else { return false }
        let left = actionTokens(lhs), right = actionTokens(rhs)
        let common = left.intersection(right).count
        guard common >= 1 else { return false }
        if shared.sameQuote { return true }
        let smaller = min(left.count, right.count)
        return common >= 2 || Double(common) / Double(max(1, smaller)) >= 0.67
    }

    static let verbClasses: [String: String] = [
        "prepare": "make", "create": "make", "make": "make", "draft": "make", "write": "make", "build": "make",
        "compile": "make", "send": "send", "share": "send", "forward": "send", "email": "send", "mail": "send",
        "submit": "send", "deliver": "send", "circulate": "send", "provide": "send", "give": "send",
        "review": "review", "check": "review", "verify": "review", "look": "review"
    ]
    static let objectFiller: Set<String> = [
        "the", "a", "an", "to", "for", "of", "on", "by", "with", "and", "our", "this", "that", "your", "my", "their"
    ]

    /// Verb class and object words of a task title: "Send the presentation to the client" is
    /// ("send", {presentation, client}).
    static func verbAndObject(_ title: String) -> (verb: String, object: Set<String>) {
        var words: [String] = []
        for piece in HindiText.englishPhrase(title).split(whereSeparator: { $0.isWhitespace }) {
            let word = String(piece).lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if !word.isEmpty { words.append(word) }
        }
        guard let first = words.first else { return ("", []) }
        var verb = ""
        if let known = verbClasses[first] {
            verb = known
        } else if ActionExtractor.isVerbWord(first) {
            verb = first
        }
        let rest = verb.isEmpty ? words : Array(words.dropFirst())
        let object = Set(rest.filter { !objectFiller.contains($0) }.map(stem))
        return (verb, object)
    }

    static func deadlineKey(_ value: String) -> String {
        MinutesComposer.englishDeadline(value).lowercased().replacingOccurrences(of: "by ", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func turnsNearby(_ lhs: [SourceEvidence], _ rhs: [SourceEvidence], _ order: [String: Int]) -> Bool {
        for left in lhs {
            for right in rhs {
                if left.turnID == right.turnID { return true }
                if let a = order[left.turnID], let b = order[right.turnID], abs(a - b) <= 1 { return true }
            }
        }
        return false
    }

    /// One commitment phrased twice: the same kind of verb, one object contained in the other, compatible
    /// deadlines, and evidence in the same or adjacent turns (a request in one turn, the promise in the next).
    private static func sameObjectNearby(_ lhs: SuggestedTask, _ rhs: SuggestedTask, order: [String: Int]) -> Bool {
        let left = verbAndObject(lhs.title)
        let right = verbAndObject(rhs.title)
        guard !left.object.isEmpty, !right.object.isEmpty else { return false }
        guard left.verb.isEmpty || right.verb.isEmpty || left.verb == right.verb else { return false }
        guard left.object.isSubset(of: right.object) || right.object.isSubset(of: left.object) else { return false }
        if let a = lhs.deadlineText, let b = rhs.deadlineText, deadlineKey(a) != deadlineKey(b) { return false }
        return turnsNearby(lhs.evidence, rhs.evidence, order)
    }

    private static let decisionFiller: Set<String> = [
        "the", "a", "an", "that", "this", "be", "is", "are", "was", "were", "it", "we", "will", "to", "of", "for", "on",
        "at", "in", "by", "with", "and", "as", "held", "set", "fixed", "finalize", "finalized", "finalise", "finalised",
        "go", "going", "adopted", "engaged", "selected", "chosen", "decided", "agreed", "resolved", "approved",
        "confirmed", "date", "proceed", "use", "team", "meeting"
    ]

    static func decisionTokens(_ text: String) -> Set<String> {
        var tokens = Set<String>()
        for piece in normalize(text).split(separator: " ") {
            var word = String(piece)
            for suffix in ["st", "nd", "rd", "th"] where word.count > 2 && word.hasSuffix(suffix) {
                let digits = String(word.dropLast(2))
                if digits.allSatisfy({ $0.isNumber }) { word = digits }
            }
            if word.count > 1, !decisionFiller.contains(word) { tokens.insert(word) }
        }
        return tokens
    }

    /// Two decision texts about the same subject: they share at least two words, one of them more than a date,
    /// and the shared words cover most of the shorter text ("Launch on 20 November" and
    /// "That the launch be held on November 20th").
    private static func sameDecisionSubject(_ lhs: String, _ rhs: String) -> Bool {
        let left = decisionTokens(lhs)
        let right = decisionTokens(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        let shared = left.intersection(right)
        let content = shared.filter { token in
            !HindiText.months.contains(token) && !token.allSatisfy { $0.isNumber }
        }
        guard shared.count >= 2, !content.isEmpty else { return false }
        return Double(shared.count) / Double(min(left.count, right.count)) >= 0.6
    }

    /// Merges the model's decisions into the deterministic ones. A model decision about the same subject only
    /// contributes its evidence; the deterministic wording is kept.
    static func mergeBySubject(model: [SupportedPoint], deterministic: [SupportedPoint]) -> [SupportedPoint] {
        func same(_ lhs: SupportedPoint, _ rhs: SupportedPoint) -> Bool {
            nearDuplicate(lhs.text, rhs.text) || sameDecisionSubject(lhs.text, rhs.text)
        }
        var result: [SupportedPoint] = []
        for point in deterministic {
            if let index = result.firstIndex(where: { same($0, point) }) {
                let preferred = point.text.count > result[index].text.count ? point.text : result[index].text
                result[index] = SupportedPoint(text: preferred, evidence: uniqueEvidence(result[index].evidence + point.evidence))
            } else {
                result.append(point)
            }
        }
        for point in model {
            if let index = result.firstIndex(where: { same($0, point) }) {
                result[index] = SupportedPoint(text: result[index].text,
                                               evidence: uniqueEvidence(result[index].evidence + point.evidence))
            } else {
                result.append(point)
            }
        }
        return result
    }

    static func completeness(_ task: SuggestedTask) -> Int {
        (task.owner == nil ? 0 : 1) + (task.deadlineText == nil ? 0 : 1)
    }

    private static func actionTokens(_ task: SuggestedTask) -> Set<String> {
        let ownerTokens = stems(task.owner ?? "")
        return stems(task.title).subtracting(ownerTokens)
    }

    private static func sharedEvidence(_ lhs: [SourceEvidence], _ rhs: [SourceEvidence]) -> (sameTurn: Bool, sameQuote: Bool) {
        var sameTurn = false, sameQuote = false
        for left in lhs {
            for right in rhs where left.turnID == right.turnID {
                sameTurn = true
                let a = normalize(left.quote), b = normalize(right.quote)
                if !a.isEmpty, !b.isEmpty, a == b || a.contains(b) || b.contains(a) { sameQuote = true }
            }
        }
        return (sameTurn, sameQuote)
    }

    private static let tokenStopwords = Set(["the", "a", "an", "and", "or", "to", "of", "for", "in", "on", "at", "is", "was",
        "were", "be", "been", "that", "this", "it", "with", "as", "by", "will", "would",
        "meeting", "team", "discussed", "discussion"])

    static func meaningfulTokens(_ text: String) -> Set<String> {
        return Set(normalize(text).split(separator: " ").map(String.init).filter { $0.count > 1 && !tokenStopwords.contains($0) })
    }

    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character(String($0)) : " " }
            .reduce(into: "") { $0.append($1) }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static let emptyPhrases = ["", "okay", "ok", "yes", "no", "thanks", "thank you", "hello", "hi", "good morning"]

    static func isSubstantive(_ text: String) -> Bool {
        let normalized = normalize(text)
        return text.count >= 8 && !emptyPhrases.contains(normalized)
    }
}

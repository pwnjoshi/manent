import Foundation

extension ActionExtractor {
    // MARK: - English and mixed request forms

    enum RuleKind { case ownerAction, actionOwner, ownerObject, objectOwner, selfAction }
    struct Rule { let regex: NSRegularExpression; let kind: RuleKind }

    private static func englishRuleSpecs() -> [(String, RuleKind)] {
        let name: String = #"([\p{Lu}][\p{L}'\u2019\-]{1,24}|[\u0900-\u0963\u0966-\u097F]{2,24})"#
        let nameTwo: String = #"([\p{Lu}][\p{L}'\u2019\-]{1,24}(?:\s+[\p{Lu}][\p{L}'\u2019\-]{1,24})?|[\u0900-\u0963\u0966-\u097F]{2,24})"#
        let asks: String = #"(?i:(?:can|could|would|will)\s+you\s+(?:please\s+|kindly\s+)?)"#
        let willForms: String = #"(?i:\s+(?:needs\s+to|has\s+to|have\s+to|must|is\s+supposed\s+to|will|is\s+going\s+to|are\s+going\s+to|agreed\s+to|has\s+agreed\s+to|volunteered\s+to|offered\s+to|promised\s+to|shall)|'ll)"#
        var specs: [(String, RuleKind)] = []
        func add(_ parts: [String], _ kind: RuleKind) { specs.append((parts.joined(), kind)) }
        // "Pawan, can you prepare the agenda?" / "Pawan, please ..." / "Rahul, you'll handle ..."
        add(["^", name, ",?\\s+", asks, "(.+)$"], .ownerAction)
        add(["^", name, #",?\s+(?i:(?:please|kindly)\s+)(.+)$"#], .ownerAction)
        add(["^", name, #",?\s+(?i:you(?:'ll|\s+will|\s+need\s+to|\s+needs\s+to|\s+have\s+to|\s+must|\s+should)\s+)(.+)$"#], .ownerAction)
        add(["^", name, #",?\s+(?i:(?:i|we)\s+(?:need|want|would\s+like|'d\s+like)\s+you\s+to\s+)(.+)$"#], .ownerAction)
        // A direct instruction can ask someone to continue existing work.
        add(["^", name, #",\s+(?i:you\s+)((?:[Cc]an\s+)?[Cc]ontinue\s+.+)$"#], .ownerAction)
        // "Could you send the deck, Maya?" / "Please send the deck, Maya"
        add(["^", asks, #"(.+?),\s*"#, name, "$"], .actionOwner)
        add([#"^(?i:(?:please|kindly)\s+)(.+?),\s*"#, name, "$"], .actionOwner)
        // "Let's have Neha draft the budget"
        add([#"^(?i:let(?:'s|s|\s+us)\s+(?:have|get)\s+)"#, name, #"\s+(?i:to\s+)?(.+)$"#], .ownerAction)
        // "Assign the agenda to Pawan"
        add([#"^(?i:(?:please\s+)?(?:let's\s+|lets\s+)?assign\s+)(.+?)\s+(?i:to)\s+"#, name, "$"], .objectOwner)
        // "Pawan will be responsible for the agenda"
        add(["^", name, #"\s+(?i:(?:will\s+be|is|'ll\s+be|shall\s+be|is\s+going\s+to\s+be|to\s+be)\s+(?:responsible|in\s+charge|the\s+owner)\s+(?:for|of)\s+)(.+)$"#], .ownerObject)
        // "I'll ask Pawan to book the room" / "I need Pawan to ..." / "Ask Pawan to ..."
        add([#"^(?i:(?:i'll|i\s+will|i'm\s+going\s+to|let\s+me|we'll|we\s+will)\s+(?:ask|get|have|tell|request|remind)\s+)"#, name, #"\s+(?i:to\s+)?(.+)$"#], .ownerAction)
        add([#"^(?i:(?:i|we)\s+(?:need|want|would\s+like|'d\s+like)\s+)"#, name, #"\s+(?i:to\s+)(.+)$"#], .ownerAction)
        add([#"^(?i:(?:please\s+)?(?:ask|get|tell|remind)\s+)"#, name, #"\s+(?i:to\s+)(.+)$"#], .ownerAction)
        // "I would recommend that Neha audits the invoices" / "I suggest Rahul checks the logs"
        add([#"^(?i:(?:however|but|so|and)[,]?\s+)?(?i:(?:i|we)\s+(?:would\s+|'d\s+|will\s+)?(?:recommend|suggest|propose)\s+(?:that\s+)?)"#,
             name, #"\s+(.+)$"#], .ownerAction)
        // "Pawan to share the notes"
        add(["^", name, #"\s+(?i:to)\s+(.+)$"#], .ownerAction)
        // "Rahul will send the estimate tomorrow"
        add(["^", nameTwo, willForms, #"\s+(.+)$"#], .ownerAction)
        // "okay that works, so Rahul will take over the backend": the same after a short lead-in clause.
        add([#"^[^,]{1,40},\s+(?i:(?:so|and|then)\s+)?"#, nameTwo, willForms, #"\s+(.+)$"#], .ownerAction)
        // First person: owner only when the speaker label maps to a named person.
        add([#"^(?i:i'll|i\s+will|i'm\s+going\s+to|i\s+am\s+going\s+to|let\s+me)\s+(.+)$"#], .selfAction)
        // "Maya, send the deck by Friday"
        add(["^", name, #",\s+(.+)$"#], .ownerAction)
        // Whisper often drops the punctuation, so a promise can sit mid-sentence: "the venue part i will call the
        // caterer". Tried last, and not after a word that makes it a clause ("what I will do", "because I will be").
        add([#"(?i)^.{1,80}?[\s,](?<!\bwhat\s)(?<!\bwhen\s)(?<!\bthat\s)(?<!\bwhether\s)(?<!\bhow\s)(?<!\bwhere\s)"#,
             #"(?<!\bbecause\s)(?<!\bsince\s)(?<!\bas\s)(?<!\buntil\s)(?<!\bbefore\s)(?<!\bafter\s)(?<!\bonce\s)(?<!\bwhile\s)"#,
             #"(?:i'll|i\s+will|i'm\s+going\s+to|i\s+am\s+going\s+to)\s+(.+)$"#], .selfAction)
        return specs
    }

    static func englishRules() -> [Rule] {
        var rules: [Rule] = []
        for spec in englishRuleSpecs() {
            if let regex = RegexCache.regex(spec.0) { rules.append(Rule(regex: regex, kind: spec.1)) }
        }
        return rules
    }

    /// Assembled rule patterns that do not compile. Always empty; `RegexPatternTests` checks it.
    static var uncompilableEnglishRulePatterns: [String] {
        englishRuleSpecs().map { $0.0 }.filter { RegexCache.regex($0) == nil }
    }

    private static func captures(_ regex: NSRegularExpression, in text: String) -> [String]? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        var values: [String] = []
        for index in 0..<match.numberOfRanges {
            if let found = Range(match.range(at: index), in: text) { values.append(String(text[found])) } else { values.append("") }
        }
        return values
    }

    /// A first-person promise whose only object is one of these ("I'll do it", "I'll tell you") names no deliverable.
    private static let pronounObjects: Set<String> = Set<String>([
        "it", "that", "this", "them", "those", "these", "same", "one", "so", "you", "me", "us", "him", "her", "all"
    ])

    /// "be handling the model evaluation" -> "handle the model evaluation", for "<Name> will be <verb>ing ...".
    /// Only a known action verb (or "do" with a real object) is accepted; anything else returns nil.
    static func activeFromProgressive(_ action: String) -> String? {
        let words = action.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard words.count >= 3, words[0].lowercased() == "be" else { return nil }
        let gerund = words[1].lowercased()
        guard gerund.hasSuffix("ing"), gerund.count >= 5 else { return nil }
        let stem = String(gerund.dropLast(3))
        var candidates = [stem, stem + "e"]
        if stem.count >= 3, let last = stem.last, stem.dropLast().last == last { candidates.append(String(stem.dropLast())) }
        let base: String
        if stem == "do" {
            base = "do"
        } else if let found = candidates.first(where: { isVerbWord($0) }) {
            base = found
        } else {
            return nil
        }
        var rest = words.dropFirst(2).joined(separator: " ")
        // Spoken asides that only point back at the discussion are not part of the work.
        rest = replace(#"\s+(?:whatever|as)\s+(?:we|you)\s+(?:discussed|said|talked)\b.*$"#, in: rest)
        rest = replace(#"\b(the|a|an)\s+\1\b"#, in: rest, with: "$1")
        let objectWords = rest.split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased().trimmingCharacters(in: .punctuationCharacters) }
        guard objectWords.contains(where: { !pronounObjects.contains($0) && !$0.isEmpty }) else { return nil }
        return base + " " + rest
    }

    /// Speech recognition often writes names in lowercase mid-sentence ("so rahul will take ..."). A lowercase word
    /// that is exactly a named attendee's first name is restored so the name rules see it. A name that is also an
    /// everyday word ("Will", "Mark") is left alone.
    static func capitalizingAttendees(_ text: String, context: ExtractionContext) -> String {
        var result = text
        for person in context.participants where !isGenericSpeakerLabel(person) {
            guard let first = person.split(separator: " ").first.map(String.init), first.count >= 3,
                  first.first?.isUppercase == true else { continue }
            let lower = first.lowercased()
            guard !WordLists.nameStopwords.contains(lower), !isVerbWord(lower) else { continue }
            let pattern = #"(?<![\p{L}'])"# + NSRegularExpression.escapedPattern(for: lower) + #"(?![\p{L}'])"#
            result = replace(pattern, in: result, with: NSRegularExpression.escapedTemplate(for: first), options: [])
        }
        return result
    }

    static func extract(_ sentence: String, turn: AnalysisTurn, rules: [Rule],
                                context: ExtractionContext) -> SuggestedTask? {
        let text = capitalizingAttendees(core(sentence), context: context)
        guard !text.isEmpty else { return nil }
        let evidence = [SourceEvidence(turnID: turn.id, quote: sentence)]
        for rule in rules {
            guard let groups = captures(rule.regex, in: text), groups.count >= 3 || rule.kind == .selfAction else { continue }
            switch rule.kind {
            case .ownerAction, .actionOwner:
                let ownerRaw = rule.kind == .ownerAction ? groups[1] : groups[2]
                let rawAction = rule.kind == .ownerAction ? groups[2] : groups[1]
                var action = replace(#"(?i)^can\s+(?=continue\s)"#, in: rawAction)
                action = replace(#"(?i),\s*(?:right|okay|ok)$"#, in: action)
                let progressive = activeFromProgressive(action)
                action = progressive ?? baseFormFirstVerb(action)
                guard let owner = resolveOwner(ownerRaw, context: context), progressive != nil || startsWithVerb(action),
                      let task = makeTask(action: action, object: nil, owner: owner, evidence: evidence) else { continue }
                return task
            case .ownerObject, .objectOwner:
                let ownerRaw = rule.kind == .ownerObject ? groups[1] : groups[2]
                let object = rule.kind == .ownerObject ? groups[2] : groups[1]
                guard let owner = resolveOwner(ownerRaw, context: context),
                      let task = makeTask(action: nil, object: object, owner: owner, evidence: evidence) else { continue }
                return task
            case .selfAction:
                // A spoken tag at the end ("..., all right") is not part of the work.
                let promised = replace(#"(?i)[,\s]+(?:all\s+right|alright|okay|ok|right)$"#, in: groups[1])
                guard groups.count >= 2, startsWithVerb(promised) else { continue }
                let (rest, _) = splitDeadline(promised)
                let words = rest.split(whereSeparator: { $0.isWhitespace }).map { String($0).lowercased() }
                if words.dropFirst().allSatisfy({ pronounObjects.contains($0.trimmingCharacters(in: .punctuationCharacters)) }) { continue }
                let owner = turn.speaker.flatMap { context.speakerNames[$0] }
                guard let task = makeTask(action: promised, object: nil, owner: owner, evidence: evidence) else { continue }
                return task
            }
        }
        // A settled outcome ("tay hua, ... karenge") is a decision, not a request.
        guard !DecisionExtractor.isDecision(sentence) else { return nil }
        return hinglishTask(text, evidence: evidence, turn: turn, context: context)
    }

    private static func makeTask(action: String?, object: String?, owner: String?,
                                 evidence: [SourceEvidence]) -> SuggestedTask? {
        let source = action ?? object ?? ""
        let (withoutDeadline, deadline) = splitDeadline(source)
        var body = MeetingAnalysisReducer.polishedTask(withoutDeadline)
        if action == nil { body = body.prefix(1).lowercased() + String(body.dropFirst()) }
        body = replace(#"[,\s]+(?:please|for\s+me|for\s+us|asap|right\s+away|when\s+you\s+can)$"#, in: body)
        body = body.trimmingCharacters(in: CharacterSet.whitespaces.union(.punctuationCharacters))
        guard !body.isEmpty else { return nil }
        let title: String
        if action != nil {
            title = MeetingAnalysisReducer.polishedTask(body)
        } else {
            title = MeetingAnalysisReducer.polishedTask("Handle " + body)
        }
        guard MeetingAnalysisReducer.isSubstantive(title) else { return nil }
        return SuggestedTask(title: title, category: MeetingAnalysisReducer.category(for: title), owner: owner,
                             deadlineText: deadline, priority: nil, evidence: evidence)
    }
}

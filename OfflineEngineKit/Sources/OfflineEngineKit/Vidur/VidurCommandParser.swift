import Foundation

/// Turns English and Hinglish requests into commands. Pure text parsing, no model.
/// Questions ("what did we decide?") are never commands.
enum VidurCommandParser {
    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> VidurCommandOutcome {
        var text = VidurRx.tidy(raw)
        guard !text.isEmpty, text.count <= 300 else { return .none }
        text = stripFiller(text)
        guard !text.isEmpty else { return .none }
        if VidurRx.matches(questionStart, text) { return .none }

        if isStartRecording(text) { return .command(.startRecording) }
        if let query = completeQuery(text) { return .command(.completeAction(query: query)) }
        if let important = importantRequest(text) {
            return .command(.setImportant(query: important.query, preferLast: important.preferLast,
                                          important: important.important))
        }
        if let open = openRequest(text) { return .command(open) }
        if isSchedule(text) {
            if let draft = scheduleDraft(text, now: now, calendar: calendar) {
                return .command(.scheduleMeeting(draft))
            }
        }
        if let action = actionRequest(text, now: now, calendar: calendar) { return action }
        if let unsupported = VidurRx.captures(unsupportedVerbs, in: text) {
            return .reply(VidurCapabilities.cannot(unsupported[1].lowercased()))
        }
        return .none
    }

    // MARK: Shared patterns

    private static let questionStart = #"^(?:what|whats|what's|when|who|whom|whose|why|how|which|where|is|are|was|were|do|does|did|can i|have|has|kya|kab|kaun|kitne|kitna|kyun|kaise|kahan|tell me|show me what|give me)\b"#
    private static let unsupportedVerbs = #"^(delete|remove|erase|cancel|reschedule|postpone|move|rename|share|export|email|archive|merge|translate|print)\b"#
    private static let meetingNoun = #"\b(?:meeting|meet|call|sync|review|stand-?up|catch-?up|session|discussion|interview|demo|retro(?:spective)?|kick-?off|workshop|planning|1:1|one-on-one|huddle|brainstorm|check-?in)\b"#
    private static let actionNoun = #"\b(?:action|actions|task|tasks|to-?do|reminder)\b"#

    static func stripFiller(_ text: String) -> String {
        let pattern = #"^(?:hey|hi|hello|ok|okay|so|please|pls|kindly|vidur|can you|could you|would you|will you|can u|could u|i want to|i would like to|i'd like to|i need to|i wanna|let's|lets|let us|mujhe|zara|ek)\b[,\s]*"#
        var result = text
        for _ in 0..<4 {
            let next = VidurRx.tidy(VidurRx.replacing(pattern, in: result, with: ""))
            if next == result { break }
            result = next
        }
        return result
    }

    // MARK: Recording

    private static func isStartRecording(_ text: String) -> Bool {
        let patterns = [
            #"^(?:start|begin|launch|open)\s+(?:a\s+|an\s+|the\s+|new\s+)*(?:quick\s*)?(?:recording|record|quick\s*meet(?:ing)?)\b"#,
            #"^(?:start|begin)\s+(?:a\s+|the\s+|new\s+)*meeting\s+(?:now|right now|recording)\s*$"#,
            #"^record\b"#,
            #"^recording\s*$"#,
            #"\brecording\s+(?:shuru|chalu|start)\b"#,
            #"^quick\s*meet(?:ing)?\s*(?:start|shuru)?\s*$"#
        ]
        return patterns.contains { VidurRx.matches($0, text) }
    }

    // MARK: Complete an action

    private static func completeQuery(_ text: String) -> String? {
        let patterns = [
            #"^(?:mark|set)\s+(.+?)\s+(?:as\s+)?(?:done|complete|completed|finished)$"#,
            #"^(?:complete|finish|tick\s+off|check\s+off)\s+(.+)$"#,
            #"^close\s+(?:the\s+|my\s+)?(?:task|action|action\s+item|to-?do)\s+(.+)$"#,
            #"^(.+?)\s+(?:done\s+ho\s+gaya|ho\s+gaya|hogaya|complete\s+ho\s+gaya|ho\s+gayi|kar\s+diya|kardiya)$"#,
            #"^(.+?)\s+(?:done|complete)\s+(?:mark\s+)?(?:karo|kar\s+do|kardo)$"#
        ]
        for pattern in patterns {
            guard let captures = VidurRx.captures(pattern, in: text) else { continue }
            let cleaned = VidurRx.tidy(VidurRx.replacing(
                #"\b(?:the|my|that|this|task|tasks|action|actions|item|items|as|to-?do|ko)\b"#, in: captures[1]))
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    // MARK: Important

    private static func importantRequest(_ text: String) -> (query: String, preferLast: Bool, important: Bool)? {
        let off = [
            #"^(?:unstar|unfavou?rite|unflag)\s+(.+)$"#,
            #"^(?:mark|make|set)\s+(.+?)\s+(?:as\s+)?(?:not\s+important|unimportant)$"#,
            #"^remove\s+(.+?)\s+from\s+(?:my\s+)?(?:important|favou?rites?|starred)$"#
        ]
        let on = [
            #"^(?:star|favou?rite|flag|bookmark|pin)\s+(.+)$"#,
            #"^(?:mark|make|set)\s+(.+?)\s+(?:as\s+)?(?:important|a\s+favou?rite|favou?rite|starred|priority)$"#,
            #"^(.+?)\s+(?:ko\s+)?(?:important|favou?rite|star)\s+(?:mark\s+)?(?:karo|kar\s+do|kardo)$"#,
            #"^add\s+(.+?)\s+to\s+(?:my\s+)?(?:important|favou?rites?|starred)$"#
        ]
        for pattern in off {
            if let captures = VidurRx.captures(pattern, in: text) {
                let parsed = meetingQuery(captures[1])
                return (parsed.query, parsed.preferLast, false)
            }
        }
        for pattern in on {
            if let captures = VidurRx.captures(pattern, in: text) {
                let parsed = meetingQuery(captures[1])
                return (parsed.query, parsed.preferLast, true)
            }
        }
        return nil
    }

    /// Splits "the last design review meeting" into the words to search for and a "last" flag.
    static func meetingQuery(_ raw: String) -> (query: String, preferLast: Bool) {
        var query = raw
        let lastPattern = #"\b(?:last|latest|recent|previous|most\s+recent|pichl[ai]|pichhl[ai]|aakhri|akhri)\b"#
        let preferLast = VidurRx.matches(lastPattern, query)
        if preferLast { query = VidurRx.replacing(lastPattern, in: query) }
        query = VidurRx.replacing(
            #"\b(?:the|my|that|this|our|a|an|meeting|meetings|call|please|as|ko|wali|wala|vali|vala|one|ka|ki)\b"#, in: query)
        return (VidurRx.tidy(query), preferLast)
    }

    // MARK: Open

    private static func openRequest(_ text: String) -> VidurCommand? {
        var target: String?
        if let captures = VidurRx.captures(#"^(?:open|go\s+to|goto|take\s+me\s+to|pull\s+up|switch\s+to)\s+(.+)$"#, in: text) {
            target = captures[1]
        } else if let captures = VidurRx.captures(#"^show\s+(?:me\s+)?(.+)$"#, in: text),
                  VidurRx.matches(#"\b(?:meeting|call|minutes|notes|recording|transcript)\b"#, captures[1]) {
            target = captures[1]
        } else if let captures = VidurRx.captures(#"^(.+?)\s+(?:kholo|khol\s+do|dikhao|dikha\s+do|open\s+karo|open\s+kar\s+do)$"#, in: text) {
            target = captures[1]
        }
        guard let target else { return nil }
        let lowered = VidurRx.tidy(VidurRx.replacing(#"\b(?:the|my|page|screen|tab)\b"#, in: target.lowercased()))
        switch lowered {
        case "settings", "setting", "preferences": return .openScreen(.settings)
        case "actions", "action items", "tasks", "my tasks", "my actions", "to-dos", "todos": return .openScreen(.actions)
        case "search": return .openScreen(.search)
        case "home", "meetings", "all meetings": return .openScreen(.home)
        default: break
        }
        let parsed = meetingQuery(target)
        // "open the last meeting" has no words left but is still a clear request.
        if parsed.query.isEmpty && !parsed.preferLast && !VidurRx.matches(#"\bmeeting\b"#, target) { return nil }
        return .openMeeting(query: parsed.query, preferLast: parsed.preferLast)
    }

    // MARK: Schedule

    private static func isSchedule(_ text: String) -> Bool {
        let hasNoun = VidurRx.matches(meetingNoun, text)
        let hasCue = VidurRx.matches(#"\b(?:tomorrow|today|tonight|next|at\s+\d|\d\s*(?:am|pm)|with|kal|aaj|parso)\b"#, text)
        let isAction = VidurRx.matches(actionNoun, text)
        if VidurRx.matches(#"^(?:schedule|set\s*up|book|arrange|organi[sz]e|fix)\b"#, text) { return hasNoun || hasCue }
        if VidurRx.matches(#"^(?:plan|create|add|put|make|new)\b"#, text) { return hasNoun && !isAction }
        let hinglishVerb = #"\b(?:karo|kar\s+do|kardo|rakho|rakh\s+do|rakhdo|lagao|banao|bana\s+do)\b"#
        if VidurRx.matches(hinglishVerb, text) && !isAction { return hasNoun || VidurRx.matches(#"\bschedule\b"#, text) }
        return false
    }

    private static let genericMeetingTitles = ["meeting", "a meeting", "meet", "call", "a call", "meetings"]

    static func scheduleDraft(_ input: String, now: Date, calendar: Calendar) -> VidurScheduleDraft? {
        var text = input
        text = VidurRx.replacing(#"^(?:schedule|set\s*up|book|arrange|organi[sz]e|fix|plan|create|add|put|make|new)\b\s*(?:me\s+)?(?:up\s+)?"#, in: text, with: "")
        text = VidurRx.replacing(#"\b(?:schedule\s+)?(?:karo|kar\s+do|kardo|kijiye|rakho|rakh\s+do|rakhdo|lagao|banao|bana\s+do)\b"#, in: text)
        text = VidurRx.replacing(#"\b(?:please|pls)\b"#, in: text)

        let repeatRule = VidurWhenParser.takeRepeat(from: &text)
        let minutes = VidurWhenParser.takeDuration(from: &text)
        let when = VidurWhenParser.extract(from: &text, now: now, calendar: calendar)
        let people = takePeople(from: &text)

        text = VidurRx.replacing(#"\b(?:ke\s+saath|ke\s+liye)\b"#, in: text)
        var title = cleanTitle(text)
        if title.isEmpty || genericMeetingTitles.contains(title.lowercased()) { title = "Meeting" }

        let resolved = VidurWhenParser.resolveStart(when, now: now, calendar: calendar)
        return VidurScheduleDraft(title: title, start: resolved.date, durationMinutes: minutes ?? 30, people: people,
                                  repeatRule: repeatRule, timeAssumed: resolved.assumed)
    }

    private static func takePeople(from text: inout String) -> [String] {
        let stop = #"(?=\s+(?:about|regarding|to\s+discuss|for|on|at|by|every|daily|weekly|monthly|over|in|and\s+then)\b|$)"#
        var raw: String?
        if let captures = VidurRx.take(#"\b(?:with|w/|invite|inviting)\s+(.+?)"# + stop, from: &text) {
            raw = captures[1]
        } else if let captures = VidurRx.take(#"\b((?-i:[A-Z][\w'.-]*)(?:\s*(?:,|and|aur|&)\s*(?-i:[A-Z][\w'.-]*))*)\s+ke\s+saath\b"#, from: &text) {
            raw = captures[1]
        }
        guard let raw else { return [] }
        return splitNames(raw)
    }

    private static let nonNameReferents: Set<String> = ["me", "us", "myself", "everyone", "everybody", "them", "him", "her", "the team", "team"]

    static func splitNames(_ raw: String) -> [String] {
        let separated = VidurRx.replacing(#"\s*(?:,|&|\band\b|\baur\b|\bplus\b)\s*"#, in: raw, with: "|")
        var names: [String] = []
        for piece in separated.split(separator: "|") {
            let words = piece.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard !words.isEmpty, words.count <= 3 else { continue }
            let joined = words.joined(separator: " ")
            if nonNameReferents.contains(joined.lowercased()) { continue }
            if joined.contains(where: { $0.isNumber }) { continue }
            let capitalised = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            if !names.contains(capitalised), names.count < 8 { names.append(capitalised) }
        }
        return names
    }

    static func cleanTitle(_ raw: String) -> String {
        var title = VidurRx.tidy(raw)
        for _ in 0..<3 {
            title = VidurRx.tidy(VidurRx.replacing(#"^(?:a|an|the|one|my|our|new|for|to\s+discuss|about|regarding|on|at|by|in|with|from)\b"#, in: title, with: ""))
            title = VidurRx.tidy(VidurRx.replacing(#"\b(?:at|on|by|for|with|from|in|to|and|of)$"#, in: title, with: ""))
        }
        guard let first = title.first else { return "" }
        return String(first).uppercased() + title.dropFirst()
    }

    // MARK: Actions

    private static func actionRequest(_ input: String, now: Date, calendar: Calendar) -> VidurCommandOutcome? {
        let isRemind = VidurRx.matches(#"^remind\b"#, input)
        let isAssign = VidurRx.matches(#"^assign\b"#, input)
        let isAdd = VidurRx.matches(#"^(?:add|create|new|make|log|note|put)\b"#, input)
            && VidurRx.matches(actionNoun, input)
        let isHinglish = VidurRx.matches(#"\s(?:yaad\s+dilao|yaad\s+dila\s+do|remind\s+karo|remind\s+kar\s+do)$"#, input)
        guard isRemind || isAssign || isAdd || isHinglish else { return nil }

        var text = input
        let when = VidurWhenParser.extract(from: &text, now: now, calendar: calendar)
        text = VidurRx.tidy(text)

        var assignee: String?
        var body = ""
        if let captures = VidurRx.captures(#"^remind\s+me\b\s*(.*)$"#, in: text) {
            body = captures[1]
        } else if let captures = VidurRx.captures(#"^remind\s+(.+?)\s+(?:to|about|that)\s+(.+)$"#, in: text) {
            assignee = captures[1]
            body = captures[2]
        } else if let captures = VidurRx.captures(#"^assign\s+(.+?)\s+to\s+(.+)$"#, in: text) {
            body = captures[1]
            assignee = captures[2]
        } else if let captures = VidurRx.captures(#"^(.+?)\s+ko\s+(.+?)\s+(?:yaad\s+dilao|yaad\s+dila\s+do|remind\s+karo|remind\s+kar\s+do)$"#, in: text) {
            assignee = captures[1]
            body = captures[2]
        } else if let captures = VidurRx.captures(#"^(?:add|create|new|make|log|note|put)\s+(?:a\s+|an\s+|new\s+)*(?:action\s*items?|actions?|tasks?|to-?do|reminder)\b\s*(.*)$"#, in: text) {
            body = captures[1]
            if let forPerson = VidurRx.captures(#"^for\s+(.+?)\s*(?::|-|\bto\b)\s*(.+)$"#, in: body) {
                assignee = forPerson[1]
                body = forPerson[2]
            } else {
                body = VidurRx.replacing(#"^(?:to|that|called|named|:|-)\s*"#, in: body, with: "")
            }
        } else if let captures = VidurRx.captures(#"^(?:add|put)\s+(.+?)\s+(?:to|in|on)\s+(?:my\s+|the\s+)?(?:actions?|tasks?|to-?do(?:\s+list)?)\b.*$"#, in: text) {
            body = captures[1]
        } else {
            return nil
        }

        body = VidurRx.tidy(VidurRx.replacing(#"^(?:to|about|that)\b"#, in: VidurRx.tidy(body), with: ""))
        if assignee == nil,
           let trailing = VidurRx.captures(#"^(.+?)\s+(?:assigned\s+to|for)\s+((?-i:[A-Z][\w'.-]*(?:\s+(?-i:[A-Z][\w'.-]*))?))\s*$"#, in: body) {
            body = trailing[1]
            assignee = trailing[2]
        }
        body = stripTrailingConnector(body)
        if var name = assignee {
            name = stripTrailingConnector(VidurRx.tidy(name))
            let lowered = name.lowercased()
            if lowered == "me" || lowered == "myself" || lowered == "mujhe" || name.isEmpty {
                assignee = nil
            } else {
                assignee = name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            }
        }
        guard body.count >= 2 else {
            return .reply("What should the task say? For example: \u{201C}remind Pawan to send the deck by Friday\u{201D}.")
        }
        let title = body.prefix(1).uppercased() + body.dropFirst()
        let due = VidurWhenParser.resolveDue(when, now: now, calendar: calendar)
        return .command(.addAction(VidurActionDraft(title: title, assignee: assignee, due: due)))
    }

    private static func stripTrailingConnector(_ text: String) -> String {
        VidurRx.tidy(VidurRx.replacing(#"\b(?:by|before|due|on|until|till|at|for|to|the)$"#, in: VidurRx.tidy(text), with: ""))
    }
}

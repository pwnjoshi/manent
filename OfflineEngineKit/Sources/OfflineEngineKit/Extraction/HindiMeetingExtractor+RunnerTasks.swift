import Foundation

extension HindiMeetingExtractor.Runner {
    // MARK: Tasks

    func resolvedSpeaker(_ turn: AnalysisTurn) -> String? {
        guard let label = turn.speaker else { return nil }
        return context.speakerNames[label]
    }

    func handleTask(_ rest: [HindiToken], keys: [String], vocative: HindiToken?, isQuestion: Bool, quote: String,
                    piece: String, turn: AnalysisTurn, turnIndex: Int, pieceIndex: Int) -> Bool {
        var end = keys.count
        while end > 0, HindiMeetingExtractor.tailFillers.contains(keys[end - 1]) { end -= 1 }
        // A closing "ठीक है" (okay?) only checks the listener agreed.
        if end >= 2, keys[end - 1] == "thik", end < keys.count {
            end -= 1
            while end > 0, HindiMeetingExtractor.tailFillers.contains(keys[end - 1]) { end -= 1 }
        }
        guard end >= 2 else { return false }
        var verbAt = end - 1
        var futureLemma: String?
        var found = HindiMeetingExtractor.inflections[keys[verbAt]]
        if found == nil {
            // "तुम X समझोगी और फिर बताओगी": a future request need not end the clause, and the first one
            // names the work.
            if let index = (1..<end).first(where: { HindiMeetingExtractor.futureRequestLemma(rest[$0]) != nil }) {
                verbAt = index
                futureLemma = HindiMeetingExtractor.futureRequestLemma(rest[index])
                found = HindiMeetingExtractor.Inflection(person: .second, aux: false, stem: nil, modal: false, obligation: false)
            }
        }
        guard let inflection = found else { return false }
        var verbIndex = verbAt
        var stem = inflection.stem ?? ""
        if inflection.aux {
            guard HindiMeetingExtractor.stemKeys.contains(keys[verbAt - 1]) else { return false }
            stem = keys[verbAt - 1]
            verbIndex = verbAt - 1
        }
        var lemma = futureLemma ?? HindiMeetingExtractor.baseLemma[stem] ?? "Handle"
        var objectEnd = verbIndex
        if stem == "kar", verbIndex >= 1 {
            let before = keys[verbIndex - 1]
            if let noun = HindiMeetingExtractor.nounVerbs[before] {
                lemma = noun
                objectEnd = verbIndex - 1
            } else if HindiMeetingExtractor.englishVerbs.contains(before) {
                lemma = HindiText.capitalizeFirst(rest[verbIndex - 1].display)
                objectEnd = verbIndex - 1
            }
        }
        let head = Array(rest[0..<objectEnd])
        let headKeys = head.map { $0.key }
        let hasSecond = headKeys.contains("tum") || headKeys.contains("aap") || headKeys.contains("tumhe") || headKeys.contains("aapko")
        let hasFirst = headKeys.contains("main") || headKeys.contains("hum") || headKeys.contains("hamein")

        // Owner
        var owner: String?
        var removed = Set<Int>()
        var koOwner = false
        var recipient: String?
        // In a future request ("तुम X को समझोगी") "को" marks what to work on; the listener is the owner.
        for (index, token) in head.enumerated() where token.key == "ko" && index >= 1 && futureLemma == nil {
            let previous = head[index - 1]
            if isNameCandidate(previous), inflection.person != .first, !(lemma == "Send" && !isKnownPerson(previous)) {
                owner = ownerName(previous)
                koOwner = true
                removed.insert(index - 1)
                removed.insert(index)
            } else if (lemma == "Send" || lemma == "Provide"), !previous.isDevanagari || previous.isKnown {
                recipient = previous.display
                removed.insert(index - 1)
                removed.insert(index)
            }
        }
        if let vocative = vocative, inflection.person == .second { owner = ownerName(vocative) }
        // "सरन भी तुम ...": an attendee's name right before "you" (or "you too") without a comma.
        if owner == nil, inflection.person == .second,
           let you = headKeys.firstIndex(where: { $0 == "tum" || $0 == "aap" }) {
            var index = you - 1
            if index >= 1, headKeys[index] == "bhi" { index -= 1 }
            if index >= 0, !removed.contains(index), isNameCandidate(head[index]), isKnownPerson(head[index]) {
                owner = ownerName(head[index])
                removed.insert(index)
            }
        }
        switch inflection.person {
        case .second:
            if inflection.modal {
                guard vocative != nil || hasSecond || isQuestion else { return false }
                if hasFirst && !hasSecond && vocative == nil { return false }
            } else if inflection.obligation {
                guard owner != nil else { return false }
            } else {
                guard vocative != nil || hasSecond || koOwner else { return false }
            }
        case .third:
            if owner == nil, let first = head.first, isNameCandidate(first), isKnownPerson(first) {
                owner = ownerName(first)
                removed.insert(0)
            }
            guard owner != nil else { return false }
        case .first:
            if hasSecond && !hasFirst { return false }
            owner = resolvedSpeaker(turn)
        }

        // Deadline
        var deadline: String?
        if let found = findDeadline(head) {
            deadline = HindiText.text(of: Array(head[found.lowerBound...found.upperBound]), in: piece)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            for index in found { removed.insert(index) }
        }

        // "X के बारे में" (about X): the work is about X, so the words just before it are the object.
        if let about = headKeys.firstIndex(of: "baare"), about >= 2, headKeys[about - 1] == "ke" {
            var begin = about - 1
            while begin > 0 {
                let token = head[begin - 1]
                if removed.contains(begin - 1) || HindiMeetingExtractor.pronouns.contains(token.key)
                    || HindiMeetingExtractor.objectNoise.contains(token.key)
                    || HindiMeetingExtractor.leadFillers.contains(token.key) { break }
                begin -= 1
            }
            if begin < about - 1 {
                for index in head.indices where index < begin || index >= about - 1 { removed.insert(index) }
            }
        }

        // Object
        var object: [HindiToken] = []
        for (index, token) in head.enumerated() where !removed.contains(index) {
            if HindiMeetingExtractor.pronouns.contains(token.key) || HindiMeetingExtractor.objectNoise.contains(token.key)
                || HindiMeetingExtractor.leadFillers.contains(token.key) { continue }
            object.append(token)
        }
        guard !object.isEmpty else { return false }
        let objectKeys = Set(object.map { $0.key })
        if lemma == "Create", !objectKeys.isDisjoint(with: HindiMeetingExtractor.documentWords) { lemma = "Prepare" }
        var title = lemma + " " + article(object) + object.map { $0.display }.joined(separator: " ")
        if let recipient = recipient { title += " to the " + recipient }
        let evidence = SourceEvidence(turnID: turn.id, quote: quote)

        if inflection.person == .first {
            return mergePromise(title: title, owner: owner, deadline: deadline, evidence: evidence,
                                objectKeys: objectKeys, turn: turn, turnIndex: turnIndex, pieceIndex: pieceIndex)
        }
        drafts.append(HindiMeetingExtractor.Draft(title: title, owner: owner, deadline: deadline, evidence: [evidence], promiseEvidence: [],
                            objectKeys: objectKeys, turn: turnIndex, piece: pieceIndex, speaker: turn.speaker,
                            isRequest: true, isQuestion: quote.hasSuffix("?"), confirmed: false))
        return true
    }

    func mergePromise(title: String, owner: String?, deadline: String?, evidence: SourceEvidence,
                      objectKeys: Set<String>, turn: AnalysisTurn, turnIndex: Int, pieceIndex: Int) -> Bool {
        for index in drafts.indices.reversed() {
            let draft = drafts[index]
            guard draft.isRequest, !draft.confirmed, turnIndex - draft.turn <= 3, turnIndex > draft.turn || pieceIndex > draft.piece else { continue }
            if let requester = draft.speaker, let speaker = turn.speaker, requester == speaker { continue }
            guard !draft.objectKeys.isDisjoint(with: objectKeys) else { continue }
            drafts[index].promiseEvidence.append(evidence)
            drafts[index].confirmed = true
            if drafts[index].owner == nil { drafts[index].owner = owner }
            if drafts[index].deadline == nil { drafts[index].deadline = deadline }
            return true
        }
        var resolved = owner
        if resolved == nil {
            resolved = drafts.last(where: { turnIndex - $0.turn == 1 && $0.owner != nil })?.owner
        }
        drafts.append(HindiMeetingExtractor.Draft(title: title, owner: resolved, deadline: deadline, evidence: [evidence], promiseEvidence: [],
                            objectKeys: objectKeys, turn: turnIndex, piece: pieceIndex, speaker: turn.speaker,
                            isRequest: false, isQuestion: false, confirmed: false))
        return true
    }

    /// Index range of the first deadline phrase ("Friday तक", "कल तक", "20 November").
    func findDeadline(_ tokens: [HindiToken]) -> ClosedRange<Int>? {
        let keys = tokens.map { $0.key }
        for index in 0..<keys.count {
            let key = keys[index]
            let hasTak = index + 1 < keys.count && keys[index + 1] == "tak"
            if isDayNumber(key), index + 1 < keys.count, HindiText.months.contains(keys[index + 1]) {
                let upper = index + 2 < keys.count && keys[index + 2] == "tak" ? index + 2 : index + 1
                return index...upper
            }
            if HindiText.weekdays.contains(key) || key == "kal" || key == "parso" || key == "aaj" || key == "tomorrow" || key == "today" {
                let lower = index > 0 && (keys[index - 1] == "agle" || keys[index - 1] == "by") ? index - 1 : index
                return lower...(hasTak ? index + 1 : index)
            }
            if (key == "agle" || key == "agli" || key == "is"), index + 1 < keys.count, keys[index + 1] == "hafte" {
                return index...(index + 2 < keys.count && keys[index + 2] == "tak" ? index + 2 : index + 1)
            }
        }
        return nil
    }

    func finishTasks() {
        for draft in drafts {
            var evidence = draft.evidence
            if ActionExtractor.isCancelled(turns: turns, pieces: pieces, turnIndex: draft.turn, sentenceIndex: draft.piece) {
                continue
            }
            if draft.isRequest {
                let outcome = ActionExtractor.replies(turns: turns, pieces: pieces, turnIndex: draft.turn,
                                                      sentenceIndex: draft.piece, requestIsQuestion: draft.isQuestion)
                if outcome.refused { continue }
                if let accepted = outcome.acceptance { evidence.append(accepted) }
            }
            evidence.append(contentsOf: draft.promiseEvidence)
            var seen = Set<String>()
            var unique: [SourceEvidence] = []
            for item in evidence where seen.insert(item.turnID + "\u{0}" + item.quote).inserted { unique.append(item) }
            let task = SuggestedTask(title: draft.title, category: MeetingAnalysisReducer.category(for: draft.title),
                                     owner: draft.owner, deadlineText: draft.deadline, priority: nil, evidence: unique)
            analysis.tasks.append(HindiKeyedTask(turn: draft.turn, piece: draft.piece, task: task))
        }
    }
}

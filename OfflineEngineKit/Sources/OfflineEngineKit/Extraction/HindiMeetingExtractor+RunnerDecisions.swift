import Foundation

extension HindiMeetingExtractor.Runner {
    // MARK: Decisions

    func isDayNumber(_ key: String) -> Bool {
        var digits = key
        for suffix in ["st", "nd", "rd", "th"] where digits.hasSuffix(suffix) { digits = String(digits.dropLast(2)) }
        guard let value = Int(digits) else { return false }
        return value >= 1 && value <= 31
    }

    func article(_ tokens: [HindiToken]) -> String {
        guard let first = tokens.first else { return "" }
        let known = tokens.allSatisfy { !$0.isDevanagari || $0.isKnown }
        if !known || HindiMeetingExtractor.determiners.contains(first.key) { return "" }
        if let character = first.key.first, character.isNumber { return "" }
        return "the "
    }

    /// Builds an English decision or proposal text, for example "Launch on 20 November".
    func phrase(_ tokens: [HindiToken], forFinal: Bool) -> (text: String, detail: String?)? {
        let words = tokens.filter { !HindiMeetingExtractor.phraseNoise.contains($0.key) }
        var date: String?
        var rest: [HindiToken] = []
        var index = 0
        while index < words.count {
            if index + 1 < words.count, isDayNumber(words[index].key), HindiText.months.contains(words[index + 1].key) {
                date = words[index].key + " " + HindiText.capitalizeFirst(words[index + 1].key)
                index += 2
                continue
            }
            if HindiText.weekdays.contains(words[index].key), date == nil {
                date = HindiText.capitalizeFirst(words[index].key)
                index += 1
                continue
            }
            rest.append(words[index])
            index += 1
        }
        let text = rest.map { $0.display }.joined(separator: " ")
        if rest.isEmpty {
            guard let date = date else { return nil }
            return ("Finalize " + date, date)
        }
        if let date = date {
            let last = rest[rest.count - 1].key
            if last == "date" || last == "deadline" { return (HindiText.capitalizeFirst(text) + " set to " + date, date) }
            return (HindiText.capitalizeFirst(text) + " on " + date, date)
        }
        if forFinal { return ("Finalize " + article(rest) + text, nil) }
        return (HindiText.capitalizeFirst(text), nil)
    }

    func addDecision(text: String, detail: String?, proposed: Bool, evidence: [SourceEvidence], turnIndex: Int) {
        for (index, existing) in analysis.decisions.enumerated() where existing.text.lowercased() == text.lowercased() {
            analysis.decisions[index].evidence.append(contentsOf: evidence)
            analysis.decisions[index].proposed = existing.proposed || proposed
            analysis.decisions[index].turnIndex = turnIndex
            lastDecisionIndex = index
            return
        }
        analysis.decisions.append(HindiDecision(text: text, evidence: evidence, proposed: proposed,
                                                detail: detail, turnIndex: turnIndex))
        lastDecisionIndex = analysis.decisions.count - 1
    }

    func recentProposal(_ evidence: [SourceEvidence], turnIndex: Int, text: String, detail: String?) -> (Bool, [SourceEvidence]) {
        guard let proposal = lastProposal, turnIndex - proposal.turnIndex <= 3,
              proposal.text.lowercased() == text.lowercased() || (detail != nil && proposal.detail == detail) else {
            return (false, evidence)
        }
        return (true, [proposal.evidence] + evidence)
    }

    private static let decisionVerbs: Set<String> = ["karte", "karenge", "lete", "rakhte", "kar"]

    private static let decisionTrigger: Set<String> = ["final", "tay", "decide", "decided"]

    private static let decisionTail: Set<String> = ["hai", "hain", "ho", "gaya", "gayi", "hua", "karte", "kar", "dete", "lete",
        "kiya", "diya", "liya", "hi", "bhi", "to", "chuke"]

    func handleDecision(_ rest: [HindiToken], keys: [String], chalo: Bool, evidence: SourceEvidence,
                        turnIndex: Int) -> Bool {
        // "let's go with X"
        if let go = keys.firstIndex(of: "go"), go + 2 < keys.count, keys[go + 1] == "with",
           DecisionExtractor.isDecision(evidence.quote)
            || (go > 0 && keys[go - 1] == "lets" && !evidence.quote.hasSuffix("?")
                && Set(keys).isDisjoint(with: ["agar", "if", "nahi", "not", "should", "kya"])) {
            let object = Array(rest[(go + 2)...]).filter { !HindiMeetingExtractor.phraseNoise.contains($0.key) || $0.key == "the" }
            guard !object.isEmpty else { return false }
            let words = object.map { $0.display }.joined(separator: " ")
            let text = "Go with " + article(object) + words
            addDecision(text: text, detail: nil, proposed: false, evidence: [evidence], turnIndex: turnIndex)
            return true
        }
        // "X ke saath chalte hain"
        if let saath = keys.firstIndex(of: "saath"), saath >= 2, keys[saath - 1] == "ke", keys.contains("chalte") {
            let object = Array(rest[0..<(saath - 1)]).filter { !HindiMeetingExtractor.phraseNoise.contains($0.key) }
            if !object.isEmpty {
                let text = "Go with " + article(object) + object.map { $0.display }.joined(separator: " ")
                addDecision(text: text, detail: nil, proposed: false, evidence: [evidence], turnIndex: turnIndex)
                return true
            }
        }
        // "... final hai / final karte hain / tay hua"
        for index in 0..<keys.count where Self.decisionTrigger.contains(keys[index]) {
            if keys.contains("nahi") || keys.contains("agar") { return false }
            var tail = Array(keys[(index + 1)...])
            if let comma = rest[index...].firstIndex(where: { $0.commaAfter }), comma > index {
                tail = Array(keys[(index + 1)...comma])
            }
            // "Stripe final hai kyunki price kam hai": the reason clause is not part of the decision.
            if let reason = tail.firstIndex(where: { $0 == "kyonki" || $0 == "because" || $0 == "isliye" }) {
                tail = Array(tail[..<reason])
            }
            let isFinal = keys[index] == "final"
            if isFinal {
                guard tail.allSatisfy({ Self.decisionTail.contains($0) }) else { continue }
            } else {
                guard let first = tail.first, ["hua", "ho", "kiya", "kar", "hui"].contains(first) else { continue }
            }
            var before = Array(rest[0..<index])
            if !isFinal, let ki = keys.firstIndex(of: "ki"), ki > index { before = Array(rest[(ki + 1)...]) }
            return applyDecision(before, evidence: evidence, turnIndex: turnIndex)
        }
        // "chalo X karte hain" settles a choice only when it names a date or stresses it.
        if chalo, let last = keys.last, ["hain", "hai"].contains(last) || last == "karenge" {
            let hasDate = zip(keys, keys.dropFirst()).contains { isDayNumber($0.0) && HindiText.months.contains($0.1) }
            if hasDate || keys.contains("hi") {
                let before = rest.filter { !Self.decisionVerbs.contains($0.key) }
                if let result = phrase(before, forFinal: true) {
                    addDecision(text: result.text, detail: result.detail, proposed: false, evidence: [evidence],
                                turnIndex: turnIndex)
                    return true
                }
            }
        }
        // "20 November सही रहेगा" confirming the previous proposal
        let confirms = (keys.contains("sahi") || keys.contains("thik") || keys.contains("accha")) && keys.contains("rahega")
        if confirms, let proposal = lastProposal, turnIndex - proposal.turnIndex <= 1 {
            let content = keys.filter { !HindiMeetingExtractor.phraseNoise.contains($0) }
            let overlaps = content.contains(where: { proposal.keys.contains($0) })
            if overlaps || content.isEmpty {
                addDecision(text: proposal.text, detail: proposal.detail, proposed: true,
                            evidence: [proposal.evidence, evidence], turnIndex: turnIndex)
                return true
            }
        }
        return false
    }

    func applyDecision(_ before: [HindiToken], evidence: SourceEvidence, turnIndex: Int) -> Bool {
        let content = before.filter { !HindiMeetingExtractor.phraseNoise.contains($0.key) }
        if content.isEmpty {
            // A bare "yah final hai" settles the latest proposal or decision.
            if let index = lastDecisionIndex, turnIndex - analysis.decisions[index].turnIndex <= 3,
               lastProposal == nil || analysis.decisions[index].turnIndex >= lastProposal!.turnIndex {
                analysis.decisions[index].evidence.append(evidence)
                analysis.decisions[index].turnIndex = turnIndex
                return true
            }
            if let proposal = lastProposal, turnIndex - proposal.turnIndex <= 3 {
                addDecision(text: proposal.text, detail: proposal.detail, proposed: true,
                            evidence: [proposal.evidence, evidence], turnIndex: turnIndex)
                return true
            }
            return false
        }
        guard let result = phrase(before, forFinal: true) else { return false }
        let merged = recentProposal([evidence], turnIndex: turnIndex, text: result.text, detail: result.detail)
        addDecision(text: result.text, detail: result.detail, proposed: merged.0, evidence: merged.1, turnIndex: turnIndex)
        return true
    }

    func handleProposal(_ rest: [HindiToken], keys: [String], evidence: SourceEvidence, turnIndex: Int) -> Bool {
        guard let chahiye = keys.firstIndex(of: "chahiye"), chahiye > 0 else { return false }
        var before = Array(rest[0..<chahiye])
        if let lagta = before.firstIndex(where: { $0.key == "lagta" }) {
            var cut = lagta + 1
            while cut < before.count, ["hai", "ki"].contains(before[cut].key) { cut += 1 }
            before = Array(before[cut...])
        }
        guard let result = phrase(before, forFinal: false) else { return false }
        let proposalKeys = Set(before.map { $0.key }.filter { !HindiMeetingExtractor.phraseNoise.contains($0) })
        lastProposal = HindiMeetingExtractor.Proposal(text: result.text, detail: result.detail, evidence: evidence,
                                turnIndex: turnIndex, keys: proposalKeys)
        return true
    }

    private static let lowWords: [String] = ["kam", "sasta", "cheap", "cheaper", "low"]

    private static let priceWords: [String] = ["price", "cost", "rate"]

    private static let opinionSkipWords: Set<String> = ["mere", "hisaab", "khayal", "se", "lagta", "hai", "ki", "ye", "wo", "bahut", "kaafi",
        "bhi", "hi", "wala", "to", "yah", "mujhe"]

    func handleOpinion(_ rest: [HindiToken], keys: [String], evidence: SourceEvidence) -> Bool {
        guard let good = keys.firstIndex(of: "accha"), good > 0 else { return false }
        let subject = rest[0..<good].filter { !Self.opinionSkipWords.contains($0.key) }
        guard !subject.isEmpty, subject.count <= 4 else { return false }
        var reason: String?
        if let price = Self.priceWords.first(where: { keys.contains($0) }), Self.lowWords.contains(where: { keys.contains($0) }) {
            reason = "lower " + price
        }
        let text = subject.map { $0.display }.joined(separator: " ")
        analysis.opinions.append(HindiOpinion(subject: HindiText.capitalizeFirst(text), reason: reason, evidence: evidence))
        return true
    }
}

import Foundation

extension HindiMeetingExtractor {
    // MARK: - Runner

    struct LeadScan {
        var start: Int
        var vocative: HindiToken?
        var chalo: Bool
    }

    struct Proposal {
        var text: String
        var detail: String?
        var evidence: SourceEvidence
        var turnIndex: Int
        var keys: Set<String>
    }

    struct Draft {
        var title: String
        var owner: String?
        var deadline: String?
        var evidence: [SourceEvidence]
        var promiseEvidence: [SourceEvidence]
        var objectKeys: Set<String>
        var turn: Int
        var piece: Int
        var speaker: String?
        var isRequest: Bool
        var isQuestion: Bool
        var confirmed: Bool
    }

    final class Runner {
        let turns: [AnalysisTurn]
        let context: ExtractionContext
        var analysis = HindiAnalysis()
        var drafts: [Draft] = []
        var lastProposal: Proposal?
        var lastDecisionIndex: Int?
        var lastOpenIndex: Int?
        var observed: [String] = []
        var pieces: [[String]] = []

        init(turns: [AnalysisTurn], context: ExtractionContext) {
            self.turns = turns
            self.context = context
        }

        func run() -> HindiAnalysis {
            pieces = ActionExtractor.sentencePieces(turns)
            prescan()
            for (turnIndex, turn) in turns.enumerated() {
                for (pieceIndex, piece) in pieces[turnIndex].enumerated() {
                    let devanagari = HindiText.containsDevanagari(piece)
                    if !devanagari { addEnglishTopics(piece, turn: turn) }
                    // Devanagari and romanized Hindi share one grammar (the lexicon folds Devanagari
                    // onto the same keys). Plain English is left to the English rules.
                    guard devanagari || HindiText.looksRomanizedHindi(piece) else { continue }
                    if devanagari { analysis.hasDevanagari = true }
                    var claimed = false
                    for clause in HindiText.clauses(of: HindiText.tokenize(piece)) {
                        if processClause(clause, piece: piece, turnIndex: turnIndex, pieceIndex: pieceIndex, turn: turn) {
                            claimed = true
                        }
                    }
                    if claimed { analysis.claimedKeys.insert(HindiText.claimKey(piece)) }
                }
            }
            finishTasks()
            return analysis
        }

        // MARK: Names

        func prescan() {
            for piece in pieces.flatMap({ $0 }) where HindiText.looksHindi(piece) {
                let scan = scanLead(HindiText.tokenize(piece))
                if let vocative = scan.vocative { observed.append(vocative.raw) }
            }
        }

        func isNameCandidate(_ token: HindiToken) -> Bool {
            if token.isDevanagari { return !token.isKnown && token.raw.count >= 2 }
            guard let first = token.raw.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) else { return false }
            return ActionExtractor.resolveOwner(token.raw, context: context) != nil
        }

        func isKnownPerson(_ token: HindiToken) -> Bool {
            let people = context.participants
            if HindiText.matchParticipant(token.raw, participants: people) != nil { return true }
            for name in observed where HindiText.namesMatch(name, token.raw) { return true }
            return false
        }

        func ownerName(_ token: HindiToken) -> String {
            let people = context.participants.filter { !$0.lowercased().hasPrefix("speaker") }
            if let match = HindiText.matchParticipant(token.raw, participants: people) { return match }
            return HindiText.displayName(token.raw)
        }

        func scanLead(_ tokens: [HindiToken]) -> LeadScan {
            var scan = LeadScan(start: 0, vocative: nil, chalo: false)
            var guardCount = 0
            while scan.start < tokens.count, guardCount < 8 {
                guardCount += 1
                let token = tokens[scan.start]
                if token.key == "chalo" { scan.chalo = true; scan.start += 1; continue }
                if token.key == "thik", scan.start + 1 < tokens.count, tokens[scan.start + 1].key == "hai" {
                    scan.start += 2
                    continue
                }
                if HindiMeetingExtractor.leadFillers.contains(token.key) { scan.start += 1; continue }
                if scan.vocative == nil, isNameCandidate(token) {
                    var isVocative = token.commaAfter
                    if !isVocative, scan.start + 1 < tokens.count {
                        let next = tokens[scan.start + 1].key
                        isVocative = next == "kya" || next == "tum" || next == "aap" || next == "please" || next == "plz"
                    }
                    if isVocative { scan.vocative = token; scan.start += 1; continue }
                }
                break
            }
            return scan
        }

        // MARK: Clause

        private static let questionWords: Set<String> = ["kya", "kaun", "kab", "kyun", "kaise", "kahan", "kitna"]

        func processClause(_ tokens: [HindiToken], piece: String, turnIndex: Int, pieceIndex: Int,
                           turn: AnalysisTurn) -> Bool {
            let scan = scanLead(tokens)
            guard scan.start < tokens.count else { return false }
            let rest = Array(tokens[scan.start...])
            let keys = rest.map { $0.key }
            let quote = HindiText.text(of: tokens, in: piece)
            let evidence = SourceEvidence(turnID: turn.id, quote: quote)
            let isQuestion = quote.contains("?") || keys.contains(where: { Self.questionWords.contains($0) })

            if !isQuestion {
                if handleAgenda(rest, keys: keys, evidence: evidence) { return true }
                if handleOpen(rest, keys: keys, evidence: evidence, turnIndex: turnIndex) { return true }
                if handleDecision(rest, keys: keys, chalo: scan.chalo, evidence: evidence, turnIndex: turnIndex) { return true }
                if handleProposal(rest, keys: keys, evidence: evidence, turnIndex: turnIndex) { return true }
                if handleOpinion(rest, keys: keys, evidence: evidence) { return true }
            }
            return handleTask(rest, keys: keys, vocative: scan.vocative, isQuestion: isQuestion, quote: quote,
                              piece: piece, turn: turn, turnIndex: turnIndex, pieceIndex: pieceIndex)
        }

        // MARK: Topics

        func addTopic(_ title: String, evidence: SourceEvidence) {
            let words = Set(title.lowercased().split(separator: " ").map(String.init))
            for (index, existing) in analysis.topics.enumerated() {
                let known = Set(existing.title.lowercased().split(separator: " ").map(String.init))
                if words.isSubset(of: known) { return }
                if known.isSubset(of: words) {
                    analysis.topics[index] = HindiTopic(title: title, evidence: evidence)
                    return
                }
            }
            analysis.topics.append(HindiTopic(title: title, evidence: evidence))
        }

        private static let topicNoise: Set<String> = ["ka", "ki", "ke", "par", "pe", "mein", "ko", "se", "the", "wala", "ek", "hamara",
            "hum", "hamein", "aaj", "bhi", "hi", "ya", "baare", "is", "us", "yah", "wo"]

        func topicTitle(_ tokens: [HindiToken]) -> String? {
            var words: [String] = []
            for token in tokens where !Self.topicNoise.contains(token.key) { words.append(token.display) }
            guard !words.isEmpty, words.count <= 4 else { return nil }
            return HindiText.capitalizeFirst(words.joined(separator: " "))
        }

        func splitTopics(_ tokens: [HindiToken]) -> [[HindiToken]] {
            var groups: [[HindiToken]] = []
            var current: [HindiToken] = []
            for token in tokens {
                if token.key == "aur" || token.key == "and" {
                    if !current.isEmpty { groups.append(current) }
                    current = []
                    continue
                }
                current.append(token)
                if token.commaAfter { groups.append(current); current = [] }
            }
            if !current.isEmpty { groups.append(current) }
            return groups
        }

        private static let possessiveMarkers: Set<String> = ["ki", "ke", "ka", "par", "pe"]

        func handleAgenda(_ rest: [HindiToken], keys: [String], evidence: SourceEvidence) -> Bool {
            var groups: [[HindiToken]] = []
            var statement = false
            if let par = keys.firstIndex(where: { $0 == "par" || $0 == "pe" }), keys.contains("baat") {
                var begin = 0
                var sawLead = false
                for index in 0..<par where keys[index] == "aaj" || keys[index] == "hamein" || keys[index] == "hum" {
                    begin = index + 1
                    sawLead = true
                }
                if sawLead, par > begin {
                    groups = splitTopics(Array(rest[begin..<par]))
                    statement = true
                }
            }
            if groups.isEmpty, let agenda = keys.firstIndex(of: "agenda"), agenda + 2 < keys.count,
               keys[agenda + 1] == "hai" {
                groups = splitTopics(Array(rest[(agenda + 2)...]))
                statement = true
            }
            if groups.isEmpty, keys.first == "pehle" || keys.first == "ab", keys.contains("baat") {
                if let marker = keys.indices.first(where: { $0 > 1 && Self.possessiveMarkers.contains(keys[$0]) }) {
                    groups = [Array(rest[1..<marker])]
                }
            }
            guard !groups.isEmpty else { return false }
            var found = false
            for group in groups {
                guard let title = topicTitle(group) else { continue }
                addTopic(title, evidence: evidence)
                if statement { analysis.statementTopics.append(title) }
                found = true
            }
            return found
        }

        private static let bannedTopicWords: Set<String> = ["it", "this", "that", "them", "tomorrow", "later", "today", "next", "again", "more", "now"]

        func addEnglishTopics(_ piece: String, turn: AnalysisTurn) {
            let patterns: [String] = [
                #"(?i)\b(?:we(?:'ll|\s+will|\s+are\s+going\s+to|\s+need\s+to|\s+should|\s+shall)|let(?:'s|s|\s+us))\s+(?:discuss|talk\s+about|cover|go\s+over)\s+(.+?)[.!?]*$"#,
                #"(?i)\b(?:the\s+)?agenda\s+(?:for\s+today\s+)?(?:is|includes)\s*:?\s+(.+?)[.!?]*$"#,
                #"(?i)\bon\s+the\s+agenda\s+(?:is|are)\s*:?\s+(.+?)[.!?]*$"#
            ]
            let matchText = piece.replacingOccurrences(of: "\u{2019}", with: "'")
            for pattern in patterns {
                guard let regex = RegexCache.regex(pattern) else { continue }
                let range = NSRange(matchText.startIndex..<matchText.endIndex, in: matchText)
                guard let match = regex.firstMatch(in: matchText, options: [], range: range), match.numberOfRanges > 1,
                      let found = Range(match.range(at: 1), in: matchText) else { continue }
                let list = String(matchText[found]).replacingOccurrences(of: " and ", with: ",")
                for part in list.split(separator: ",") {
                    var words = part.split(separator: " ").map(String.init)
                    if words.first?.lowercased() == "the" { words.removeFirst() }
                    guard !words.isEmpty, words.count <= 3,
                          !words.contains(where: { Self.bannedTopicWords.contains($0.lowercased()) }) else { continue }
                    addTopic(HindiText.capitalizeFirst(words.joined(separator: " ")),
                             evidence: SourceEvidence(turnID: turn.id, quote: piece))
                }
                return
            }
        }

        // MARK: Open issues

        func subjectTitle(_ tokens: [HindiToken]) -> String? {
var words: [String] = []
            for token in tokens where !HindiMeetingExtractor.subjectNoise.contains(token.key) {
                words.append(token.key == "aur" ? "and" : token.display)
            }
            guard !words.isEmpty else { return nil }
            if words.count > 4 { words = Array(words.prefix(4)) }
            return HindiText.capitalizeFirst(words.joined(separator: " "))
        }

        func qualifier(for tokens: [HindiToken], turnIndex: Int) -> String? {
            guard turnIndex > 0, let last = tokens.last(where: { ($0.isKnown || !$0.isDevanagari) && !HindiMeetingExtractor.subjectNoise.contains($0.key) }) else { return nil }
            var previous: [HindiToken] = []
            for piece in pieces[turnIndex - 1] { previous.append(contentsOf: HindiText.tokenize(piece)) }
            let previousKeys = previous.map { $0.key }
            guard previousKeys.contains(last.key) else { return nil }
            for index in 1..<max(1, previous.count - 1) where previousKeys[index] == "ke" && previousKeys[index + 1] == "liye" {
                let candidate = previous[index - 1]
                if candidate.key != last.key, !candidate.isDevanagari || candidate.isKnown { return candidate.display }
            }
            return nil
        }

        private static let decideWords: Set<String> = ["decide", "decided", "tay", "final", "faisla"]

        func handleOpen(_ rest: [HindiToken], keys: [String], evidence: SourceEvidence, turnIndex: Int) -> Bool {
            var marker: Int?
            var pending = false
            for index in 0..<keys.count {
                if Self.decideWords.contains(keys[index]), index + 1 < keys.count, keys[index + 1] == "nahi" { marker = index; break }
                if keys[index] == "pata", index + 1 < keys.count, keys[index + 1] == "nahi" { marker = index; break }
                if keys[index] == "pending" { marker = index; pending = true; break }
            }
            let deferral = (keys.contains("agli") || keys.contains("agle")) && keys.contains("meeting") && keys.contains("baat")
            guard marker != nil || deferral else { return false }
            var subjectTokens: [HindiToken] = []
            if let marker = marker {
                subjectTokens = Array(rest[0..<marker])
            } else if let par = keys.firstIndex(where: { $0 == "par" || $0 == "pe" }) {
                subjectTokens = Array(rest[0..<par])
            }
            guard let subject = subjectTitle(subjectTokens) else {
                if let index = lastOpenIndex, turnIndex - analysis.openIssues[index].turnIndex <= 2 {
                    analysis.openIssues[index].evidence.append(evidence)
                    if deferral { analysis.openIssues[index].nextMeeting = true }
                }
                return true
            }
            var title = subject
            let parts = subject.split(separator: " ")
            if parts.count == 1, let extra = qualifier(for: subjectTokens, turnIndex: turnIndex) {
                title = HindiText.capitalizeFirst(extra) + " " + HindiText.lowercaseFirst(subject)
            }
            let undecided = marker != nil && !pending
            let wanted = Set(title.lowercased().split(separator: " ").map(String.init))
            for (index, issue) in analysis.openIssues.enumerated() {
                let have = Set(issue.subject.lowercased().split(separator: " ").map(String.init))
                if have == wanted {
                    analysis.openIssues[index].evidence.append(evidence)
                    if deferral { analysis.openIssues[index].nextMeeting = true }
                    lastOpenIndex = index
                    return true
                }
            }
            analysis.openIssues.append(HindiOpenIssue(subject: title, pending: pending, nextMeeting: deferral,
                undecided: undecided, evidence: [evidence], turnIndex: turnIndex))
            lastOpenIndex = analysis.openIssues.count - 1
            addTopic(subject, evidence: evidence)
            return true
        }
    }
}

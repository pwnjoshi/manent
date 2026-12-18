import Foundation
import OfflineEngineKit

/// Picks the meeting snippets Vidur's model sees for a question, matching across Hindi and English spellings.
public enum VidurGroundedRetriever {
    public static let maximumTurnCharacters = 420
    public static let defaultLimit = 28

    private static let devanagariStopWords: Set<String> = [
        "\u{0939}\u{0948}", "\u{0939}\u{0948}\u{0902}", "\u{0925}\u{093E}", "\u{0925}\u{0940}", "\u{0925}\u{0947}",
        "\u{0915}\u{093E}", "\u{0915}\u{0940}", "\u{0915}\u{0947}", "\u{0915}\u{094B}", "\u{092E}\u{0947}\u{0902}",
        "\u{0938}\u{0947}", "\u{092A}\u{0930}", "\u{0928}\u{0947}", "\u{0914}\u{0930}", "\u{092F}\u{093E}",
        "\u{0924}\u{094B}", "\u{092D}\u{0940}", "\u{0915}\u{094D}\u{092F}\u{093E}", "\u{0915}\u{092C}",
        "\u{0915}\u{094C}\u{0928}", "\u{0915}\u{093F}\u{0938}\u{0928}\u{0947}", "\u{092F}\u{0939}", "\u{0935}\u{0939}",
        "\u{0907}\u{0938}", "\u{0909}\u{0938}", "\u{0915}\u{093F}", "\u{0939}\u{092E}", "\u{0906}\u{092A}",
        "\u{092E}\u{0948}\u{0902}", "\u{0928}\u{0939}\u{0940}\u{0902}", "\u{0932}\u{093F}\u{090F}", "\u{0917}\u{092F}\u{093E}",
        "\u{0917}\u{0908}", "\u{0915}\u{0930}", "\u{0915}\u{0930}\u{0928}\u{093E}", "\u{0939}\u{0941}\u{0906}",
        "\u{0939}\u{0941}\u{0908}", "\u{0939}\u{094B}", "\u{0939}\u{094B}\u{0917}\u{093E}", "\u{0939}\u{094B}\u{0917}\u{0940}",
        "\u{0915}\u{094D}\u{092F}\u{094B}\u{0902}", "\u{0915}\u{0948}\u{0938}\u{0947}", "\u{0915}\u{0939}\u{093E}\u{0901}",
        "\u{0915}\u{0939}\u{093E}\u{0902}", "\u{092C}\u{093E}\u{0930}\u{0947}", "\u{0905}\u{092D}\u{0940}"
    ]

    // MARK: Synonyms

    /// Words that mean the same thing in a question, and the minutes item kinds they point to.
    private struct SynonymGroup {
        let words: [String]
        let kinds: Set<VidurContextSnippet.Kind>
    }

    private static let synonymGroups: [SynonymGroup] = [
        SynonymGroup(words: ["task", "action", "todo", "kaam", "\u{0915}\u{093E}\u{092E}", "\u{0915}\u{093E}\u{0930}\u{094D}\u{092F}",
                             "assign", "owner", "responsible", "deliverable", "zimmedari", "\u{091C}\u{093F}\u{092E}\u{094D}\u{092E}\u{0947}\u{0926}\u{093E}\u{0930}\u{0940}",
                             "followup", "commit", "karega", "karegi"], kinds: [.action]),
        SynonymGroup(words: ["decision", "decide", "decided", "faisla", "faisle", "\u{092B}\u{0948}\u{0938}\u{0932}\u{093E}",
                             "\u{092B}\u{0948}\u{0938}\u{0932}\u{0947}", "\u{0928}\u{093F}\u{0930}\u{094D}\u{0923}\u{092F}", "nirnay",
                             "tay", "\u{0924}\u{092F}", "final", "finalize", "finalized", "approved", "approve", "agreed"], kinds: [.decision]),
        SynonymGroup(words: ["deadline", "due", "tak", "\u{0924}\u{0915}", "tarikh", "\u{0924}\u{093E}\u{0930}\u{0940}\u{0916}",
                             "samay", "samaysima", "\u{0938}\u{092E}\u{092F}\u{0938}\u{0940}\u{092E}\u{093E}"], kinds: [.action, .decision]),
        SynonymGroup(words: ["attendee", "attended", "present", "absent", "participant", "hazir", "haazir",
                             "\u{0909}\u{092A}\u{0938}\u{094D}\u{0925}\u{093F}\u{0924}", "\u{0905}\u{0928}\u{0941}\u{092A}\u{0938}\u{094D}\u{0925}\u{093F}\u{0924}"], kinds: [.attendance]),
        SynonymGroup(words: ["issue", "unresolved", "open", "pending", "problem", "risk", "concern", "blocker", "samasya",
                             "\u{0938}\u{092E}\u{0938}\u{094D}\u{092F}\u{093E}", "baaki", "\u{092C}\u{093E}\u{0915}\u{0940}"], kinds: [.openIssue]),
        SynonymGroup(words: ["summary", "discussed", "discussion", "agenda", "topic", "saransh", "\u{0938}\u{093E}\u{0930}\u{093E}\u{0902}\u{0936}",
                             "\u{091A}\u{0930}\u{094D}\u{091A}\u{093E}", "charcha", "overview", "recap"], kinds: [.summary, .discussion, .agenda])
    ]

    private static let synonymTokenSets: [(tokens: Set<String>, group: SynonymGroup)] = synonymGroups.map { group in
        (Set(group.words.flatMap { VidurGroundedRetriever.terms($0) }), group)
    }

    // MARK: Tokens and keys

    /// Latin and Devanagari content words (stop words removed, Latin stemmed).
    static func terms(_ text: String) -> [String] {
        VidurTokenizer.tokens(text).filter { !devanagariStopWords.contains($0) }
    }

    /// Known people's name tokens and their spelling skeletons, so a name matches in either script.
    struct NameIndex {
        let skeletons: Set<String>
        let exact: Set<String>

        init(names: [String]) {
            var skeletons = Set<String>()
            var exact = Set<String>()
            for name in names {
                for token in name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
                where token.count >= 2 {
                    exact.insert(token)
                    let skeleton = VidurTransliteration.skeleton(token)
                    if !skeleton.isEmpty { skeletons.insert(skeleton) }
                }
            }
            self.skeletons = skeletons
            self.exact = exact
        }

        func key(for token: String, skeleton: String) -> String? {
            guard skeletons.contains(skeleton) else { return nil }
            if skeleton.count >= 2 || exact.contains(token) { return "nm:" + skeleton }
            if VidurTransliteration.isDevanagari(token), token.unicodeScalars.count >= 3 { return "nm:" + skeleton }
            return nil
        }
    }

    static func keys(_ text: String, names: NameIndex) -> [String] {
        var output: [String] = []
        for token in terms(text) {
            output.append(token)
            let skeleton = VidurTransliteration.skeleton(token)
            guard !skeleton.isEmpty else { continue }
            if skeleton.count >= 3 { output.append("sk:" + skeleton) }
            if let name = names.key(for: token, skeleton: skeleton) { output.append(name) }
        }
        return output
    }

    /// Short follow-ups ("aur Neha ne?") borrow the previous question's words.
    public static func retrievalQuery(question: String, history: [VidurChatTurn]) -> String {
        guard let previous = history.last?.question else { return question }
        return terms(question).count <= 3 ? previous + " " + question : question
    }

    // MARK: Selection

    /// Picks the snippets to show the model, best first: the minutes summary, minutes items that name
    /// someone from the question, then hybrid-ranked snippets (BM25 over words, synonyms and
    /// cross-script keys), their neighbouring transcript turns, and finally minutes items that match the
    /// kind of question asked.
    public static func select(question: String, history: [VidurChatTurn] = [], corpus: [VidurContextSnippet],
                              names: [String] = [], limit: Int = defaultLimit) -> [VidurContextSnippet] {
        guard !corpus.isEmpty, limit > 0 else { return [] }
        let speakers = corpus.compactMap { $0.kind == .transcript ? $0.speaker : nil }
        let index = NameIndex(names: names + speakers)
        let query = retrievalQuery(question: question, history: history)
        let queryKeys = keys(query, names: index)
        let queryTerms = Set(terms(query))
        let documents = corpus.map { keys($0.searchText, names: index) }

        var expandedTokens = Set<String>()
        var boostedKinds = Set<VidurContextSnippet.Kind>()
        for entry in synonymTokenSets where !entry.tokens.isDisjoint(with: queryTerms) {
            expandedTokens.formUnion(entry.tokens)
            boostedKinds.formUnion(entry.group.kinds)
        }
        expandedTokens.subtract(queryTerms)

        var scores = [Double](repeating: 0, count: corpus.count)
        for hit in VidurBM25.rank(queryTokens: queryKeys, documents: documents, limit: corpus.count) {
            scores[hit.index] += hit.score
        }
        if !expandedTokens.isEmpty {
            for hit in VidurBM25.rank(queryTokens: Array(expandedTokens), documents: documents, limit: corpus.count) {
                scores[hit.index] += hit.score * 0.4
            }
        }
        for position in corpus.indices where scores[position] > 0 && boostedKinds.contains(corpus[position].kind) {
            scores[position] *= 1.5
        }

        let nameKeys = Set(queryKeys.filter { $0.hasPrefix("nm:") })
        var chosen: [Int] = []
        var used = Set<Int>()
        func take(_ position: Int) {
            guard chosen.count < limit, used.insert(position).inserted else { return }
            chosen.append(position)
        }

        let ranked = corpus.indices.filter { scores[$0] > 0 }.sorted {
            scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1
        }

        // 1. Minutes summaries of the meetings the best hits come from (all of them for one meeting).
        let hitMeetings = Set(ranked.prefix(6).compactMap { corpus[$0].meetingID })
        var summaries = corpus.indices.filter { corpus[$0].kind == .summary }
        if summaries.count > 1 {
            let relevant = summaries.filter { corpus[$0].meetingID.map(hitMeetings.contains) ?? false }
            summaries = Array((relevant.isEmpty ? [summaries[summaries.count - 1]] : relevant).prefix(3))
        }
        summaries.forEach(take)

        // 2. Minutes items that mention a person named in the question.
        if !nameKeys.isEmpty {
            var named = 0
            for position in corpus.indices where corpus[position].kind.isMinutes && !nameKeys.isDisjoint(with: documents[position]) {
                guard named < 6 else { break }
                named += 1
                take(position)
            }
        }
        let pinnedCount = chosen.count

        // 3. Best ranked snippets, then neighbouring turns of the top transcript hits.
        ranked.prefix(14).forEach(take)
        var lookup: [String: Int] = [:]
        for position in corpus.indices {
            if let meeting = corpus[position].meetingIndex, let turn = corpus[position].turnIndex {
                lookup["\(meeting)|\(turn)"] = position
            }
        }
        var neighboursAdded = 0
        for position in ranked where neighboursAdded < 3 {
            guard let meeting = corpus[position].meetingIndex, let turn = corpus[position].turnIndex,
                  corpus[position].kind == .transcript else { continue }
            neighboursAdded += 1
            for step in [-1, 1] {
                if let neighbour = lookup["\(meeting)|\(turn + step)"], corpus[neighbour].kind == .transcript { take(neighbour) }
            }
        }

        // 4. Minutes items of the kind the question asks about, then the rest of the ranking.
        if !boostedKinds.isEmpty {
            var added = 0
            for position in corpus.indices where boostedKinds.contains(corpus[position].kind) && added < 8 {
                if used.contains(position) { continue }
                added += 1
                take(position)
            }
        }
        ranked.dropFirst(14).forEach(take)

        // 5. A generic question still gets the saved minutes.
        let baseline: [VidurContextSnippet.Kind] = [.decision, .action, .openIssue, .discussion, .attendance, .agenda]
        for kind in baseline {
            for position in corpus.indices where corpus[position].kind == kind { take(position) }
        }

        return chosen.enumerated().map { offset, position in
            corpus[position].pinned(offset < pinnedCount && corpus[position].kind.isMinutes)
        }
    }
}

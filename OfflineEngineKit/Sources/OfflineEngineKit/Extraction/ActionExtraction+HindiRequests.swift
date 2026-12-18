import Foundation

extension ActionExtractor {
    // MARK: - Hinglish and Hindi request forms

    enum Light { case send, create, perform, give, take }
    enum Person { case first, second, third }
    struct Tail { let words: [String]; let light: Light; let person: Person }

    private static let tails: [Tail] = {
        var list: [Tail] = []
        func add(_ phrases: [String], _ light: Light, _ person: Person) {
            for phrase in phrases {
                list.append(Tail(words: phrase.split(separator: " ").map(String.init), light: light, person: person))
            }
        }
        // Latin script
        add(["bhej dena", "bhej do", "bhej dijiye", "bhejna", "bhejo", "bhej de", "bhejiye"], .send, .second)
        add(["bana dena", "bana do", "bana lo", "bana lena", "banana", "banao", "bana dijiye", "bana de"], .create, .second)
        add(["kar dena", "kar do", "kar lo", "kar lena", "karna", "karo", "kar dijiye", "kar de", "kariye", "kijiye"], .perform, .second)
        add(["de dena", "de do", "dena", "de dijiye", "dedo"], .give, .second)
        add(["bhej dega", "bhej degi", "bhej denge", "bhejega", "bhejegi", "bhejenge"], .send, .third)
        add(["bana dega", "bana degi", "bana denge", "banayega", "banayegi", "banayenge", "banaega", "banaegi"], .create, .third)
        add(["kar dega", "kar degi", "kar denge", "karega", "karegi", "karenge", "kar lega", "kar legi", "karwayega", "karwayegi"], .perform, .third)
        add(["dega", "degi", "denge"], .give, .third)
        add(["lega", "legi", "lenge", "layega", "layegi"], .take, .third)
        add(["bhej dunga", "bhej dungi", "bhejunga", "bhejungi", "bhej doonga"], .send, .first)
        add(["bana dunga", "bana dungi", "banaunga", "banaungi", "bana doonga"], .create, .first)
        add(["kar dunga", "kar dungi", "karunga", "karungi", "kar lunga", "kar lungi", "kar doonga"], .perform, .first)
        add(["dunga", "dungi", "doonga"], .give, .first)
        // Devanagari
        add(["\u{092D}\u{0947}\u{091C} \u{0926}\u{0947}\u{0928}\u{093E}", "\u{092D}\u{0947}\u{091C} \u{0926}\u{094B}",
             "\u{092D}\u{0947}\u{091C}\u{0928}\u{093E}", "\u{092D}\u{0947}\u{091C}\u{094B}"], .send, .second)
        add(["\u{092C}\u{0928}\u{093E} \u{0926}\u{0947}\u{0928}\u{093E}", "\u{092C}\u{0928}\u{093E} \u{0926}\u{094B}",
             "\u{092C}\u{0928}\u{093E} \u{0932}\u{094B}", "\u{092C}\u{0928}\u{093E}\u{0928}\u{093E}",
             "\u{092C}\u{0928}\u{093E}\u{0913}"], .create, .second)
        add(["\u{0915}\u{0930} \u{0926}\u{0947}\u{0928}\u{093E}", "\u{0915}\u{0930} \u{0926}\u{094B}",
             "\u{0915}\u{0930} \u{0932}\u{094B}", "\u{0915}\u{0930}\u{0928}\u{093E}", "\u{0915}\u{0930}\u{094B}"], .perform, .second)
        add(["\u{092D}\u{0947}\u{091C}\u{0947}\u{0917}\u{093E}", "\u{092D}\u{0947}\u{091C}\u{0947}\u{0917}\u{0940}",
             "\u{092D}\u{0947}\u{091C}\u{0947}\u{0902}\u{0917}\u{0947}", "\u{092D}\u{0947}\u{091C} \u{0926}\u{0947}\u{0917}\u{093E}",
             "\u{092D}\u{0947}\u{091C} \u{0926}\u{0947}\u{0917}\u{0940}"], .send, .third)
        add(["\u{092C}\u{0928}\u{093E}\u{090F}\u{0917}\u{093E}", "\u{092C}\u{0928}\u{093E}\u{090F}\u{0917}\u{0940}",
             "\u{092C}\u{0928}\u{093E}\u{090F}\u{0902}\u{0917}\u{0947}", "\u{092C}\u{0928}\u{093E} \u{0926}\u{0947}\u{0917}\u{093E}",
             "\u{092C}\u{0928}\u{093E} \u{0926}\u{0947}\u{0917}\u{0940}"], .create, .third)
        add(["\u{0915}\u{0930}\u{0947}\u{0917}\u{093E}", "\u{0915}\u{0930}\u{0947}\u{0917}\u{0940}",
             "\u{0915}\u{0930}\u{0947}\u{0902}\u{0917}\u{0947}", "\u{0915}\u{0930} \u{0926}\u{0947}\u{0917}\u{093E}",
             "\u{0915}\u{0930} \u{0926}\u{0947}\u{0917}\u{0940}"], .perform, .third)
        add(["\u{092D}\u{0947}\u{091C} \u{0926}\u{0942}\u{0902}\u{0917}\u{093E}", "\u{092D}\u{0947}\u{091C} \u{0926}\u{0942}\u{0902}\u{0917}\u{0940}"], .send, .first)
        add(["\u{092C}\u{0928}\u{093E} \u{0926}\u{0942}\u{0902}\u{0917}\u{093E}", "\u{092C}\u{0928}\u{093E} \u{0926}\u{0942}\u{0902}\u{0917}\u{0940}"], .create, .first)
        add(["\u{0915}\u{0930} \u{0926}\u{0942}\u{0902}\u{0917}\u{093E}", "\u{0915}\u{0930} \u{0926}\u{0942}\u{0901}\u{0917}\u{093E}",
             "\u{0915}\u{0930} \u{0926}\u{0942}\u{0902}\u{0917}\u{0940}", "\u{0915}\u{0930}\u{0942}\u{0902}\u{0917}\u{093E}",
             "\u{0915}\u{0930}\u{0942}\u{0902}\u{0917}\u{0940}"], .perform, .first)
        return list.sorted { $0.words.count > $1.words.count }
    }()

    private static let tailFillers: Set<String> = Set<String>([
        "hai", "hain", "hoga", "hogi", "honge", "please", "plz", "pls", "na", "ji", "yaar", "bhai", "bro", "zaroor",
        "\u{0939}\u{0948}", "\u{0939}\u{0948}\u{0902}", "\u{0939}\u{094B}\u{0917}\u{093E}", "\u{091C}\u{0940}"
    ])
    private static let questionWords: Set<String> = Set<String>([
        "kya", "kaun", "kab", "kyun", "kyu", "kaise", "kitna", "kahan",
        "\u{0915}\u{094D}\u{092F}\u{093E}", "\u{0915}\u{094C}\u{0928}", "\u{0915}\u{092C}", "\u{0915}\u{094D}\u{092F}\u{094B}\u{0902}"
    ])
    private static let firstPronouns: Set<String> = Set<String>(["main", "mai", "mein", "maine", "hum", "ham", "\u{092E}\u{0948}\u{0902}", "\u{0939}\u{092E}"])
    private static let otherPronouns: Set<String> = Set<String>([
        "tum", "aap", "tu", "tumhe", "woh", "wo", "vo", "voh", "yeh", "ye", "\u{0924}\u{0941}\u{092E}", "\u{0906}\u{092A}",
        "\u{0935}\u{0939}", "\u{0935}\u{094B}", "\u{092F}\u{0939}"
    ])
    private static let spokenFillers: Set<String> = Set<String>([
        "toh", "to", "please", "plz", "zara", "ji", "yaar", "bhai", "aur", "phir", "fir", "bas", "jaldi", "haan", "haanji",
        "han", "ok", "okay", "theek", "thik", "accha", "achha", "sure", "done", "bilkul",
        "\u{0924}\u{094B}", "\u{092C}\u{0938}", "\u{0939}\u{093E}\u{0901}", "\u{0939}\u{093E}\u{0902}", "\u{091C}\u{0940}",
        "\u{0920}\u{0940}\u{0915}", "\u{0905}\u{091A}\u{094D}\u{091B}\u{093E}"
    ])
    /// Words that mark a descriptive sentence ("tay hua", "ho gaya"), not a request.
    private static let descriptiveWords: Set<String> = Set<String>([
        "hua", "hui", "hue", "gaya", "gayi", "gaye", "hai", "hain", "tha", "thi", "the", "raha", "rahi", "rahe",
        "kiya", "liya", "diya", "hoon", "ho"
    ])
    private static let koWords: Set<String> = Set<String>(["ko", "\u{0915}\u{094B}"])

    static func hinglishTask(_ text: String, evidence: [SourceEvidence], turn: AnalysisTurn,
                                     context: ExtractionContext) -> SuggestedTask? {
        // The deadline may sit anywhere ("kal tak ...", "... bhejna hai agle hafte tak").
        let (withoutDeadline, deadline) = splitDeadline(text)
        let tokens = withoutDeadline.split(whereSeparator: { $0.isWhitespace }).map {
            String($0).trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        }.filter { !$0.isEmpty }
        let lowered = tokens.map { $0.lowercased() }
        guard !lowered.contains(where: { questionWords.contains($0) }) else { return nil }
        var end = lowered.count
        while end > 0, tailFillers.contains(lowered[end - 1]) { end -= 1 }
        guard end > 0 else { return nil }
        var matched: Tail?
        var start = end
        for tail in tails where end >= tail.words.count {
            let from = end - tail.words.count
            if Array(lowered[from..<end]) == tail.words { matched = tail; start = from; break }
        }
        guard let tail = matched, start > 0 else { return nil }
        var words = Array(tokens[0..<start])
        var owner: String?
        switch tail.person {
        case .first:
            owner = turn.speaker.flatMap { context.speakerNames[$0] }
            words.removeAll { firstPronouns.contains($0.lowercased()) }
        case .second:
            if let index = words.firstIndex(where: { koWords.contains($0.lowercased()) }), index >= 1,
               let name = resolveOwner(words[index - 1], context: context) {
                owner = name
                words.removeSubrange((index - 1)...index)
            } else if let first = words.first, let name = resolveOwner(first, context: context) {
                owner = name
                words.removeFirst()
            }
            guard owner != nil else { return nil }
        case .third:
            if let first = words.first, let name = resolveOwner(first, context: context) {
                owner = name
                words.removeFirst()
            } else if words.count >= 2, let last = words.last, let name = resolveOwner(last, context: context) {
                owner = name
                words.removeLast()
            } else if words.contains(where: { koWords.contains($0.lowercased()) }) {
                return nil
            }
        }
        words.removeAll { otherPronouns.contains($0.lowercased()) || spokenFillers.contains($0.lowercased()) }
        guard !words.isEmpty, !words.contains(where: { descriptiveWords.contains($0.lowercased()) }) else { return nil }
        if let first = words.first, WordLists.nameStopwords.contains(first.lowercased()) { words[0] = first.lowercased() }
        let title: String
        switch tail.light {
        case .send: title = "Send " + words.joined(separator: " ")
        case .create: title = "Create " + words.joined(separator: " ")
        case .give: title = "Provide " + words.joined(separator: " ")
        case .take: title = "Handle " + words.joined(separator: " ")
        case .perform:
            if words.count >= 2, let last = words.last, isVerbWord(last) {
                let verb = last.prefix(1).uppercased() + last.dropFirst().lowercased()
                title = verb + " " + words.dropLast().joined(separator: " ")
            } else if words.count == 1, isVerbWord(words[0]) {
                return nil
            } else if owner != nil {
                title = "Handle " + words.joined(separator: " ")
            } else {
                return nil
            }
        }
        let polished = MeetingAnalysisReducer.polishedTask(title)
        guard MeetingAnalysisReducer.isSubstantive(polished) else { return nil }
        return SuggestedTask(title: polished, category: MeetingAnalysisReducer.category(for: polished), owner: owner,
                             deadlineText: deadline, priority: nil, evidence: evidence)
    }
}

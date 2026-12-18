import Foundation

extension HindiText {
    // MARK: - Tokenizing

    private static func isTrimmable(_ character: Character) -> Bool {
        character.isPunctuation || character.isSymbol
    }

    static func tokenize(_ text: String) -> [HindiToken] {
        var tokens: [HindiToken] = []
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            guard index < text.endIndex else { break }
            let chunkStart = index
            while index < text.endIndex, !text[index].isWhitespace { index = text.index(after: index) }
            let chunkEnd = index
            var low = chunkStart
            var high = chunkEnd
            while low < high, isTrimmable(text[low]) { low = text.index(after: low) }
            while high > low {
                let previous = text.index(before: high)
                if isTrimmable(text[previous]) { high = previous } else { break }
            }
            guard low < high else { continue }
            let word = String(text[low..<high])
            let trailing = String(text[high..<chunkEnd])
            let hasDevanagari = containsDevanagari(word)
            var key: String
            var display: String
            var known = false
            if hasDevanagari {
                let folded = normalized(word)
                if let value = lookup(folded) {
                    key = value.lowercased()
                    display = value
                    known = true
                } else if let split = fusedSplit(word) {
                    let middle = text.index(low, offsetBy: split.offset)
                    tokens.append(HindiToken(raw: String(text[low..<middle]), key: split.first.lowercased(),
                                             display: split.first, isDevanagari: true, isKnown: true,
                                             commaAfter: false, start: low, end: middle, chunkEnd: middle))
                    tokens.append(HindiToken(raw: String(text[middle..<high]), key: split.second.lowercased(),
                                             display: split.second, isDevanagari: true, isKnown: true,
                                             commaAfter: trailing.contains(","), start: middle, end: high,
                                             chunkEnd: chunkEnd))
                    continue
                } else {
                    key = folded
                    display = word
                }
            } else {
                key = word.lowercased().replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "'", with: "")
                if let alias = romanAliases[key] { key = alias }
                display = word
                if let loan = latinLoanAliases[key] {
                    key = loan
                    display = loan
                }
            }
            if key.isEmpty { key = word }
            if display.isEmpty { display = word }
            tokens.append(HindiToken(raw: word, key: key, display: display, isDevanagari: hasDevanagari,
                                     isKnown: known, commaAfter: trailing.contains(","),
                                     start: low, end: high, chunkEnd: chunkEnd))
        }
        return mergeLets(tokens, in: text)
    }

    /// "लेट एस" is Whisper's spelling of "let's".
    private static func mergeLets(_ tokens: [HindiToken], in text: String) -> [HindiToken] {
        guard tokens.count >= 2 else { return tokens }
        let letWord = normalized("\u{0932}\u{0947}\u{091F}")
        let esWord = normalized("\u{090F}\u{0938}")
        var result: [HindiToken] = []
        var position = 0
        while position < tokens.count {
            let token = tokens[position]
            if position + 1 < tokens.count, token.isDevanagari, !token.isKnown, normalized(token.raw) == letWord {
                let next = tokens[position + 1]
                if next.isDevanagari, !next.isKnown, normalized(next.raw) == esWord {
                    result.append(HindiToken(raw: String(text[token.start..<next.end]), key: "lets", display: "let's",
                                             isDevanagari: true, isKnown: true, commaAfter: next.commaAfter,
                                             start: token.start, end: next.end, chunkEnd: next.chunkEnd))
                    position += 2
                    continue
                }
            }
            result.append(token)
            position += 1
        }
        return result
    }

    /// Latin misspellings of English loanwords that Whisper produces in Hinglish speech.
    static let latinLoanAliases: [String: String] = [
        "wendor": "vendor", "wender": "vendor", "vender": "vendor", "vandor": "vendor", "wandor": "vendor",
        "lonch": "launch"
    ]

    /// Exact source text covered by tokens (including trailing punctuation of the last token).
    static func text(of tokens: [HindiToken], in source: String) -> String {
        guard let first = tokens.first, let last = tokens.last else { return "" }
        return String(source[first.start..<last.chunkEnd])
    }

    /// Splits a sentence into clauses. A clause also ends after a Hindi clause-final word ("hai", "hua",
    /// "karenge") when the next word opens a new clause, and before "ab" (now), because transcripts
    /// often drop the punctuation between "yah final hai" and "ab vendor ...".
    static func clauses(of tokens: [HindiToken]) -> [[HindiToken]] {
        var result: [[HindiToken]] = []
        var current: [HindiToken] = []
        for token in tokens {
            if current.count >= 2 {
                let previous = current[current.count - 1].key
                let splitBefore = token.key == "ab"
                    || (clauseEndMarkers.contains(previous) && clauseStarters.contains(token.key))
                if splitBefore {
                    result.append(current)
                    current = []
                }
            }
            current.append(token)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Words that finish a Hindi clause.
    static let clauseEndMarkers: Set<String> = ["hai", "hain", "hoon", "tha", "thi", "gaya", "gayi", "hua", "hui",
                                                 "karenge", "karte", "hoga", "rahega", "kiya", "chahiye"]
    /// Words that usually open the next clause when punctuation is missing.
    static let clauseStarters: Set<String> = ["ab", "phir", "chalo", "accha", "haan", "thik", "okay", "ok", "lekin",
                                               "pehle", "agli", "agle", "aaj", "tumhe", "tum", "aap"]

    /// Common romanized spellings folded onto the keys the grammar uses (Latin words only).
    static let romanAliases: [String: String] = [
        "yeh": "ye", "yey": "ye", "humein": "hamein", "hume": "hamein", "humko": "hamein", "hamko": "hamein",
        "theek": "thik", "teek": "thik", "achha": "accha", "acha": "accha", "achcha": "accha",
        "han": "haan", "haa": "haan", "jaroor": "zaroor", "zarur": "zaroor", "zaruur": "zaroor",
        "nahin": "nahi", "nahee": "nahi", "nhi": "nahi", "me": "mein", "mei": "mein", "meinn": "mein",
        "hun": "hoon", "huaa": "hua", "huee": "hui", "tai": "tay", "taye": "tay", "bare": "baare",
        "chahie": "chahiye", "chaiye": "chahiye", "tumhein": "tumhe", "rahegaa": "rahega", "karungaa": "karunga",
        "dungaa": "dunga", "dungii": "dungi", "karni": "karni", "karnaa": "karna", "taiyar": "taiyaar",
        "tayyar": "taiyaar", "tayaar": "taiyaar", "woh": "wo", "vo": "wo", "voh": "wo", "kyunki": "kyonki",
        "kyuki": "kyonki", "kyonki": "kyonki"
    ]

    /// Distinct romanized Hindi words. Two of them, or one strong word, mark a Latin-script sentence as Hinglish.
    private static let romanMarkers: Set<String> = [
        "hai", "hain", "hoon", "tha", "thi", "gaya", "hua", "hui", "nahi", "kya", "kal", "tum", "aap", "mujhe",
        "hamein", "karna", "karni", "karenge", "karte", "kar", "karo", "dunga", "dungi", "denge", "dena", "bhej",
        "bana", "baat", "agli", "agle", "aur", "ko", "ke", "ka", "ki", "mein", "ho", "hoga", "chahiye", "accha",
        "thik", "haan", "zaroor", "bilkul", "tak", "abhi", "wala", "bhi", "sakte", "sakta", "sakti", "uska",
        "uski", "iska", "wo", "ye", "yah", "yahi", "sahi", "rahega", "lagta", "kitna", "kyonki", "tay", "pending",
        "tumhe", "mere", "meri", "mera", "kuch", "sab", "lekin", "isliye", "ab", "phir", "pehle"
    ]
    private static let romanStrong: Set<String> = [
        "hai", "hain", "hoon", "nahi", "kya", "karenge", "karte", "dunga", "dungi", "chahiye", "haan", "zaroor",
        "sakte", "rahega", "kyonki", "lagta", "karni", "hua", "denge"
    ]

    /// A common romanized Hindi word; such a word is never a person's name.
    static func isRomanHindiWord(_ key: String) -> Bool {
        romanMarkers.contains(key) || romanStrong.contains(key)
    }

    /// True for Latin-script Hindi ("Neha, kya tum Friday tak agenda bana sakte ho?").
    static func looksRomanizedHindi(_ text: String) -> Bool {
        var seen = Set<String>()
        for token in tokenize(text) where !token.isDevanagari {
            let key = token.key
            if romanStrong.contains(key) { return true }
            if romanMarkers.contains(key) { seen.insert(key) }
            if seen.count >= 2 { return true }
        }
        return false
    }

    /// Hindi in either script.
    static func looksHindi(_ text: String) -> Bool {
        containsDevanagari(text) || looksRomanizedHindi(text)
    }

    /// Stable key used to recognize a sentence regardless of end punctuation.
    static func claimKey(_ sentence: String) -> String {
        let trimmed = sentence.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ".!?,;:\u{0964}\"\u{201C}\u{201D}")))
        return trimmed.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func capitalizeFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    static func lowercaseFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        let rest = text.dropFirst()
        // Keep acronyms and names such as "SEO" or "iPhone" intact.
        if let second = rest.first, second.isUppercase { return text }
        return first.lowercased() + rest
    }
}

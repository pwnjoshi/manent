import Foundation

/// One whitespace-delimited word of a Hindi, Hinglish or English sentence.
struct HindiToken {
    /// The word as written, without surrounding punctuation.
    let raw: String
    /// Canonical lowercase key. Known Devanagari words map to their Latin/English key.
    let key: String
    /// English display form when known, otherwise the raw word.
    let display: String
    let isDevanagari: Bool
    /// True when a Devanagari word was found in the lexicon.
    let isKnown: Bool
    let commaAfter: Bool
    let start: String.Index
    let end: String.Index
    /// End of the word including trailing punctuation.
    let chunkEnd: String.Index
}

/// Script-aware helpers for Hindi (Devanagari), romanized Hindi and mixed English speech.
/// Pure and deterministic: no model, no network.
enum HindiText {
    // MARK: - Scalars

    static func isDevanagari(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x0900 && scalar.value <= 0x097F
    }

    static func containsDevanagari(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where isDevanagari(scalar) { return true }
        return false
    }

    /// Removes nukta and joiners, folds chandrabindu into anusvara and Devanagari digits into ASCII,
    /// so differently spelled Whisper output compares equal.
    static func normalized(_ value: String) -> String {
        var result = ""
        for scalar in value.decomposedStringWithCanonicalMapping.unicodeScalars {
            let code = scalar.value
            if code == 0x093C || code == 0x200C || code == 0x200D { continue }
            if code == 0x0901 { result += "\u{0902}"; continue }
            if code >= 0x0966 && code <= 0x096F { result += String(code - 0x0966); continue }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    // MARK: - Lexicon (Devanagari spelling -> English / canonical Latin key)

    /// One entry per line, "devanagari,variant=value", loaded once from `Resources/hindi_lexicon.txt`.
    /// Values are display-ready; keys used for matching are lowercased values.
    static let lexiconSource: String = {
        guard let url = Bundle.module.url(forResource: "hindi_lexicon", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }()

    static let lexicon: [String: String] = {
        var map: [String: String] = [:]
        for line in lexiconSource.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            for piece in parts[0].split(separator: ",") {
                let key = normalized(String(piece).trimmingCharacters(in: .whitespacesAndNewlines))
                if !key.isEmpty { map[key] = value }
            }
        }
        return map
    }()

    static func isKnownWord(_ word: String) -> Bool {
        lookup(normalized(word)) != nil
    }

    // MARK: - Refusal and acceptance cues (Devanagari only)

    private static let refusalCues: [String] = ["paunga", "paungi", "payega", "payegi", "paoge", "sakta", "sakti", "sakte"]

    static func isRefusal(_ sentence: String) -> Bool {
        guard containsDevanagari(sentence) else { return false }
        let keys = tokenize(sentence).map { $0.key }
        guard keys.contains("nahi") else { return false }
        for cue in refusalCues where keys.contains(cue) { return true }
        return keys.contains("mujhse")
    }

    static func hasAcceptanceCue(_ sentence: String) -> Bool {
        guard containsDevanagari(sentence) else { return false }
        let keys = tokenize(sentence).map { $0.key }
        if keys.contains("nahi") { return false }
        for cue in ["haan", "zaroor", "bilkul", "ji"] where keys.contains(cue) { return true }
        return keys.contains("thik") && keys.contains("hai")
    }
}

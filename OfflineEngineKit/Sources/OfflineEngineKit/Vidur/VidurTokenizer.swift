import Foundation

public enum VidurTokenizer {
    /// English question words plus common Hinglish function words. Content words such as
    /// "kaam", "tay" or "deadline" are intentionally absent so they still match.
    public static let stopWords: Set<String> = [
        "the", "and", "for", "are", "was", "were", "what", "when", "where", "which", "who", "whom", "why", "how",
        "did", "does", "has", "have", "had", "this", "that", "these", "those", "with", "from", "about", "into",
        "our", "your", "their", "there", "been", "will", "would", "should", "could", "can", "any", "all", "not",
        "you", "she", "his", "her", "its", "they", "them", "but", "also", "just", "then", "than", "too", "very",
        "we", "do", "of", "to", "in", "on", "it", "be", "an", "as", "at", "by", "if", "or", "so", "up", "no", "my",
        "me", "he", "am", "us", "go", "got", "get", "did", "any",
        "hai", "hain", "tha", "thi", "the", "ho", "hoga", "hogi", "honge", "raha", "rahi", "rahe",
        "ka", "ki", "ke", "ko", "se", "me", "mein", "main", "par", "pe", "ne", "kya", "kab", "kaun", "kon",
        "kisne", "kisko", "kyun", "kyu", "kaise", "kaisa", "kahan", "aur", "ya", "to", "toh", "bhi", "hi",
        "yeh", "ye", "woh", "wo", "is", "us", "isme", "usme", "mera", "meri", "hum", "humne", "aap", "tum",
        "kar", "karna", "karo", "kiya", "kia", "gaya", "gayi", "liye", "wala", "wali", "wale", "nahi", "nahin",
        // Devanagari function words. Content words stay searchable.
        "\u{0939}\u{0948}", "\u{0939}\u{0948}\u{0902}", "\u{0925}\u{093E}", "\u{0925}\u{0940}", "\u{0925}\u{0947}",
        "\u{0915}\u{093E}", "\u{0915}\u{0940}", "\u{0915}\u{0947}", "\u{0915}\u{094B}", "\u{092E}\u{0947}\u{0902}",
        "\u{0938}\u{0947}", "\u{092A}\u{0930}", "\u{0928}\u{0947}", "\u{0914}\u{0930}", "\u{092F}\u{093E}",
        "\u{0924}\u{094B}", "\u{092D}\u{0940}", "\u{0915}\u{094D}\u{092F}\u{093E}", "\u{0915}\u{092C}",
        "\u{0915}\u{094C}\u{0928}", "\u{0915}\u{093F}\u{0938}\u{0928}\u{0947}", "\u{092F}\u{0939}", "\u{0935}\u{0939}",
        "\u{0907}\u{0938}", "\u{0909}\u{0938}", "\u{0915}\u{093F}", "\u{0939}\u{092E}", "\u{0906}\u{092A}",
        "\u{092E}\u{0948}\u{0902}", "\u{0928}\u{0939}\u{0940}\u{0902}", "\u{0932}\u{093F}\u{090F}", "\u{0917}\u{092F}\u{093E}",
        "\u{0917}\u{0908}", "\u{0939}\u{0941}\u{0906}", "\u{0939}\u{0941}\u{0908}", "\u{0939}\u{094B}",
        "\u{0915}\u{094D}\u{092F}\u{094B}\u{0902}", "\u{0915}\u{0948}\u{0938}\u{0947}", "\u{0915}\u{0939}\u{093E}\u{0901}",
        "\u{0915}\u{0939}\u{093E}\u{0902}", "\u{092C}\u{093E}\u{0930}\u{0947}"
    ]

    /// Lower-cased words with stop words removed, light suffix stripping and doubled-vowel
    /// folding, so "meeting"/"meet", "decisions"/"decision" and "kaam"/"kam", "theek"/"thik" meet.
    public static func tokens(_ text: String) -> [String] {
        var output: [String] = []
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let raw = String(word)
            guard !stopWords.contains(raw) else { continue }
            let normalized = normalize(raw)
            guard normalized.count >= 2 || (normalized.count == 1 && normalized.first?.isNumber == true) else { continue }
            output.append(normalized)
        }
        return output
    }

    static func normalize(_ word: String) -> String {
        // Only Latin words are stemmed or folded; Devanagari and digits pass through.
        guard word.unicodeScalars.allSatisfy({ $0.isASCII }), word.contains(where: { $0.isLetter }) else { return word }
        var value = word
        if value.count > 4 {
            if value.hasSuffix("ies") { value = String(value.dropLast(3)) + "y" }
            else if value.hasSuffix("sses") { value = String(value.dropLast(2)) }
            else if value.hasSuffix("s"), !value.hasSuffix("ss"), !value.hasSuffix("us"), !value.hasSuffix("is") {
                value = String(value.dropLast())
            }
        }
        if value.count > 5, value.hasSuffix("ing") { value = String(value.dropLast(3)) }
        else if value.count > 4, value.hasSuffix("ed") { value = String(value.dropLast(2)) }
        if value.count > 4, value.hasSuffix("e") { value = String(value.dropLast()) }
        // Transliteration folding: "theek"/"thik", "kaam"/"kam", "poora"/"pura".
        return value.replacingOccurrences(of: "ee", with: "i")
            .replacingOccurrences(of: "oo", with: "u")
            .replacingOccurrences(of: "aa", with: "a")
    }
}

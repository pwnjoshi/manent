import Foundation

/// Builds minutes reference numbers in the form "MOM/DR/2026/001".
enum MoMReference {
    /// Up to two letters from the first words of the series or meeting title: "Design review" gives "DR".
    static func initials(from title: String) -> String {
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var letters = ""
        for word in words {
            guard let first = word.first, first.isLetter else { continue }
            letters.append(contentsOf: String(first).uppercased())
            if letters.count == 2 { break }
        }
        if letters.isEmpty { return "MM" }
        if letters.count == 1, let word = words.first, word.count > 1 {
            letters.append(contentsOf: String(word.dropFirst().prefix(1)).uppercased())
        }
        return letters
    }

    static func format(title: String, year: Int, sequence: Int) -> String {
        "MOM/\(initials(from: title))/\(year)/" + String(format: "%03d", sequence)
    }
}

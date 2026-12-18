import Foundation

extension HindiText {
    // MARK: - Transliteration and name matching

    static func consonant(_ code: UInt32) -> String? {
        switch code {
        case 0x0915: return "k"
        case 0x0916: return "kh"
        case 0x0917: return "g"
        case 0x0918: return "gh"
        case 0x0919: return "n"
        case 0x091A: return "ch"
        case 0x091B: return "chh"
        case 0x091C: return "j"
        case 0x091D: return "jh"
        case 0x091E: return "n"
        case 0x091F: return "t"
        case 0x0920: return "th"
        case 0x0921: return "d"
        case 0x0922: return "dh"
        case 0x0923: return "n"
        case 0x0924: return "t"
        case 0x0925: return "th"
        case 0x0926: return "d"
        case 0x0927: return "dh"
        case 0x0928: return "n"
        case 0x092A: return "p"
        case 0x092B: return "ph"
        case 0x092C: return "b"
        case 0x092D: return "bh"
        case 0x092E: return "m"
        case 0x092F: return "y"
        case 0x0930: return "r"
        case 0x0932: return "l"
        case 0x0933: return "l"
        case 0x0935: return "v"
        case 0x0936: return "sh"
        case 0x0937: return "sh"
        case 0x0938: return "s"
        case 0x0939: return "h"
        default: return nil
        }
    }

    private static func vowelSign(_ code: UInt32) -> String? {
        switch code {
        case 0x093E: return "a"
        case 0x093F: return "i"
        case 0x0940: return "ee"
        case 0x0941: return "u"
        case 0x0942: return "oo"
        case 0x0943: return "ri"
        case 0x0945: return "e"
        case 0x0947: return "e"
        case 0x0948: return "ai"
        case 0x0949: return "o"
        case 0x094B: return "o"
        case 0x094C: return "au"
        default: return nil
        }
    }

    private static func independentVowel(_ code: UInt32) -> String? {
        switch code {
        case 0x0905: return "a"
        case 0x0906: return "a"
        case 0x0907: return "i"
        case 0x0908: return "ee"
        case 0x0909: return "u"
        case 0x090A: return "oo"
        case 0x090B: return "ri"
        case 0x090F: return "e"
        case 0x0910: return "ai"
        case 0x0911: return "o"
        case 0x0913: return "o"
        case 0x0914: return "au"
        default: return nil
        }
    }

    /// Rough Devanagari to Latin transliteration with final schwa deletion ("पवन" -> "Pawan").
    static func transliterate(_ word: String) -> String {
        let scalars = Array(normalized(word).unicodeScalars)
        var output = ""
        var index = 0
        var afterInherent = false
        while index < scalars.count {
            let code = scalars[index].value
            let next: UInt32 = index + 1 < scalars.count ? scalars[index + 1].value : 0
            if let letters = consonant(code) {
                var piece = letters
                if code == 0x0935, afterInherent, next != 0x094D, vowelSign(next) == nil { piece = "w" }
                output += piece
                if next == 0x094D {
                    afterInherent = false
                    index += 2
                } else if let sign = vowelSign(next) {
                    output += sign
                    afterInherent = false
                    index += 2
                } else {
                    output += "a"
                    afterInherent = true
                    index += 1
                }
                continue
            }
            if let vowel = independentVowel(code) {
                output += vowel
                afterInherent = false
                index += 1
                continue
            }
            if code == 0x0902 { output += "n"; afterInherent = false; index += 1; continue }
            if code == 0x0903 { output += "h"; afterInherent = false; index += 1; continue }
            output.unicodeScalars.append(scalars[index])
            afterInherent = false
            index += 1
        }
        if afterInherent, output.hasSuffix("a") { output.removeLast() }
        return capitalizeFirst(output)
    }

    /// Consonant skeleton used to compare names across scripts and spellings.
    static func skeleton(_ text: String) -> String {
        let latin = containsDevanagari(text) ? transliterate(text) : text
        var letters: [Character] = []
        for character in latin.lowercased() where character >= "a" && character <= "z" { letters.append(character) }
        let vowels: Set<Character> = ["a", "e", "i", "o", "u"]
        var result = ""
        for (position, letter) in letters.enumerated() {
            var mapped: String? = nil
            if vowels.contains(letter) {
                if position == 0 { mapped = "a" }
            } else if letter == "h" {
                if position == 0 || vowels.contains(letters[position - 1]) { mapped = "h" }
            } else if letter == "w" {
                mapped = "v"
            } else if letter == "z" {
                mapped = "j"
            } else if letter == "q" || letter == "c" {
                mapped = "k"
            } else if letter == "f" {
                mapped = "p"
            } else if letter == "x" {
                mapped = "ks"
            } else {
                mapped = String(letter)
            }
            guard let value = mapped else { continue }
            if let last = result.last, String(last) == value { continue }
            result += value
        }
        return result
    }

    static func editDistance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previous: [Int] = Array(0...rhs.count)
        for (i, left) in lhs.enumerated() {
            var current: [Int] = [i + 1]
            for (j, right) in rhs.enumerated() {
                let cost = left == right ? 0 : 1
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + cost))
            }
            previous = current
        }
        return previous[rhs.count]
    }

    static func namesMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = skeleton(lhs)
        let right = skeleton(rhs)
        guard !left.isEmpty, !right.isEmpty else { return false }
        if left == right { return true }
        if left.count >= 4, right.count >= 4 {
            return editDistance(Array(left), Array(right)) <= 1
        }
        return false
    }

    /// The attendee a spoken name refers to, matching across scripts ("पवन" -> "Pawan").
    static func matchParticipant(_ spoken: String, participants: [String]) -> String? {
        var matches: [String] = []
        var clipped: [String] = []
        for person in participants {
            let words = person.split(separator: " ").map(String.init)
            var hit = namesMatch(spoken, person)
            if !hit, let first = words.first { hit = namesMatch(spoken, first) }
            if hit { matches.append(person) }
            if !hit, let first = words.first, isClipped(spoken, of: first) { clipped.append(person) }
        }
        if let match = matches.first { return match }
        // Whisper often drops a long name's last syllable in Hindi speech. Accept that only when it points
        // to exactly one attendee.
        return clipped.count == 1 ? clipped[0] : nil
    }

    /// True when `spoken` is `name` without its last consonant sound, for example a four-consonant name heard
    /// as its first three.
    static func isClipped(_ spoken: String, of name: String) -> Bool {
        let heard = skeleton(spoken)
        let full = skeleton(name)
        return heard.count >= 3 && full.count == heard.count + 1 && full.hasPrefix(heard)
    }

    /// Display name for a spoken name that is not a known attendee.
    static func displayName(_ spoken: String) -> String {
        containsDevanagari(spoken) ? transliterate(spoken) : spoken
    }
}

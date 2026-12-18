import Foundation

/// Reduces Roman and Devanagari words to a shared consonant skeleton so spellings in either script match.
public enum VidurTransliteration {
    private static let devanagari: [UInt32: String] = [
        0x0901: "n", 0x0902: "n",
        0x0915: "k", 0x0916: "k", 0x0917: "g", 0x0918: "g", 0x0919: "n",
        0x091A: "C", 0x091B: "C", 0x091C: "j", 0x091D: "j", 0x091E: "n",
        0x091F: "t", 0x0920: "t", 0x0921: "d", 0x0922: "d", 0x0923: "n",
        0x0924: "t", 0x0925: "t", 0x0926: "d", 0x0927: "d", 0x0928: "n",
        0x092A: "p", 0x092B: "p", 0x092C: "b", 0x092D: "b", 0x092E: "m",
        0x092F: "", 0x0930: "r", 0x0932: "l", 0x0933: "l", 0x0935: "v",
        0x0936: "s", 0x0937: "s", 0x0938: "s", 0x0939: "",
        0x0958: "k", 0x0959: "k", 0x095A: "g", 0x095B: "j", 0x095C: "r", 0x095D: "r", 0x095E: "p", 0x095F: ""
    ]

    /// A coarse consonant skeleton shared by Roman and Devanagari spellings: "Varun" and its Devanagari
    /// spelling both give "vrn"; "Rahul" and its Devanagari spelling both give "rl".
    /// Vowels, h and y are dropped; w=v, f=ph=p, z=j, q=c=k, ch=C, kh/gh/th/dh/bh/sh/jh fold to one letter.
    public static func skeleton(_ word: String) -> String {
        let scalars = Array(word.lowercased().unicodeScalars)
        var output: [Character] = []
        func push(_ text: String) {
            for character in text where output.last != character { output.append(character) }
        }
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if (0x0900...0x097F).contains(scalar.value) {
                if scalar.value == 0x0915, index + 2 < scalars.count, scalars[index + 1].value == 0x094D, scalars[index + 2].value == 0x0937 {
                    push("ks")
                    index += 3
                    continue
                }
                if let mapped = devanagari[scalar.value] { push(mapped) }
                index += 1
                continue
            }
            guard scalar.isASCII, scalar.properties.isAlphabetic else { index += 1; continue }
            let character = Character(scalar)
            let next: Character? = index + 1 < scalars.count && scalars[index + 1].isASCII ? Character(scalars[index + 1]) : nil
            if next == "h" {
                switch character {
                case "c": push("C"); index += 2; continue
                case "k", "g", "t", "d", "b", "s", "j", "p": push(String(character)); index += 2; continue
                default: break
                }
            }
            switch character {
            case "a", "e", "i", "o", "u", "y", "h": break
            case "w": push("v")
            case "f": push("p")
            case "z": push("j")
            case "q": push("k")
            case "x": push("ks")
            case "c": push(next == "e" || next == "i" ? "s" : "k")
            default: push(String(character))
            }
            index += 1
        }
        return String(output)
    }

    static func isDevanagari(_ word: String) -> Bool {
        word.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
    }
}

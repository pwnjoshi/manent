import Foundation

enum VidurAddressPrefix {
    /// Removes a leading "hey Vidur" from typed text, so "hey vidur what did we decide" is just the question.
    static func stripLeading(_ text: String) -> String {
        let pattern = #"^\s*(?:(?:hey|hi|hay|hello|ok|okay)\s+)?vi+d+h?(?:u|oo|a|o|e)+r\b[,\s]*"#
        return VidurRx.replacing(pattern, in: text, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

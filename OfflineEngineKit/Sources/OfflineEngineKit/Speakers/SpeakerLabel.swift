import Foundation

/// Speaker labels that name nobody.
enum SpeakerLabel {
    /// True for an anonymous voice label from diarization: "S1", "Speaker 2", "spk_0", "Unknown speaker".
    /// Minutes name inference uses this rule, so a participant called "You" (the app's default name for the
    /// local user) still appears in the minutes.
    static func isVoiceLabel(_ label: String) -> Bool {
        let compact = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "")
        if compact.hasPrefix("speaker") || compact.hasPrefix("spk") || compact.hasPrefix("unknown") { return true }
        return compact.hasPrefix("s") && compact.count >= 2 && compact.dropFirst().allSatisfy { $0.isNumber }
    }

    /// True for a voice label, a pronoun or note heading ("you", "me", "Notes"), or an empty label.
    /// The Vidur person index uses this wider rule: it looks people up by name, and "you" names nobody there.
    static func isGeneric(_ label: String) -> Bool {
        let value = label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || ["note", "notes", "you", "me"].contains(value) { return true }
        return isVoiceLabel(value)
    }
}

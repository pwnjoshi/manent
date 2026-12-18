import Foundation

/// Grounded decision detection. A sentence qualifies only when it states a
/// settled outcome; questions, conditionals, negations and undecided phrasing
/// never qualify (those become open issues instead).
enum DecisionExtractor {
    private static let markers: [String] = [
        "let's go with", "lets go with", "we'll go with", "we will go with", "we're going with", "we are going with",
        "i'm going with", "going with", "go ahead with", "going ahead with", "we'll go ahead", "we will go ahead",
        "we decided", "we've decided", "we have decided", "i've decided", "it's decided", "it is decided", "its decided",
        "it's been decided", "has been decided", "is decided", "decided to", "decided on",
        "is finalized", "is finalised", "was finalized", "was finalised", "we finalized", "we finalised",
        "have finalized", "have finalised", "has been finalized", "has been finalised", "finally decided",
        "finally agreed", "it's final", "it is final", "is final", "are final",
        "we agreed", "we all agreed", "everyone agreed", "all agreed", "agreed to", "agreed on", "agreed that",
        "is approved", "was approved", "has been approved", "have been approved", "are approved", "were approved",
        "got approved", "we approved", "have approved", "has approved", "officially approved", "finally approved",
        "approved by", "we will launch on", "we'll launch on", "launch is on", "confirmed that", "it's confirmed",
        "is confirmed", "has been confirmed", "was confirmed",
        "we deferred", "was rejected", "is rejected", "decision is", "the decision was",
        "final hai", "final ho gaya", "final ho gaya hai", "tay hua", "tay ho gaya", "tay kiya", "tay kar liya",
        "decide ho gaya", "decide kar liya", "decide kiya", "yahi final", "yehi final", "finalize ho gaya",
        "approve ho gaya", "approve kar diya", "manzoor hai",
        "\u{092B}\u{093E}\u{0907}\u{0928}\u{0932} \u{0939}\u{0948}", "\u{0924}\u{092F} \u{0939}\u{0941}\u{0906}",
        "\u{0924}\u{092F} \u{0939}\u{094B} \u{0917}\u{092F}\u{093E}", "\u{092F}\u{0939}\u{0940} \u{092B}\u{093E}\u{0907}\u{0928}\u{0932}",
        "\u{0921}\u{093F}\u{0938}\u{093E}\u{0907}\u{0921} \u{0939}\u{094B} \u{0917}\u{092F}\u{093E}",
        "\u{092B}\u{093E}\u{0907}\u{0928}\u{0932} \u{0939}\u{094B} \u{0917}\u{092F}\u{093E}"
    ]
    private static let chaloFollowers: [String] = [
        "karte hain", "karte hai", "karenge", "kar lete hain", "kar lete hai", "rakhte hain", "rakhte hai",
        "\u{0915}\u{0930}\u{0924}\u{0947} \u{0939}\u{0948}\u{0902}", "\u{0915}\u{0930}\u{0924}\u{0947} \u{0939}\u{0948}"
    ]
    private static let chaloWords: [String] = ["chalo", "\u{091A}\u{0932}\u{094B}"]
    private static let negations: [String] = [
        "not", "never", "nahi", "nahin", "cannot", "can't", "won't", "haven't", "hasn't", "didn't", "isn't", "wasn't",
        "weren't", "aren't", "nope", "\u{0928}\u{0939}\u{0940}\u{0902}", "\u{0928}\u{0939}\u{0940}"
    ]
    private static let allowedNegatedDecisions: [String] = [
        "decided not to", "agreed not to", "decided against", "agreed against", "decided we will not",
        "decided we won't"
    ]
    private static let exclusions: [String] = [
        "if", "unless", "agar", "should", "could", "would", "can we", "depends", "pending", "awaiting",
        "to be approved", "to be finalized", "to be finalised", "be finalized", "be finalised", "to finalize",
        "need to", "needs to", "yet to", "kya", "for approval", "needs approval", "need approval",
        "\u{0905}\u{0917}\u{0930}", "\u{0915}\u{094D}\u{092F}\u{093E}"
    ]

    private static let meetingOpeningWords: Set<String> = ["shuru", "start", "begin", "meeting", "session", "suru"]

    static func isDecision(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.hasSuffix("?"), !trimmed.hasSuffix("\u{FF1F}") else { return false }
        guard !MeetingAnalysisReducer.isUndecidedSentence(sentence) else { return false }
        let key = MeetingAnalysisReducer.clauseKey(sentence)
        func has(_ phrase: String) -> Bool { key.contains(" " + phrase + " ") }
        if exclusions.contains(where: has) { return false }
        let allowedNegation = allowedNegatedDecisions.contains(where: has)
        if !allowedNegation, negations.contains(where: has) { return false }
        if markers.contains(where: has) { return true }
        if chaloWords.contains(where: has) && chaloFollowers.contains(where: has) {
            // A Devanagari "chalo ... karte hain" opens or paces a meeting unless it names a date or stresses the choice.
            if HindiText.containsDevanagari(sentence) { return HindiMeetingExtractor.settlesChoice(sentence) }
            // "Chalo, meeting shuru karte hain" opens a meeting; it settles nothing.
            let keys = HindiText.tokenize(sentence).map { $0.key }
            if !Set(keys).isDisjoint(with: meetingOpeningWords) {
                if keys.contains("final") { return true }
                for index in 0..<keys.count where index + 1 < keys.count {
                    if Int(keys[index]) != nil, HindiText.months.contains(keys[index + 1]) { return true }
                }
                return false
            }
            return true
        }
        return false
    }

    /// Text used for a minute: the sentence without conversational lead-ins.
    static func minuteText(_ sentence: String) -> String {
        let cleaned = ActionExtractor.core(sentence)
        return cleaned.isEmpty ? sentence : cleaned
    }
}

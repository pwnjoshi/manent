import Foundation

/// Whether Manent may remember people's voices to suggest names in later meetings.
///
/// Voices are only learned after the person agrees. Profiles stay on this iPhone, are never
/// uploaded or backed up, and can be forgotten one by one or all at once in Settings › Voices.
enum VoiceMemoryPreferences {
    /// The person's answer: not asked yet, on or off.
    enum State: String {
        /// Never asked. Voices are not learned until the person answers.
        case notAsked
        case on
        case off
    }

    static let key = PersistenceKeys.voiceMemoryState

    static func state(defaults: UserDefaults = .standard) -> State {
        defaults.string(forKey: key).flatMap(State.init(rawValue:)) ?? .notAsked
    }

    static func set(_ state: State, defaults: UserDefaults = .standard) {
        defaults.set(state.rawValue, forKey: key)
    }

    /// True when voices may be learned now.
    static func isOn(defaults: UserDefaults = .standard) -> Bool {
        state(defaults: defaults) == .on
    }
}

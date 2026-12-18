import Foundation

/// Remembers which meetings should not ask "Let Everyone Know" again. Keyed by meeting title, so a
/// weekly "Design review" stays quiet once the person said so.
enum RecordingNoticePreferences {
    private static let prefix = "recordingNotice.skip."

    static func shouldAsk(forTitle title: String, defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: key(title))
    }

    static func setSkip(_ skip: Bool, forTitle title: String, defaults: UserDefaults = .standard) {
        defaults.set(skip, forKey: key(title))
    }

    private static func key(_ title: String) -> String {
        prefix + title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

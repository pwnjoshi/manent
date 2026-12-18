import Foundation

/// Version and build of the running app, read one way everywhere.
enum AppInfo {
    static var version: String { string(for: "CFBundleShortVersionString") ?? "1.0" }
    static var build: String { string(for: "CFBundleVersion") ?? "1" }
    /// "1.2 (34)"
    static var versionAndBuild: String { "\(version) (\(build))" }

    private static func string(for key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }
}

/// The unified-logging subsystem: the running bundle identifier, so logs follow the installed app
/// (a re-signed development build has its own identifier).
enum AppLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.manent.app"
}

/// The app's user-facing name, for text built in code (exports, shared text, error messages).
enum Brand {
    static let appName = "Manent"
    /// The Reminders list that synced tasks go into.
    static let remindersListName = "Manent"
}

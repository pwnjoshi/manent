import Foundation

/// Reads a meeting side file that earlier versions kept in UserDefaults.
///
/// UserDefaults is always part of iCloud and computer backups, while meetings are not, so meeting data moved out
/// of it into files excluded from backup. The first read after the update finds no file yet and returns the old
/// settings value; the store then writes it to the file and calls `finishMove` to drop the settings copy.
enum SettingsMigratedFile {
    enum Contents {
        /// Data from the file, or from settings when `fromSettings` (not yet moved).
        case found(Data, fromSettings: Bool)
        /// Neither the file nor the old settings value exists.
        case empty
        /// The file exists but cannot be read yet, as before the first unlock after a restart. Try again later.
        case unreadable
    }

    static func read(_ fileURL: URL?, legacyDefaults: UserDefaults, legacyKey: String) -> Contents {
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            guard let data = try? Data(contentsOf: fileURL) else { return .unreadable }
            return .found(data, fromSettings: false)
        }
        if let data = legacyDefaults.data(forKey: legacyKey) { return .found(data, fromSettings: true) }
        return .empty
    }

    /// Removes the settings copy once the file holds the same data.
    static func finishMove(legacyDefaults: UserDefaults, legacyKey: String) {
        legacyDefaults.removeObject(forKey: legacyKey)
    }

    /// Deletes the file, for erase-all.
    static func remove(_ fileURL: URL?) throws {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}

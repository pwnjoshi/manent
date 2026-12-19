import Foundation

/// The one way small JSON sidecar stores write their file: encoded first, then written atomically so a crash never
/// leaves half a file, into a folder created on demand, and readable after the first unlock so background
/// processing can open it.
///
/// Files that hold data about meetings pass `excludedFromBackup: true`. Meetings themselves are kept out of
/// iCloud and computer backups, so their side files must be too: a restore would otherwise bring back minutes,
/// approvals and task answers for meetings that no longer exist. The flag is set after every write because an
/// atomic write replaces the file, and the new file does not keep the old one's flag.
enum ProtectedJSONFile {
    static func write<Value: Encodable>(_ value: Value, to url: URL, encoder: JSONEncoder = JSONEncoder(),
                                        excludedFromBackup: Bool = false) throws {
        let data = try encoder.encode(value)
        try write(data, to: url, excludedFromBackup: excludedFromBackup)
    }

    static func write(_ data: Data, to url: URL, excludedFromBackup: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        if excludedFromBackup {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var target = url
            try target.setResourceValues(values)
        }
    }
}

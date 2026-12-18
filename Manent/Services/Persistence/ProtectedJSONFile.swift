import Foundation

/// The one way small JSON sidecar stores write their file: encoded first, then written atomically so a crash never
/// leaves half a file, into a folder created on demand, and readable after the first unlock so background
/// processing can open it. Stores that also exclude their folder from backup do that themselves.
enum ProtectedJSONFile {
    static func write<Value: Encodable>(_ value: Value, to url: URL, encoder: JSONEncoder = JSONEncoder()) throws {
        let data = try encoder.encode(value)
        try write(data, to: url)
    }

    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

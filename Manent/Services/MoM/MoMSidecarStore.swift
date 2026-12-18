import Foundation
import Observation

/// JSON file in Application Support holding `MoMSidecar` keyed by meeting id.
/// Writes are atomic and file-protected; a corrupt file is reported instead of replaced.
///
/// The file is read on first use, not at launch. iOS can launch the app in the background for processing
/// while the phone is locked, when the file cannot be read yet; a read that fails is retried on the next use
/// instead of marking the store corrupt, and changes are refused until the records have been read, so a
/// write can never replace the saved records with an empty set.
@Observable
@MainActor
final class MoMSidecarStore {
    static let shared = MoMSidecarStore()

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var loadFailure: String?
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private let read: (URL) throws -> Data
    private var records: [String: MoMSidecar] = [:]

    nonisolated static func defaultFileURL() -> URL? {
        URL.applicationSupportDirectory
            .appendingPathComponent("Manent/MinutesOfMeeting.json")
    }

    /// Pass `nil` for an in-memory store (tests). `read` is replaceable so tests can simulate a locked phone.
    init(fileURL: URL? = MoMSidecarStore.defaultFileURL(),
         read: @escaping (URL) throws -> Data = { try Data(contentsOf: $0) }) {
        self.fileURL = fileURL
        self.read = read
        loadIfNeeded()
    }

    /// Reads the file once it can be read. A read error leaves the store unloaded so the next use retries;
    /// only content that cannot be decoded marks the store corrupt.
    private func loadIfNeeded() {
        guard !isLoaded else { return }
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else {
            isLoaded = true
            return
        }
        guard let data = try? read(fileURL) else { return }
        do { records = try JSONDecoder().decode([String: MoMSidecar].self, from: data) }
        catch { loadFailure = error.localizedDescription }
        isLoaded = true
    }

    /// Throws unless the saved records are in memory and safe to change.
    private func requireWritable() throws {
        loadIfNeeded()
        guard isLoaded else { throw SidecarStoreError.unavailable("Minutes of meeting") }
        if loadFailure != nil { throw SidecarStoreError.corrupt("Minutes of meeting") }
    }

    func sidecar(for meetingID: UUID) -> MoMSidecar {
        loadIfNeeded()
        return records[meetingID.uuidString] ?? MoMSidecar()
    }

    func update(_ meetingID: UUID, _ change: (inout MoMSidecar) -> Void) throws {
        try requireWritable()
        let key = meetingID.uuidString
        let previous = records[key]
        var updated = previous ?? MoMSidecar()
        change(&updated)
        records[key] = updated
        do { try persist() }
        catch {
            records[key] = previous
            throw error
        }
    }

    /// Returns the stored reference number, creating and saving one the first time.
    /// The sequence counts the numbers already issued with the same prefix, so a number never changes afterwards.
    func referenceNumber(for meetingID: UUID, title: String, date: Date) throws -> String {
        if let existing = sidecar(for: meetingID).referenceNumber { return existing }
        let year = Calendar(identifier: .gregorian).component(.year, from: date)
        let prefix = "MOM/\(MoMReference.initials(from: title))/\(year)/"
        let used = records.values.compactMap(\.referenceNumber).filter { $0.hasPrefix(prefix) }
        var sequence = used.count + 1
        var candidate = MoMReference.format(title: title, year: year, sequence: sequence)
        while used.contains(candidate) {
            sequence += 1
            candidate = MoMReference.format(title: title, year: year, sequence: sequence)
        }
        try update(meetingID) { $0.referenceNumber = candidate }
        return candidate
    }

    func remove(meetingID: UUID) throws {
        try requireWritable()
        let key = meetingID.uuidString
        guard let previous = records.removeValue(forKey: key) else { return }
        do { try persist() }
        catch {
            records[key] = previous
            throw error
        }
    }

    func eraseAll() throws {
        let previous = records
        records.removeAll()
        do {
            if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            loadFailure = nil
            isLoaded = true
        } catch {
            records = previous
            throw error
        }
    }

    /// False while the file exists but has not been read yet, so callers never treat unread records as none.
    var isEmpty: Bool {
        loadIfNeeded()
        return isLoaded && records.isEmpty
    }

    private func persist() throws {
        guard let fileURL else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        // Readable after the first unlock, like the other meeting files, so background processing can open it.
        try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

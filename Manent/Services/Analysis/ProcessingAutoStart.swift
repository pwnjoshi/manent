import Foundation

/// Remembers which meetings were just finished from the live recording page, so the
/// processing screen starts the run by itself instead of asking for "Process Now".
/// A request is single-use and expires, so reopening a meeting later never auto-starts.
@MainActor
final class ProcessingAutoStart {
    static let shared = ProcessingAutoStart()
    private var requests: [UUID: Date] = [:]
    private init() {}

    func request(meetingID: UUID) {
        requests[meetingID] = Date()
    }

    /// Returns true once for a recent request, then forgets it.
    func consume(meetingID: UUID) -> Bool {
        guard let requestedAt = requests.removeValue(forKey: meetingID) else { return false }
        return Date().timeIntervalSince(requestedAt) < 300
    }
}

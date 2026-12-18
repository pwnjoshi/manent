import Foundation
import Observation

/// Meetings whose saved minutes are being rewritten by Reprocess Minutes. The meeting stays completed while that
/// runs, so its status cannot say so; the minutes screen reads this to show "Improving minutes…" over the drafts.
@MainActor
@Observable
public final class MinutesReprocessing {
    public static let shared = MinutesReprocessing()

    private(set) var meetingIDs: Set<UUID> = []

    init() {}

    public func contains(_ meetingID: UUID) -> Bool { meetingIDs.contains(meetingID) }

    func begin(_ meetingID: UUID) { meetingIDs.insert(meetingID) }

    func end(_ meetingID: UUID) { meetingIDs.remove(meetingID) }
}

import Foundation

/// Errors from meeting edits: a disallowed status change, a missing meeting, an empty title or a bad duration.
public enum MeetingError: LocalizedError, Sendable, Equatable {
    case invalidStateTransition(from: MeetingStatus, to: MeetingStatus)
    case meetingNotFound
    case emptyTitle
    case invalidDuration

    public var errorDescription: String? {
        switch self {
        case .invalidStateTransition(let from, let to):
            return String(localized: "Cannot transition meeting status from \(from.displayName) to \(to.displayName).")
        case .meetingNotFound:
            return String(localized: "Meeting not found.")
        case .emptyTitle:
            return String(localized: "Meeting title cannot be empty.")
        case .invalidDuration:
            return String(localized: "Meeting duration must be positive.")
        }
    }
}

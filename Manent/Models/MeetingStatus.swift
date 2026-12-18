import Foundation

/// Stored status of a meeting (scheduled, recording, processing, completed, archived) with its label, colour and icon.
public enum MeetingStatus: String, Codable, CaseIterable, Sendable {
    case scheduled = "scheduled"
    case recording = "recording"
    case processing = "processing"
    case completed = "completed"
    case archived = "archived"

    public var displayName: String {
        switch self {
        case .scheduled: return "Scheduled"
        case .recording: return "Recording"
        case .processing: return "Processing"
        case .completed: return "Completed"
        case .archived: return "Archived"
        }
    }

    public var badgeColorHex: String {
        switch self {
        case .scheduled: return "#3B82F6"  // Live Blue
        case .recording: return "#EF4444"  // Coral Red
        case .processing: return "#F59E0B" // Warm Amber
        case .completed: return "#10B981"  // Mint Green
        case .archived: return "#6B7280"   // Neutral Slate
        }
    }

    public var iconName: String {
        switch self {
        case .scheduled: return "calendar"
        case .recording: return "record.circle.fill"
        case .processing: return "gearshape.arrow.triangle.2.circlepath"
        case .completed: return "checkmark.circle.fill"
        case .archived: return "archivebox.fill"
        }
    }

    /// Whether the status may change to `next`; keeping the same status is always allowed.
    public func canTransition(to next: MeetingStatus) -> Bool {
        switch (self, next) {
        case (.scheduled, .recording), (.scheduled, .processing), (.scheduled, .archived):
            return true
        case (.recording, .processing), (.recording, .scheduled):
            return true
        case (.processing, .completed), (.processing, .recording):
            return true
        case (.completed, .archived):
            return true
        case (.archived, .completed):
            return true
        default:
            return self == next
        }
    }
}

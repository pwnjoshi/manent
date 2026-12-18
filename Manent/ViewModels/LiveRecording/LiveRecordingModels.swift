import Foundation
import SwiftData
import Observation
import OfflineEngineKit

/// Segment item displayed in the live transcript stream
public struct LiveTranscriptSegmentItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let speakerName: String
    public let text: String
    public let startTime: TimeInterval
    public let endTime: TimeInterval
    public let confidence: Float
    
    public init(
        id: UUID = UUID(),
        speakerName: String,
        text: String,
        startTime: TimeInterval,
        endTime: TimeInterval,
        confidence: Float = 1.0
    ) {
        self.id = id
        self.speakerName = speakerName
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.confidence = confidence
    }
}

/// Note item captured during live recording
public struct NoteItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let text: String
    public let timestamp: TimeInterval
    public let isFlagged: Bool
    
    public init(id: UUID = UUID(), text: String, timestamp: TimeInterval, isFlagged: Bool = false) {
        self.id = id
        self.text = text
        self.timestamp = timestamp
        self.isFlagged = isFlagged
    }
}

/// Bookmark item flagged during live recording
public struct BookmarkItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: TimeInterval
    
    public init(id: UUID = UUID(), timestamp: TimeInterval) {
        self.id = id
        self.timestamp = timestamp
    }
}

/// Speaker item for live speaker switching
public struct SpeakerItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let colorHex: String
    
    public init(id: UUID = UUID(), name: String, colorHex: String = "#3B82F6") {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

/// Photo item attached during live recording
public struct PhotoAttachmentItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let url: URL
    public let timestamp: TimeInterval
    public let isCompressed: Bool
    
    public init(id: UUID = UUID(), url: URL, timestamp: TimeInterval, isCompressed: Bool = false) {
        self.id = id
        self.url = url
        self.timestamp = timestamp
        self.isCompressed = isCompressed
    }
}

/// One note or photo captured during the current recording, shown in the live
/// "Notes & photos" list. `id` matches the persisted `Note.id`.
public struct LiveCaptureItem: Identifiable, Sendable, Equatable {
    /// Whether the item is a typed note or a photo.
    public enum Kind: Sendable, Equatable { case note, photo }
    public let id: UUID
    public let kind: Kind
    public var text: String
    public let timestamp: TimeInterval
    public let photoURL: URL?

    public init(id: UUID, kind: Kind, text: String, timestamp: TimeInterval, photoURL: URL? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.timestamp = timestamp
        self.photoURL = photoURL
    }
}

/// System audio interruption type
public enum InterruptionType: Sendable, Equatable {
    case began
    case ended
}

/// Optional persistence seam used by tests and alternate local stores. The
/// default path continues to save through the injected SwiftData context.
@MainActor
public protocol RecordingMeetingSaving: AnyObject {
    func saveRecording(meeting: Meeting, audioURL: URL, duration: TimeInterval) throws
}

/// Failure to save the meeting record after recording; the audio file itself is kept.
public enum RecordingSaveError: LocalizedError {
    case persistenceFailed(String)

    public var errorDescription: String? {
        switch self {
        case .persistenceFailed(let reason):
            return String(localized: "The audio is safe on this iPhone, but the meeting could not be saved: \(reason)")
        }
    }
}

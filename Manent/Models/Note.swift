import Foundation
import SwiftData

/// A note or bookmark taken during a meeting, stamped with its time in the recording.
@Model
public final class Note: Identifiable {
    @Attribute(.unique) public var id: UUID
    public var content: String
    public var timestamp: TimeInterval
    public var createdAt: Date
    public var imageAttachmentPath: String?
    public var isBookmark: Bool
    
    // Relationships
    public var meeting: Meeting?
    
    public init(
        id: UUID = UUID(),
        content: String,
        timestamp: TimeInterval = 0,
        createdAt: Date = Date(),
        imageAttachmentPath: String? = nil,
        isBookmark: Bool = false,
        meeting: Meeting? = nil
    ) {
        self.id = id
        self.content = content
        self.timestamp = timestamp
        self.createdAt = createdAt
        self.imageAttachmentPath = imageAttachmentPath
        self.isBookmark = isBookmark
        self.meeting = meeting
    }
    
    public var formattedTimestamp: String { Formatters.timecode(timestamp) }
    
    public var hasImage: Bool {
        imageAttachmentPath != nil
    }
}

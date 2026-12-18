import Foundation
import SwiftData

/// One timed stretch of transcript text with its speaker, recognition confidence and edit flag.
@Model
public final class TranscriptSegment: Identifiable {
    @Attribute(.unique) public var id: UUID
    public var text: String
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var confidence: Float
    public var isEdited: Bool
    public var sequenceIndex: Int?
    
    // Relationships
    public var meeting: Meeting?
    
    @Relationship(deleteRule: .nullify, inverse: \Speaker.transcriptSegments)
    public var speaker: Speaker?
    
    public init(
        id: UUID = UUID(),
        text: String,
        startTime: TimeInterval,
        endTime: TimeInterval,
        confidence: Float = 1.0,
        isEdited: Bool = false,
        speaker: Speaker? = nil,
        meeting: Meeting? = nil,
        sequenceIndex: Int? = nil
    ) {
        self.id = id
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.confidence = confidence
        self.isEdited = isEdited
        self.sequenceIndex = sequenceIndex
        self.speaker = speaker
        self.meeting = meeting
    }
    
    public var duration: TimeInterval {
        max(0, endTime - startTime)
    }
    
    public var formattedStartTime: String { Formatters.timecode(startTime) }

    public var formattedEndTime: String { Formatters.timecode(endTime) }
    
    public var formattedTimeRange: String {
        "\(formattedStartTime) - \(formattedEndTime)"
    }
    
    public var speakerDisplayName: String {
        speaker?.name ?? "Unknown Speaker"
    }
    
    public var speakerName: String {
        speaker?.name ?? "Speaker 1"
    }
    
    public func updateText(_ newText: String) {
        self.text = newText
        self.isEdited = true
    }
}

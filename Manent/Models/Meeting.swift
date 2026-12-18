import Foundation
import SwiftData
import OfflineEngineKit

// MARK: - Meeting SwiftData Entity
/// A recorded or scheduled meeting with its audio, transcript, speakers, minutes, notes and action items.
@Model
public final class Meeting: Identifiable {
    @Attribute(.unique) public var id: UUID
    public var title: String
    public var createdAt: Date
    public var scheduledStartTime: Date?
    public var duration: TimeInterval
    public var statusRaw: String
    public var audioFileURL: URL?
    public var audioRelativePath: String?
    public var audioQualityRaw: String
    public var isFavorite: Bool
    public var templateName: String?
    /// Stable local series identity, independent of display titles and templates.
    public var seriesID: UUID?
    public var seriesName: String?
    /// Additive optional storage preserves existing installations during migration.
    public var offlineAnalysisData: Data?
    public var reviewedTaskIDsData: Data?
    public var analysisState: String?
    public var minutesNeedFinalization: Bool?
    public var agendaText: String?
    public var absentParticipantIDs: [UUID]?
    public var analysisTimezone: String?
    
    // Relationships
    @Relationship(deleteRule: .nullify, inverse: \Folder.meetings)
    public var folder: Folder?
    
    @Relationship(deleteRule: .nullify, inverse: \Tag.meetings)
    public var tags: [Tag]
    
    /// Finalized live recognition retained as comparison evidence for this recording.
    /// The saved transcript and its edits are stored separately.
    public var liveCaptionEvidenceData: Data? = nil

    @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.meeting)
    public var transcriptSegments: [TranscriptSegment]
    
    @Relationship(deleteRule: .cascade, inverse: \Summary.meeting)
    public var summary: Summary?
    
    @Relationship(deleteRule: .cascade, inverse: \ActionItem.meeting)
    public var actionItems: [ActionItem]
    
    @Relationship(deleteRule: .cascade, inverse: \Note.meeting)
    public var notes: [Note]
    
    @Relationship(deleteRule: .nullify, inverse: \Speaker.meetings)
    public var participants: [Speaker]
    
    // Enum accessors
    public var status: MeetingStatus {
        get { MeetingStatus(rawValue: statusRaw) ?? .scheduled }
        set { statusRaw = newValue.rawValue }
    }
    
    public var audioQuality: AudioQuality {
        get { AudioQuality(rawValue: audioQualityRaw) ?? .standard }
        set { audioQualityRaw = newValue.rawValue }
    }
    
    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        scheduledStartTime: Date? = nil,
        duration: TimeInterval = 0,
        status: MeetingStatus = .scheduled,
        audioFileURL: URL? = nil,
        audioQuality: AudioQuality = .standard,
        isFavorite: Bool = false,
        templateName: String? = nil,
        folder: Folder? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.scheduledStartTime = scheduledStartTime
        self.duration = duration
        self.statusRaw = status.rawValue
        self.audioFileURL = audioFileURL
        self.audioRelativePath = Self.relativeAudioPath(for: audioFileURL)
        self.audioQualityRaw = audioQuality.rawValue
        self.isFavorite = isFavorite
        self.templateName = templateName
        self.folder = folder
        self.tags = []
        self.transcriptSegments = []
        self.summary = nil
        self.actionItems = []
        self.notes = []
        self.participants = []
    }
    
    // Helper Methods & Computed Properties
    public var formattedDuration: String { Formatters.clock(duration, padHours: true) }
    
    private static let cachedDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
    
    public var formattedDate: String {
        let date = scheduledStartTime ?? createdAt
        return Self.cachedDateFormatter.string(from: date)
    }
    
    public var fullTranscriptText: String {
        orderedTranscriptSegments
            .map { segment in
                let speakerName = Speaker.displayName(of: segment.speaker)
                return "[\(segment.formattedStartTime)] \(speakerName): \(segment.text)"
            }
            .joined(separator: "\n")
    }

    public var orderedTranscriptSegments: [TranscriptSegment] {
        transcriptSegments.enumerated().sorted { left, right in
            if left.element.startTime != right.element.startTime {
                return left.element.startTime < right.element.startTime
            }
            let lhs = left.element.sequenceIndex ?? left.offset
            let rhs = right.element.sequenceIndex ?? right.offset
            return lhs == rhs ? left.offset < right.offset : lhs < rhs
        }.map(\.element)
    }
    
    public var pendingActionItemsCount: Int {
        actionItems.filter { !$0.isCompleted }.count
    }
    
    public var completedActionItemsCount: Int {
        actionItems.filter { $0.isCompleted }.count
    }
    
    public var hasAudio: Bool {
        audioFileURL != nil
    }

    /// Keep the original URL for compatibility, but locate saved recordings
    /// relative to today's sandbox after an app update relocates its container.
    public var resolvedAudioFileURL: URL? {
        guard let stored = audioFileURL, stored.isFileURL else { return nil }
        if FileManager.default.fileExists(atPath: stored.path) { return stored }
        let documents = URL.documentsDirectory
        func relocated(_ relative: String) -> URL? {
            guard !relative.hasPrefix("/"), !relative.split(separator: "/").contains("..") else { return nil }
            let root = documents.standardizedFileURL.resolvingSymlinksInPath()
            let candidate = root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
            guard candidate.path.hasPrefix(root.path + "/"),
                  FileManager.default.fileExists(atPath: candidate.path) else { return nil }
            return candidate
        }
        if let relative = audioRelativePath, stored.path.hasSuffix("/" + relative),
           let current = relocated(relative) { return current }
        // Recover legacy iOS app-container URLs, never unrelated provider URLs.
        if stored.path.contains("/Containers/Data/Application/"),
           let marker = stored.path.range(of: "/Documents/", options: .backwards),
           let current = relocated(String(stored.path[marker.upperBound...])) { return current }
        // The caller/AVFoundation still reports genuinely missing files normally.
        return stored
    }

    public func setAudioFileURL(_ url: URL?) {
        audioFileURL = url
        audioRelativePath = Self.relativeAudioPath(for: url)
    }

    private static func relativeAudioPath(for url: URL?) -> String? {
        guard let url, url.isFileURL else { return nil }
        let root = URL.documentsDirectory
            .standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasPrefix(root) else { return nil }
        return String(path.dropFirst(root.count))
    }
    
    public var namedAttendees: [Speaker] {
        participants.filter { $0.name != $0.recordingVoiceLabel }
    }

    public func addParticipant(_ speaker: Speaker) {
        if !participants.contains(where: { $0.id == speaker.id }) {
            participants.append(speaker)
        }
    }
    
    public func removeParticipant(_ speaker: Speaker) {
        participants.removeAll { $0.id == speaker.id }
    }
    
    public func toggleFavorite() {
        isFavorite.toggle()
    }
    
    public func canTransition(to next: MeetingStatus) -> Bool {
        status.canTransition(to: next)
    }
    
    public func transition(to next: MeetingStatus) throws {
        guard canTransition(to: next) else {
            throw MeetingError.invalidStateTransition(from: status, to: next)
        }
        status = next
    }
    
    public func addTranscriptSegment(_ segment: TranscriptSegment) {
        segment.meeting = self
        transcriptSegments.append(segment)
    }
    
    public func addActionItem(_ item: ActionItem) {
        item.meeting = self
        actionItems.append(item)
    }
    
    public func addNote(_ note: Note) {
        note.meeting = self
        notes.append(note)
    }
}

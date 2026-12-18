import Foundation
import SwiftData
import Observation
import OfflineEngineKit

public typealias LocalQuestionAnswerer = @Sendable (String, [AnalysisTurn]) async throws -> [SupportedPoint]

/// ViewModel coordinating meeting detail tabs, playback synchronization, transcript editing, AI Q&A, and exports
@Observable
@MainActor
public final class MeetingDetailViewModel {
    let questionAnswerer: LocalQuestionAnswerer
    var questionTask: Task<Void, Never>?
    public var isAnsweringQuestion = false
    public var isSyncingReminders = false
    /// Set when a record edit made through this view model could not be saved. The view shows it and clears it.
    public var mutationError: String?
    public var meeting: Meeting?
    public var selectedTab: MeetingDetailTab = .summary
    
    public var headerTitle: String {
        meeting?.title ?? "Meeting Detail"
    }
    
    public var headerDurationText: String {
        meeting?.formattedDuration ?? "00:00"
    }
    
    public var statusBadgeTitle: String {
        meeting?.status.displayName ?? "Scheduled"
    }
    
    public var statusBadgeColorHex: String {
        meeting?.status.badgeColorHex ?? "#3B82F6"
    }
    
    public var availableToolbarActions: [MeetingDetailAction] = [.exportMinutes, .share, .rename, .delete]
    
    public var summary: Summary? {
        meeting?.summary
    }
    
    public var summaryText: String {
        summary?.executiveSummary ?? ""
    }
    
    public var keyDiscussionPoints: [String] {
        summary?.keyPoints ?? []
    }
    
    public var keyDecisions: [String] {
        summary?.keyDecisions ?? []
    }
    
    private var internalSegments: [TranscriptSegment]? = nil
    
    public var transcriptSegments: [TranscriptSegment] {
        get {
            if let custom = internalSegments {
                return custom
            }
            return meeting?.orderedTranscriptSegments ?? []
        }
        set {
            internalSegments = newValue
        }
    }
    
    public var filteredTranscriptSegments: [TranscriptSegment] = []
    public var activeSegmentId: UUID? = nil

    public var actionItems: [ActionItem] {
        meeting?.actionItems ?? []
    }

    /// The categorized record (summary, agenda, attendees, discussion, decisions, actions, open issues),
    /// always derived from the live models and the decided-by sidecar.
    public var minutesContent: MeetingMinutesContent? {
        guard let meeting else { return nil }
        return MeetingMinutesContent.make(from: meeting, record: services.records.record(for: meeting.id))
    }
    
    public var notes: [Note] {
        meeting?.notes ?? []
    }
    
    private static var sessionPlaybackRate: Float = 1.0
    
    public var playbackRate: Float {
        get {
            playbackService?.playbackRate ?? Self.sessionPlaybackRate
        }
        set {
            Self.sessionPlaybackRate = newValue
            playbackService?.playbackRate = newValue
        }
    }
    
    var _isPlayingInternal: Bool = false
    @ObservationIgnored var hasLoadedAudio = false
    public var isPlaying: Bool {
        get { playbackService?.isPlaying ?? _isPlayingInternal }
        set {
            _isPlayingInternal = newValue
            if newValue {
                startPlayback()
            } else {
                playbackService?.pause()
            }
        }
    }
    
    public var playbackTime: TimeInterval = 0.0
    
    public var currentPlayheadTime: TimeInterval {
        playbackService?.currentTime ?? playbackTime
    }
    
    public var totalDuration: TimeInterval {
        meeting?.duration ?? 300.0
    }
    
    public var playbackProgressRatio: Double {
        guard totalDuration > 0 else { return 0.0 }
        return playbackTime / totalDuration
    }
    
    public var currentTimeFormatted: String {
        formatTimestamp(playbackTime)
    }
    
    public var remainingTimeFormatted: String {
        let remaining = max(0.0, totalDuration - playbackTime)
        return "-" + formatTimestamp(remaining)
    }
    
    public var audioMissingMessage: String = "Audio recording file is unavailable."
    public var isShowingAudioMissingAlert: Bool = false
    
    public var emptySummaryPlaceholder: String = "Summary not yet generated."
    public var hasEmptySummary: Bool {
        guard let s = meeting?.summary else { return true }
        return s.executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var aiChatHistory: [(prompt: String, response: AIAnswerResponse)] = []
    
    var modelContext: ModelContext?
    let playbackService: AudioPlaybackServiceProtocol?
    let exportService: ExportServiceProtocol?
    private let remindersService: RemindersSyncServiceProtocol?
    /// The services from the app's composition root.
    @ObservationIgnored let services: AppEnvironment
    
    init(
        meeting: Meeting? = nil,
        meetingId: UUID? = nil,
        modelContext: ModelContext? = nil,
        playbackService: AudioPlaybackServiceProtocol? = nil,
        exportService: ExportServiceProtocol? = nil,
        remindersService: RemindersSyncServiceProtocol? = nil,
        questionAnswerer: LocalQuestionAnswerer? = nil,
        services: AppEnvironment = .live
    ) {
        self.meeting = meeting
        self.services = services
        let pipeline = services.pipeline
        self.questionAnswerer = questionAnswerer ?? { question, turns in
            try await pipeline.answer(question: question, turns: turns, model: VidurModel.selected)
        }
        self.modelContext = modelContext
        self.playbackService = playbackService ?? AudioPlaybackService()
        self.exportService = exportService ?? ExportService(records: services.records)
        self.remindersService = remindersService
        
        self.playbackRate = Self.sessionPlaybackRate
        
        if self.meeting == nil, let context = modelContext, let id = meetingId {
            var desc = FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == id })
            desc.fetchLimit = 1
            self.meeting = try? context.fetch(desc).first
        }
        
        // Audio is loaded by `prepareAudio()`, not here: SwiftUI can build this model on every redraw of the
        // parent, and loading reconfigures the shared audio session, which must not happen during a recording.
    }

    /// The player with the meeting's audio loaded; seeking an unloaded player would be lost on the later load.
    var loadedPlayer: AudioPlaybackServiceProtocol? {
        prepareAudio()
        return playbackService
    }

    /// Loads the meeting's audio into the player once. Call it when the screen appears and before playing.
    public func prepareAudio() {
        guard !hasLoadedAudio, let audioURL = meeting?.resolvedAudioFileURL else { return }
        do {
            try playbackService?.loadAudio(url: audioURL)
            hasLoadedAudio = true
        } catch {
            // Left unloaded; the next play attempt tries again and reports a missing file.
        }
    }
    
    public func loadMeeting() {
        if let meeting = meeting {
            self.transcriptSegments = meeting.orderedTranscriptSegments
        }
    }
    
    public func selectTab(_ tab: MeetingDetailTab) {
        selectedTab = tab
    }
    
    public func renameMeeting(newTitle: String) throws {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let meeting, !title.isEmpty, meeting.title != title else { return }
        let previousTitle = meeting.title
        meeting.title = title
        do { try modelContext?.save() }
        catch {
            meeting.title = previousTitle
            throw error
        }
    }
    
    public func generateCopyableSummaryText() -> String {
        guard summary != nil, let content = minutesContent else { return "No summary available." }
        return Self.formattedMinutes(content)
    }

    /// Plain categorized minutes text. Suggested tasks that were not accepted are left out. Like the PDF and text
    /// exports it has no standalone discussion or open-issue list; the executive summary covers both.
    static func formattedMinutes(_ content: MeetingMinutesContent) -> String {
        var blocks: [String] = []
        func add(_ heading: String, _ lines: [String]) {
            guard !lines.isEmpty else { return }
            blocks.append("\(heading):\n" + lines.map { "- \($0)" }.joined(separator: "\n"))
        }
        if !content.summary.isEmpty { blocks.append("Executive Summary:\n\(content.summary)") }
        add("Agenda", content.agenda)
        add(content.hasAttendanceRecord ? "Present" : "Attendees", content.present.map(\.label))
        add("Absent", content.absent.map(\.label))
        add("Key Decisions", content.decisions.map { content.decisionLine($0) })
        var actionLines: [String] = []
        for action in content.actions {
            let mark = action.isCompleted ? "x" : " "
            var line = "[\(mark)] \(action.title) (Owner: \(action.ownerName)"
            if let due = action.dueText { line += ", Due: \(due)" }
            actionLines.append(line + ")")
        }
        add("Action Items", actionLines)
        return blocks.joined(separator: "\n\n")
    }
    
    public func syncReviewedTasksToReminders() async throws {
        guard !isSyncingReminders, let meeting else { return }
        let items = meeting.actionItems.filter { !$0.isCompleted }
        guard !items.isEmpty else { return }
        isSyncingReminders = true
        defer { isSyncingReminders = false }
        let service = remindersService ?? SystemRemindersSyncService()
        let ids = try await service.syncActionItems(items, toList: Brand.remindersListName)
        guard ids.count == items.count else {
            throw OfflineError.unavailable("Some confirmed tasks could not be synced. Please retry.")
        }
        for (item, id) in zip(items, ids) { item.reminderIdentifier = id }
        try modelContext?.save()
    }

    public func deleteMeeting() async throws {
        guard let meeting, let modelContext else { return }
        playbackService?.stop()
        _ = try await services.deletionCoordinator(modelContext: modelContext).deleteMeeting(meeting)
    }
    
    public func setPlaybackRate(_ rate: Float) {
        self.playbackRate = rate
    }
    
}

import Foundation
import SwiftData
import Observation
import AVFoundation

/// ViewModel managing meeting creation, scheduling, template selection, and audio import
@Observable
@MainActor
public final class MeetingSetupViewModel {
    public var isSheetPresented: Bool = false
    public var isFormOpen: Bool = false
    public var availableSetupOptions: [SetupOption] = [.quickStart, .schedule, .importAudio]
    public var currentWorkflow: SetupWorkflow = .launcher
    
    public var title: String = ""
    public var startDate: Date = Date().addingTimeInterval(3600)
    /// User-supplied date of imported audio; nil preserves the existing default.
    public var importedRecordingDate: Date?
    public var importedSeriesID: UUID?
    public var importedSeriesName: String?
    public var scheduledSeriesID: UUID?
    public var scheduledSeriesName: String?
    /// The earlier recorded meeting this one follows up on. Not stored on its own: saving writes the
    /// shared series (`scheduledSeriesID` / `scheduledSeriesName`) onto both meetings.
    public var followsUpOn: Meeting?
    /// "Important" in the UI. Saved in `Meeting.isFavorite`.
    public var isImportant: Bool = false
    // MARK: Preparation
    public var variant: MeetingPrepVariant = .newMeeting
    /// Repeat choice; nil means Never.
    public var recurrence: MeetingRecurrence?
    public var coordinatorID: UUID?
    /// Completed meeting a follow-up is planned from.
    public var followUpSource: Meeting?
    public var carryOverOpenActions: Bool = true
    /// Set when a calendar write failed after the meeting itself was saved.
    public var calendarSyncMessage: String?
    @ObservationIgnored public var prepStore: MeetingPrepStore = .shared
    @ObservationIgnored public var calendarService: CalendarServicing = AppleCalendarService.shared

    /// Uses the app environment's meeting prep store and calendar instead of the shared defaults.
    @discardableResult
    func use(_ services: AppEnvironment) -> MeetingSetupViewModel {
        prepStore = services.meetingPrep
        calendarService = services.calendar
        return self
    }
    @ObservationIgnored var baselineSignature: String?
    public var endDate: Date = Date().addingTimeInterval(5400)
    public var agendaText: String = ""
    public var agenda: String {
        get { agendaText }
        set { agendaText = newValue }
    }
    
    public var participants: [Speaker] = []
    public var availableTemplates: [MeetingTemplate] = []
    public var selectedTemplate: MeetingTemplateType? = .general
    
    public var selectedFolder: Folder? = nil
    public var selectedTags: [Tag] = []
    public var defaultAudioQuality: AudioQuality = .standard
    
    public var hasImportError: Bool = false
    public var importErrorMessage: String? = nil
    public var errorMessage: String? = nil
    
    // Warnings & Confirmations
    public var isShowingTemplateOverwriteConfirmation: Bool = false
    public var pendingTemplateSwitch: MeetingTemplateType? = nil
    
    public var onNavigateToRecording: ((UUID) -> Void)? = nil
    public var simulatedAudioDuration: TimeInterval? = nil
    public var shouldSimulateCorruptFile: Bool = false
    
    var modelContext: ModelContext?
    private var ownedContainer: ModelContainer?
    let transcriptionService: SpeechTranscriptionServiceProtocol?
    private let audioRecordingService: AudioRecordingServiceProtocol?
    private let temporaryDirectory: URL
    
    public var areDatesValid: Bool {
        startDate < endDate
    }
    
    public var dateValidationError: String? {
        areDatesValid ? nil : "End time must be after start time."
    }
    
    public var hasPastDateWarning: Bool {
        startDate < Date()
    }
    
    public var pastDateWarningMessage: String? {
        hasPastDateWarning ? "Scheduled time is in the past." : nil
    }
    
    public var isDurationExcessive: Bool {
        endDate.timeIntervalSince(startDate) > 86400
    }
    
    public var durationExcessiveWarning: String? {
        isDurationExcessive ? "Meeting duration exceeds 24 hours." : nil
    }
    
    public var isParticipantLimitReached: Bool {
        participants.count >= 50
    }
    
    public var isFormValid: Bool {
        areDatesValid
    }
    
    public init(
        modelContext: ModelContext? = nil,
        transcriptionService: SpeechTranscriptionServiceProtocol? = nil,
        audioRecordingService: AudioRecordingServiceProtocol? = nil,
        temporaryDirectory: URL? = nil
    ) {
        self.modelContext = modelContext
        self.transcriptionService = transcriptionService
        self.audioRecordingService = audioRecordingService
        self.temporaryDirectory = temporaryDirectory ?? FileManager.default.temporaryDirectory
        
        if modelContext == nil {
            if let container = try? ModelContainerFactory.createInMemoryContainer() {
                self.ownedContainer = container
                self.modelContext = container.mainContext
            }
        }
        
        populateDefaultTemplates()
        resetTemplateSelection()
    }
    
    public func setModelContext(_ context: ModelContext?) {
        guard let context = context else { return }
        self.modelContext = context
    }
    
    private func populateDefaultTemplates() {
        availableTemplates = [
            MeetingTemplate(
                name: "Team Standup",
                description: "Quick daily sync on progress, blockers, and deliverables.",
                iconName: "person.3.fill",
                defaultAgenda: MeetingTemplateType.standup.defaultAgenda
            ),
            MeetingTemplate(
                name: "1-on-1 Review",
                description: "Manager and direct report check-in and goal alignment.",
                iconName: "person.2.fill",
                defaultAgenda: MeetingTemplateType.oneOnOne.defaultAgenda
            ),
            MeetingTemplate(
                name: "Client Sales",
                description: "Customer discovery, product demo, and commercial alignment.",
                iconName: "briefcase.fill",
                defaultAgenda: MeetingTemplateType.clientSales.defaultAgenda
            ),
            MeetingTemplate(
                name: "Brainstorm",
                description: "Collaborative ideation and architectural discussion.",
                iconName: "cpu",
                defaultAgenda: MeetingTemplateType.brainstorm.defaultAgenda
            ),
            MeetingTemplate(
                name: "General",
                description: "Standard meeting format with discussion and action items.",
                iconName: "doc.text",
                defaultAgenda: MeetingTemplateType.general.defaultAgenda
            )
        ]
    }

    public func presentSheet() {
        isSheetPresented = true
        currentWorkflow = .launcher
    }
    
    public func dismissSheet() {
        isSheetPresented = false
        isFormOpen = false
        currentWorkflow = .launcher
        title = ""
        agendaText = ""
        recurrence = nil
        coordinatorID = nil
        followUpSource = nil
        followsUpOn = nil
        scheduledSeriesID = nil
        scheduledSeriesName = nil
        isImportant = false
        variant = .newMeeting
        participants.removeAll()
        selectedTemplate = .general
        selectedFolder = nil
        selectedTags.removeAll()
        errorMessage = nil
        hasImportError = false
        importErrorMessage = nil
        simulatedAudioDuration = nil
        shouldSimulateCorruptFile = false
    }

    public func selectSetupOption(_ option: SetupOption) {
        switch option {
        case .quickStart:
            currentWorkflow = .quickMeeting
        case .schedule:
            currentWorkflow = .scheduleForm
            isFormOpen = true
        case .importAudio:
            currentWorkflow = .audioImport
        }
    }
    
}

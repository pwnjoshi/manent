import SwiftUI
import SwiftData
import OfflineEngineKit

/// The app's composition root: the one place that decides which shared services the app runs with.
///
/// `ManentApp` builds it once and passes it down with `.environment(\.appEnvironment, …)`. Views read
/// their services from the environment instead of reaching for `.shared` singletons themselves. The
/// `.shared` accessors stay as thin defaults so tests and helpers that build services directly still work.
@MainActor
final class AppEnvironment {
    /// Runs transcription, speaker separation and minutes on the device.
    let pipeline: MeetingAnalysisPipeline
    /// Durable analysis job records (stage, failure, profiles).
    let jobs: AnalysisJobStore
    /// Installs, checks and removes the offline model files.
    let models: OfflineModelStore
    /// Saved minutes, people, decisions and shares for each meeting.
    let records: MeetingRecordStore
    /// Meetings just finished from the live recording page that should start processing by themselves.
    let autoStart: ProcessingAutoStart
    /// The foreground run that keeps analysing after the person leaves the app.
    let continuedRun: ContinuedAnalysisRun
    /// Per-meeting review checklist and finalisation state.
    let reviewStates: ReviewStateStore
    /// Minutes approvals requested from and given by attendees.
    let approvals: MinutesApprovalStore
    /// Edits to the minutes document (chairperson, leave granted, wording) kept beside the meeting.
    let momSidecars: MoMSidecarStore
    /// Minutes Studio layouts, letterhead and per-meeting document settings.
    let minutesStudio: MinutesStudioStore
    /// Remembered voices used to name speakers in later meetings.
    let voiceProfiles: VoiceProfileStore
    /// Replies people sent to tasks assigned to them.
    let taskResponses: TaskResponseStore
    /// When each task was completed or reopened.
    let actionHistory: ActionCompletionHistory
    /// The signature added to shared minutes.
    let signatures: SignatureStore
    /// Vidur answer settings and question history.
    let vidurPreferences: VidurPreferences
    /// Open Vidur conversations, kept while the app runs.
    let vidurSessions: VidurSessionStore
    /// Whether the device is online, for model downloads.
    let connectivity: ConnectivityMonitor
    /// Planning details (recurrence, coordinator, calendar event) for scheduled meetings.
    let meetingPrep: MeetingPrepStore
    /// The Apple Calendar connection for scheduled meetings.
    let calendar: AppleCalendarService
    /// The on-device model that answers Vidur questions.
    let vidurEngine: VidurAnswerEngine

    init(pipeline: MeetingAnalysisPipeline, jobs: AnalysisJobStore, models: OfflineModelStore,
         records: MeetingRecordStore, autoStart: ProcessingAutoStart, continuedRun: ContinuedAnalysisRun,
         reviewStates: ReviewStateStore, approvals: MinutesApprovalStore, momSidecars: MoMSidecarStore,
         minutesStudio: MinutesStudioStore, voiceProfiles: VoiceProfileStore, taskResponses: TaskResponseStore,
         actionHistory: ActionCompletionHistory, signatures: SignatureStore, vidurPreferences: VidurPreferences,
         vidurSessions: VidurSessionStore, connectivity: ConnectivityMonitor, meetingPrep: MeetingPrepStore,
         calendar: AppleCalendarService, vidurEngine: VidurAnswerEngine) {
        self.pipeline = pipeline
        self.jobs = jobs
        self.models = models
        self.records = records
        self.autoStart = autoStart
        self.continuedRun = continuedRun
        self.reviewStates = reviewStates
        self.approvals = approvals
        self.momSidecars = momSidecars
        self.minutesStudio = minutesStudio
        self.voiceProfiles = voiceProfiles
        self.taskResponses = taskResponses
        self.actionHistory = actionHistory
        self.signatures = signatures
        self.vidurPreferences = vidurPreferences
        self.vidurSessions = vidurSessions
        self.connectivity = connectivity
        self.meetingPrep = meetingPrep
        self.calendar = calendar
        self.vidurEngine = vidurEngine
    }

    /// The services the shipping app runs with. This is the only place the app's `.shared` instances are gathered.
    static let live = AppEnvironment(
        pipeline: .shared, jobs: .shared, models: .shared, records: .shared, autoStart: .shared,
        continuedRun: .shared, reviewStates: .shared, approvals: .shared, momSidecars: .shared,
        minutesStudio: .shared, voiceProfiles: .shared, taskResponses: .shared, actionHistory: .shared,
        signatures: .shared, vidurPreferences: .shared, vidurSessions: .shared, connectivity: .shared,
        meetingPrep: .shared, calendar: .shared, vidurEngine: .shared)

    /// An analysis coordinator wired to this environment's pipeline, job, model and record stores.
    func analysisCoordinator(context: ModelContext) -> AnalysisCoordinator {
        AnalysisCoordinator(context: context, jobs: jobs, pipeline: pipeline, models: models,
                            records: records, reprocessor: pipeline, voiceProfiles: voiceProfiles)
    }

    /// A deletion coordinator that erases this environment's stores.
    func deletionCoordinator(modelContext: ModelContext) -> DeletionCoordinator {
        DeletionCoordinator(context: modelContext, inventory: .live(), defaults: .standard,
                            meetingRecords: records, taskResponses: taskResponses, minutesStudio: minutesStudio,
                            meetingPrep: meetingPrep, approvals: approvals, vidur: vidurPreferences, jobs: jobs,
                            reviewStates: reviewStates, momSidecars: momSidecars, voiceProfiles: voiceProfiles,
                            actionHistory: actionHistory, pipeline: pipeline, signatures: signatures)
    }
}

private struct AppEnvironmentKey: EnvironmentKey {
    /// Views outside the app's hierarchy (previews, rendered images) fall back to the live services.
    /// SwiftUI reads environment values on the main actor.
    static var defaultValue: AppEnvironment { MainActor.assumeIsolated { AppEnvironment.live } }
}

extension EnvironmentValues {
    /// The services `ManentApp` built for this window.
    var appEnvironment: AppEnvironment {
        get { self[AppEnvironmentKey.self] }
        set { self[AppEnvironmentKey.self] = newValue }
    }
}

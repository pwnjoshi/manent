import Foundation

/// Raised when a per-meeting sidecar file cannot be read, so deletion stops instead of guessing.
public enum SidecarStoreError: LocalizedError, Equatable {
    case corrupt(String)
    /// The file exists but cannot be read yet, usually because iPhone has not been unlocked since it started.
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .corrupt(let name): return "\(name) is unreadable. It was preserved rather than partially deleting unrelated records."
        case .unavailable(let name): return "\(name) cannot be opened until iPhone is unlocked. Unlock it and try again."
        }
    }
}

/// Common lifecycle contract for per-meeting JSON/defaults stores.
@MainActor
public protocol MeetingSidecarStore: AnyObject {
    func remove(meetingID: UUID) throws
    func eraseAll() throws
}

extension MeetingRecordStore: MeetingSidecarStore {}
extension MeetingPrepStore: MeetingSidecarStore {}
extension MinutesApprovalStore: MeetingSidecarStore {}
extension MinutesStudioStore: MeetingSidecarStore {}
extension MoMSidecarStore: MeetingSidecarStore {}

/// The allowlisted locations and defaults keys that can contain private user content.
/// `OfflineIntelligence/Models` is intentionally absent from every deletion list.
public struct UserContentInventory: Sendable {
    public let documentsRoot: URL
    public let applicationSupportRoot: URL
    public let temporaryRoot: URL
    public let journalURL: URL

    public init(documentsRoot: URL, applicationSupportRoot: URL, temporaryRoot: URL, journalURL: URL? = nil) {
        self.documentsRoot = documentsRoot
        self.applicationSupportRoot = applicationSupportRoot
        self.temporaryRoot = temporaryRoot
        self.journalURL = journalURL ?? applicationSupportRoot
            .appendingPathComponent("ManentDeletion", isDirectory: true)
            .appendingPathComponent("deletion-v1.json")
    }

    public static func live(fileManager: FileManager = .default) -> Self {
        let documents = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return Self(documentsRoot: documents, applicationSupportRoot: support,
                    temporaryRoot: fileManager.temporaryDirectory)
    }

    public static let privateDefaultsKeys = [
        PersistenceKeys.userProfile, PersistenceKeys.workspaceName, PersistenceKeys.onboardingCompleted,
        PersistenceKeys.localInboxReadIDs, PersistenceKeys.meetingPrep, PersistenceKeys.calendarConnected,
        PersistenceKeys.vidurAnswerLength, PersistenceKeys.vidurSearchScope, PersistenceKeys.vidurShowSources,
        PersistenceKeys.vidurHistory, PersistenceKeys.legacyPendingOfflineAnalysisIDs,
        PersistenceKeys.legacyPendingOfflineAnalysisImport, PersistenceKeys.dismissedFirstMeetingTip,
        PersistenceKeys.onDeviceSpeechOnly, PersistenceKeys.themeMode, PersistenceKeys.audioBitrate,
        PersistenceKeys.noiseSuppression, PersistenceKeys.speechLocale, PersistenceKeys.savedRecordingLanguage,
        PersistenceKeys.legacyAPIKey, PersistenceKeys.voiceMemoryState
    ]

    var modelsRoot: URL {
        applicationSupportRoot.appendingPathComponent("OfflineIntelligence/Models", isDirectory: true)
    }

    func meetingDirectories(_ id: UUID) -> [URL] {
        [
            documentsRoot.appendingPathComponent("RecordingChunks/\(id.uuidString)", isDirectory: true),
            applicationSupportRoot.appendingPathComponent(
                "OfflineIntelligence/RecordingChunkPreparation-v2/\(id.uuidString)", isDirectory: true)
        ]
    }

    var recordingRecoveryRoot: URL {
        applicationSupportRoot.appendingPathComponent("Manent/RecordingRecovery", isDirectory: true)
    }

    func meetingFiles(_ id: UUID) -> [URL] {
        [
            applicationSupportRoot.appendingPathComponent(
                "OfflineIntelligence/MeetingCheckpoints/\(id.uuidString).json"),
            recordingRecoveryRoot.appendingPathComponent("\(id.uuidString).json")
        ]
    }

    var eraseAllDirectories: [URL] {
        [
            documentsRoot.appendingPathComponent("Recordings", isDirectory: true),
            documentsRoot.appendingPathComponent("RecordingChunks", isDirectory: true),
            documentsRoot.appendingPathComponent("Attachments", isDirectory: true),
            documentsRoot.appendingPathComponent("BenchmarkMetrics", isDirectory: true),
            applicationSupportRoot.appendingPathComponent("OfflineIntelligence/AnalysisJobs", isDirectory: true),
            applicationSupportRoot.appendingPathComponent("OfflineIntelligence/MeetingCheckpoints", isDirectory: true),
            applicationSupportRoot.appendingPathComponent("OfflineIntelligence/RecordingChunkPreparation-v2", isDirectory: true),
            applicationSupportRoot.appendingPathComponent("MinutesStudio", isDirectory: true),
            applicationSupportRoot.appendingPathComponent("Manent", isDirectory: true),
            applicationSupportRoot.appendingPathComponent("Manent", isDirectory: true)
        ]
    }

    var eraseAllFiles: [URL] {
        [applicationSupportRoot.appendingPathComponent("MeetingRecords.json")]
    }
}

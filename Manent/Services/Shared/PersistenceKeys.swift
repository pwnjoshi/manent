import Foundation

/// Every UserDefaults key the app stores, in one place. The raw values are what existing installs
/// already wrote, so they must never change: renaming one silently drops that setting.
public enum PersistenceKeys {
    // Onboarding and profile
    public static let onboardingCompleted = "Manent_IsOnboardingCompleted"
    public static let userProfile = "Manent_UserProfile"
    public static let workspaceName = "Manent.workspaceName"
    public static let organizationDetails = "Manent.organizationDetails"
    public static let dismissedFirstMeetingTip = "Manent.dismissedFirstMeetingTip"

    // Recording and speech
    public static let onDeviceSpeechOnly = "Manent_OnDeviceSpeechOnly"
    public static let themeMode = "Manent_ThemeMode"
    public static let audioBitrate = "Manent_AudioBitrate"
    public static let noiseSuppression = "Manent_NoiseSuppression"
    public static let speechLocale = "Manent_SpeechLocale"
    public static let savedRecordingLanguage = "Manent_SavedRecordingLanguage"

    // Minutes
    public static let defaultMinutesFormat = "Manent.defaultMinutesFormat"
    public static let minutesLanguage = "Manent_MinutesLanguage"
    public static let hindiScript = "Manent_HindiScript"

    // Vidur
    public static let vidurAnswerLength = "Manent_Vidur_AnswerLength"
    public static let vidurSearchScope = "Manent_Vidur_SearchScope"
    public static let vidurShowSources = "Manent_Vidur_ShowSources"
    public static let vidurHistory = "Manent_Vidur_History"
    public static let vidurDeepAnswers = "Manent_Vidur_DeepAnswers"
    /// Settings removed in earlier versions; still cleared on launch.
    public static let legacyVidurKeys = ["Manent_Vidur_VoiceReplies", "Manent_Vidur_HeyVidur"]

    // Local data
    public static let localInboxReadIDs = "Manent_LocalInbox_ReadIDs"
    public static let meetingPrep = "manent.meetingPrep.v1"
    public static let calendarConnected = "manent.calendar.connected"

    // People and voices
    public static let voiceMemoryState = "voiceMemory.state"
    /// Followed by the meeting's UUID: one key per meeting whose voice-check reply was dismissed.
    public static let meetingReplyDismissedPrefix = "people.replyDismissed."

    // Background analysis and one-time repairs
    public static let legacyPendingOfflineAnalysisIDs = "Manent.pendingOfflineAnalysisIDs"
    public static let legacyPendingOfflineAnalysisImport = "Manent.pendingOfflineAnalysisIDs.imported-v2"
    public static let promptExampleRepair = "Manent.promptExampleRepair.v1"
    public static let copiedAgendaRepair = "Manent.copiedAgendaRepair.v1"

    /// Removed setting; the eraser still clears it from old installs.
    public static let legacyAPIKey = "Manent_APIKey"

    // Diagnostics builds only
    public static let useNemotronLiveCaptions = "UseNemotronLiveCaptions"
    public static let nemotronCaptionLabModelPath = "NemotronCaptionLabModelPath"
    public static let pinnedCaptionBenchmarkRecording = "PinnedCaptionBenchmarkRecording"
}

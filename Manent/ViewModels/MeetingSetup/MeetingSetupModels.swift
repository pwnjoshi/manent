import Foundation
import SwiftData
import Observation
import AVFoundation

/// Setup workflow options presented in the initial new meeting launcher sheet
public enum SetupOption: String, CaseIterable, Sendable {
    case quickStart = "quickStart"
    case schedule = "schedule"
    case importAudio = "importAudio"
    
    public var title: String {
        switch self {
        case .quickStart: return "Quick Start"
        case .schedule: return "Schedule Meeting"
        case .importAudio: return "Import Audio"
        }
    }
    
    public var iconName: String {
        switch self {
        case .quickStart: return "record.circle"
        case .schedule: return "calendar.badge.plus"
        case .importAudio: return "square.and.arrow.down"
        }
    }
}

/// Which layout the schedule form uses: a new meeting or a follow-up to an earlier one.
public enum MeetingPrepVariant: String, Sendable {
    case newMeeting
    case followUp
}

/// Active stage of the new meeting setup modal
public enum SetupWorkflow: String, CaseIterable, Sendable {
    case launcher = "launcher"
    case scheduleForm = "scheduleForm"
    case audioImport = "audioImport"
    case quickMeeting = "quickMeeting"
}

/// Pre-configured meeting templates
public enum MeetingTemplateType: String, CaseIterable, Sendable {
    case standup = "standup"
    case oneOnOne = "oneOnOne"
    case clientSales = "clientSales"
    case brainstorm = "brainstorm"
    case general = "general"

    public var name: String {
        switch self {
        case .standup: return "Team Standup"
        case .oneOnOne: return "1-on-1 Review"
        case .clientSales: return "Client Sales"
        case .brainstorm: return "Brainstorm"
        case .general: return "General"
        }
    }
    
    public var defaultAgenda: String {
        switch self {
        case .standup:
            return "Yesterday:\n- What did you work on?\nToday:\n- What will you work on?\nBlockers:\n- Any blockers?"
        case .oneOnOne:
            return "Wins & Progress:\n- Key achievements\nChallenges & Support:\n- What can I help with?\nCareer & Growth:\n- Development goals"
        case .clientSales:
            return "Client Pain Points:\n- Challenges faced\nProduct Demo:\n- Feature showcase\nPricing & Next Steps:\n- Commercial proposal"
        case .brainstorm:
            return "Problem Statement:\n- Goal description\nDivergent Ideas:\n- Brainstorming notes\nAction Plan:\n- Prioritized roadmap"
        case .general:
            return "Discussion Topics:\n- Key agenda points\nAction Items:\n- Next steps"
        }
    }
}

/// Errors during audio import
public enum AudioImportError: LocalizedError, Sendable, Equatable {
    case unsupportedFormat
    case emptyFile
    case corruptedFile
    case readFailed(String)
    case invalidDuration
    
    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat:
            return String(localized: "The selected audio format is not supported. Please use .m4a, .mp3, or .wav files.")
        case .emptyFile:
            return String(localized: "The audio file is empty (0 bytes).")
        case .corruptedFile:
            return String(localized: "Selected audio file is corrupt or unreadable.")
        case .readFailed(let reason):
            return String(localized: "Failed to read audio file: \(reason)")
        case .invalidDuration:
            return String(localized: "The audio file duration is invalid or zero.")
        }
    }
}

/// Meeting validation error
public enum MeetingValidationError: LocalizedError, Sendable, Equatable {
    case invalidTitle
    case invalidDateRange(String)
    
    public var errorDescription: String? {
        switch self {
        case .invalidTitle:
            return String(localized: "Meeting title cannot be empty.")
        case .invalidDateRange(let reason):
            return String(localized: "Invalid date range: \(reason)")
        }
    }
}

/// Meeting template representation for pre-populating meeting metadata
public struct MeetingTemplate: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let description: String
    public let iconName: String
    public let defaultAgenda: String
    
    public var type: MeetingTemplateType {
        MeetingTemplateType.allCases.first(where: { $0.name == name }) ?? .general
    }
    
    public init(
        id: UUID = UUID(),
        name: String,
        description: String,
        iconName: String = "doc.text",
        defaultAgenda: String = ""
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.iconName = iconName
        self.defaultAgenda = defaultAgenda
    }
}

/// Errors thrown by the meeting setup workflow
public enum MeetingSetupError: LocalizedError, Sendable {
    case invalidTitle
    case invalidDateRange(String)
    case fileNotFound(URL)
    case contextUnavailable
    
    public var errorDescription: String? {
        switch self {
        case .invalidTitle:
            return String(localized: "Meeting title cannot be empty.")
        case .invalidDateRange(let reason):
            return String(localized: "Invalid meeting dates: \(reason)")
        case .fileNotFound(let url):
            return String(localized: "Audio file not found at: \(url.path)")
        case .contextUnavailable:
            return String(localized: "Persistent storage context is unavailable.")
        }
    }
}

import Foundation

/// The minutes style chosen for a meeting; maps to a Minutes Studio meeting type and format.
enum MoMStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case corporateIndia
    case boardMeeting
    case generalMeeting
    case projectReview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .corporateIndia: return "Corporate (India)"
        case .boardMeeting: return "Board meeting \u{00B7} SS-1"
        case .generalMeeting: return "General meeting \u{00B7} SS-2"
        case .projectReview: return "Project review"
        }
    }

    var shortTitle: String {
        switch self {
        case .corporateIndia: return "Corporate (India)"
        case .boardMeeting: return "Board meeting"
        case .generalMeeting: return "General meeting"
        case .projectReview: return "Project review"
        }
    }

    var subtitle: String {
        switch self {
        case .corporateIndia: return "Attendance, resolutions, ATR"
        case .boardMeeting: return "Quorum, interested directors"
        case .generalMeeting: return "Members, proxies, voting"
        case .projectReview: return "Status, risks, next steps"
        }
    }

    /// Minutes Studio meeting type this style maps to.
    var meetingType: MinutesMeetingType {
        switch self {
        case .corporateIndia: return .officeDepartment
        case .boardMeeting: return .boardOfDirectors
        case .generalMeeting: return .generalMeeting
        case .projectReview: return .teamProject
        }
    }

    var studioFormat: MinutesFormat {
        switch self {
        case .corporateIndia, .boardMeeting, .generalMeeting: return .corporateStandard
        case .projectReview: return .briefNote
        }
    }
}

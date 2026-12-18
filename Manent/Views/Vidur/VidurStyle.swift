import SwiftUI
import OfflineEngineKit

/// The accent colour shared by the Vidur chat screens.
enum VidurStyle {
    static let accent = Color(red: 0.310, green: 0.275, blue: 0.898)
    static let secondaryText = Color(red: 0.541, green: 0.541, blue: 0.557)
    static let overdue = Color(red: 1.0, green: 0.231, blue: 0.188)
    static let pending = Color(red: 0.780, green: 0.780, blue: 0.800)
    static let avatarColors: [Color] = [
        Color(red: 1.0, green: 0.624, blue: 0.039), Color(red: 0.188, green: 0.820, blue: 0.345),
        Color(red: 0.0, green: 0.478, blue: 1.0), Color(red: 0.686, green: 0.322, blue: 0.871)
    ]
    /// Rows and cards sit on the grouped background in both light and dark mode.
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
}

/// Short names for the scope pill inside the composer.
extension VidurSearchScope {
    var pillTitle: String {
        switch self {
        case .thisMeeting: return "This meeting"
        case .thisMeetingAndSeries: return "Meeting + series"
        case .allMeetings: return "All meetings"
        }
    }
}

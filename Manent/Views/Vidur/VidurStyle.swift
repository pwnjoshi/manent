import SwiftUI
import OfflineEngineKit

/// The accent colour shared by the Vidur chat screens.
enum VidurStyle {
    /// The brand indigo; lightens in Dark Mode like the rest of the app's accent.
    static let accent = Theme.Colors.manentAccent
    /// #8A8A8E grey in Light Mode; the system secondary label colour in Dark Mode.
    static let secondaryText = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor.secondaryLabel.resolvedColor(with: traits)
        }
        return UIColor(red: 0.541, green: 0.541, blue: 0.557, alpha: 1)
    })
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

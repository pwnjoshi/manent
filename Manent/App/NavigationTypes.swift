import Foundation

/// Primary root tab identifiers
public enum TabIdentifier: String, CaseIterable, Sendable {
    case home = "home"
    case actionItems = "actionItems"
    case search = "search"
}

/// Navigation stack destination targets
public enum NavigationDestination: Hashable, Sendable {
    case meetingDetail(id: UUID)
    case meetingProcessing(id: UUID)
    case liveRecording(id: UUID)
    case settings
}

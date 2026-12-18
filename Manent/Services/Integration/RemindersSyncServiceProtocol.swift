import Foundation

/// Authorization status for Apple Reminders EventKit integration
public enum RemindersAuthorizationStatus: String, Codable, Sendable {
    case notDetermined = "notDetermined"
    case authorized = "authorized"
    case denied = "denied"
    case restricted = "restricted"
}

/// Protocol defining the contract for syncing action items to Apple Reminders via EventKit
public protocol RemindersSyncServiceProtocol: AnyObject, Sendable {
    /// Current authorization status of the user's Reminders store
    var authorizationStatus: RemindersAuthorizationStatus { get }
    
    /// Requests user authorization to access Apple Reminders
    func requestAuthorization() async throws -> Bool
    
    /// Synchronizes an array of ActionItem entities to a designated Reminders list
    func syncActionItems(_ items: [ActionItem], toList title: String) async throws -> [String]
}

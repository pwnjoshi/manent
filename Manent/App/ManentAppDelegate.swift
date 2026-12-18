import UIKit
import Combine
import UserNotifications
import OfflineEngineKit

/// Registers background analysis, routes notification taps and tracks whether the GPU may be used.
final class ManentAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @Published private(set) var completedMeetingID: UUID?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        OfflineAnalysisBackgroundScheduler.register()
        UNUserNotificationCenter.current().delegate = self
        trackGPUAvailability(launchedInBackground: application.applicationState == .background)
        return true
    }

    /// iOS rejects GPU work from a backgrounded iPhone app, so on-device models switch
    /// to the CPU and Neural Engine while the app is in the background.
    private func trackGPUAvailability(launchedInBackground: Bool) {
        ComputeEnvironment.setGPUAvailable(!launchedInBackground)
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            ComputeEnvironment.setGPUAvailable(false)
        }
        for name in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: nil) { _ in
                ComputeEnvironment.setGPUAvailable(true)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let value = response.notification.request.content.userInfo["analysisMeetingID"] as? String,
              let id = UUID(uuidString: value) else { return }
        await MainActor.run { completedMeetingID = id }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.content.userInfo["analysisMeetingID"] == nil ? [] : [.banner, .list, .sound]
    }
}

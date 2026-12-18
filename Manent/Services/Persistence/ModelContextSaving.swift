import Foundation
import OSLog
import SwiftData
import UIKit

/// One place for saving SwiftData changes. A failed save is logged with the error's domain and code only
/// (never meeting content), and a change the person just made also shows a recoverable alert. The unsaved
/// change stays in the context, so the next successful save, or SwiftData's autosave, still writes it.
extension ModelContext {
    /// Saves pending changes made by the app itself (analysis, recovery, scheduling). Returns `false` on failure.
    @discardableResult
    func saveLogged(_ operation: StaticString) -> Bool {
        do {
            try save()
            return true
        } catch {
            PersistenceLog.saveFailed(operation, error)
            return false
        }
    }

    /// Saves a change the person just made, and tells them when it could not be saved.
    @MainActor @discardableResult
    func saveUserEdit(_ operation: StaticString) -> Bool {
        if saveLogged(operation) { return true }
        SaveFailureAlert.present()
        return false
    }
}

/// Logs failed saves by operation name and error code only, never with meeting content.
enum PersistenceLog {
    static let logger = Logger(subsystem: AppLog.subsystem, category: "Persistence")

    static func saveFailed(_ operation: StaticString, _ error: Error) {
        let nsError = error as NSError
        logger.error("Save failed op=\(String(describing: operation), privacy: .public) domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public)")
    }
}

/// Presents the save-failure alert above whatever is on screen, sheets included.
@MainActor
enum SaveFailureAlert {
    private static var lastPresented: Date?

    static func present() {
        // A burst of failed saves shows one alert, not a stack of them.
        if let lastPresented, Date().timeIntervalSince(lastPresented) < 30 { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }),
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        guard !(top is UIAlertController) else { return }
        let alert = UIAlertController(
            title: String(localized: "Couldn’t save your change"),
            message: String(localized: "Your change is still on screen and will be saved with your next edit. If this keeps happening, free up some storage on your iPhone."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        top.present(alert, animated: true)
        lastPresented = Date()
    }
}

import Foundation
import OSLog
import SwiftData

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
        UserEditSaveFailure.report()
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

/// How a failed save of the person's own edit is reported. The persistence layer shows no UI itself: the app
/// installs a presenter at launch (`SaveFailureAlert`); until then, and in tests, nothing is shown.
@MainActor
enum UserEditSaveFailure {
    static var report: @MainActor () -> Void = {}
}

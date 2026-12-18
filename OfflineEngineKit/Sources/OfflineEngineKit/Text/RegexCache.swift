import Foundation

/// Compiled regular expressions, shared across the engine.
///
/// Every regex helper in the package compiles through here, so a pattern is
/// compiled once per process instead of on every call. `NSRegularExpression`
/// is immutable and safe to use from several threads once compiled; the lock
/// only guards the dictionary.
///
/// A pattern that fails to compile returns `nil`, exactly as the old
/// `try? NSRegularExpression(...)` call sites did. `RegexPatternTests`
/// compiles every pattern literal in the sources so a bad one fails in CI.
enum RegexCache {
    private struct Key: Hashable {
        let pattern: String
        let options: UInt
    }

    private final class Storage: @unchecked Sendable {
        let lock = NSLock()
        var compiled: [Key: NSRegularExpression] = [:]
    }

    /// Some patterns embed attendee names, so the set is open-ended. Past this
    /// many entries the cache starts over rather than growing without bound.
    static let capacity = 1_024

    private static let storage = Storage()

    static func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = Key(pattern: pattern, options: options.rawValue)
        storage.lock.lock()
        if let cached = storage.compiled[key] {
            storage.lock.unlock()
            return cached
        }
        storage.lock.unlock()

        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }

        storage.lock.lock()
        if storage.compiled.count >= capacity { storage.compiled.removeAll(keepingCapacity: true) }
        storage.compiled[key] = compiled
        storage.lock.unlock()
        return compiled
    }
}

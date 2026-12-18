import Foundation

/// Process-wide "heavy analysis is running" flag.
///
/// `MeetingAnalysisPipeline` does not expose its own `running` flag, so the Vidur answer engine
/// cannot ask it directly. Whoever starts a transcription / diarization / minutes analysis run
/// should wrap it in `OfflineProcessingGate.run { ... }` (or call `begin()` / `end()`).
/// While the gate is busy `VidurAnswerEngine` refuses to answer and evicts its warm model so the
/// two never hold a language model in memory at the same time.
public enum OfflineProcessingGate {
    /// Posted (on the calling thread) every time the gate goes from idle to busy.
    public static let didBeginNotification = Notification.Name("OfflineProcessingGate.didBegin")

    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var depth = 0
        func enter() -> Bool { lock.lock(); defer { lock.unlock() }; depth += 1; return depth == 1 }
        func leave() { lock.lock(); defer { lock.unlock() }; depth = max(0, depth - 1) }
        var isBusy: Bool { lock.lock(); defer { lock.unlock() }; return depth > 0 }
    }

    private static let state = State()

    public static var isProcessing: Bool { state.isBusy }

    public static func begin() {
        if state.enter() { NotificationCenter.default.post(name: didBeginNotification, object: nil) }
    }

    public static func end() { state.leave() }

    public static func run<T>(_ body: () async throws -> T) async rethrows -> T {
        begin()
        defer { end() }
        return try await body()
    }
}

import UIKit

/// Keeps the screen awake while meeting processing runs. A locked screen sends the app to the background,
/// where the model passes are skipped, so minutes finish faster and better with the screen on.
///
/// Runs hold the lock; screens that kept the screen awake for their own reason call `allowSleep()` when
/// they are done, which lets the screen sleep only when no run holds it. Writing `false` to
/// `isIdleTimerDisabled` directly would turn the wake off under a run that is still going.
@MainActor
public final class ScreenWakeLock {
    public static let shared = ScreenWakeLock()

    private let apply: @MainActor (Bool) -> Void
    private var holds = 0

    init(apply: @escaping @MainActor (Bool) -> Void = { UIApplication.shared.isIdleTimerDisabled = $0 }) {
        self.apply = apply
    }

    /// True while at least one run holds the lock.
    public var isHeld: Bool { holds > 0 }

    /// Keeps the screen awake until the returned hold is released.
    public func hold() -> Hold {
        holds += 1
        apply(true)
        return Hold(lock: self)
    }

    /// Turns the wake back on while a run holds it, in case another screen switched it off.
    public func reassert() {
        if holds > 0 { apply(true) }
    }

    /// Lets the screen sleep again unless a run still holds the lock.
    public func allowSleep() {
        apply(holds > 0)
    }

    fileprivate func releaseOne() {
        holds = max(0, holds - 1)
        if holds == 0 { apply(false) }
    }

    /// One run's claim on the lock. Releasing it twice has no further effect.
    @MainActor
    public final class Hold {
        private weak var lock: ScreenWakeLock?
        private var released = false

        fileprivate init(lock: ScreenWakeLock) { self.lock = lock }

        public func release() {
            guard !released else { return }
            released = true
            lock?.releaseOne()
        }
    }
}

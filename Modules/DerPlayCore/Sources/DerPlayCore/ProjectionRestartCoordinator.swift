/// Main-queue global restart coordination, without UIKit, network timers or
/// concrete engine types. Preserve the original separate performance budget
/// (two restarts), screen adaptation, network restart, and background recovery.
public final class ProjectionRestartCoordinator {
    public enum RequestDecision: Equatable { case exhausted, deferred, restart }
    public enum BackgroundState: Equatable { case ready, awaitingVideo, timedOut }
    public struct PerformanceState: Equatable {
        public fileprivate(set) var lightLevel = 0
        public fileprivate(set) var restartCount = 0
    }
    public private(set) var performance = PerformanceState()
    public private(set) var isAutomatic = false
    public private(set) var backgroundState: BackgroundState = .ready
    private var pendingReason: String?
    public init() {}

    public func resetManualProjection() {
        performance = PerformanceState()
        backgroundState = .ready
    }
    /// Host snapshots the performance state before stopping, then restores it
    /// only if its existing restart identity still matches after the delay.
    public func restorePerformance(_ state: PerformanceState) { performance = state }

    public func performAutomatic(_ enabled: Bool = true, _ start: () -> Void) {
        isAutomatic = enabled
        defer { isAutomatic = false }
        start()
    }

    /// Original degradation occurs before checking the restart budget.
    public func lightenIfNeeded(enabled: Bool, running: Bool) -> Int? {
        guard enabled, running, performance.lightLevel < 2 else { return nil }
        performance.lightLevel += 1
        return performance.lightLevel
    }
    public func request(reason: String, foreground: Bool) -> RequestDecision {
        guard performance.restartCount < 2 else { return .exhausted }
        guard foreground else { pendingReason = reason; return .deferred }
        return .restart
    }
    public func admitPerformanceRestart() -> Bool {
        guard performance.restartCount < 2 else { return false }
        performance.restartCount += 1
        return true
    }
    public func clearPending() { pendingReason = nil }
    public func takePending() -> String? {
        let reason = pendingReason
        pendingReason = nil
        return reason
    }
    public func beginBackgroundRecovery(eligible: Bool) -> Bool {
        guard eligible, backgroundState == .ready else { return false }
        backgroundState = .awaitingVideo
        return true
    }
    public func receiveBrowserVideo() -> Bool {
        guard backgroundState != .ready else { return false }
        backgroundState = .ready
        return true
    }
    public func timeOutBackgroundRecovery() -> Bool {
        guard backgroundState == .awaitingVideo else { return false }
        backgroundState = .timedOut
        return true
    }
}

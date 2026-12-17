/// Queue/condition-owned native PXC session lifecycle state.
/// Socket and timer teardown remains in the AppHost connection implementation.
public struct PxcSessionLifecycle {
    private enum Phase { case active, releasing, closed }
    private var phase = Phase.active
    public private(set) var failure: Error?

    public init() {}

    public var closed: Bool { phase != .active }
    public var releasingSockets: Bool { phase == .releasing }

    /// Retains only the first failure while the session is active.
    @discardableResult
    public mutating func recordFailure(_ error: Error) -> Bool {
        guard !closed, failure == nil else { return false }
        failure = error
        return true
    }

    /// Begins teardown exactly once. The owner must release sockets outside its condition lock.
    @discardableResult
    public mutating func beginClose() -> Bool {
        guard !closed else { return false }
        phase = .releasing
        return true
    }

    /// Completes the teardown phase after external resources have been released.
    public mutating func finishClose() {
        precondition(releasingSockets)
        phase = .closed
    }
}

/// Explicit engine selection, preserving the Build63 priority.
/// Native Ford is reachable only by explicit plain selection, never by an authentication failure.
public enum PxcSessionRoute: Equatable {
    case openCfMoto, legacyUnavailable, nativeFordPlain, nativeAuthenticated

    public static func select(openCfMotoAvailable: Bool, requestsOpenCfMoto: Bool,
                              legacy: Bool, fordPlain: Bool) -> Self {
        if openCfMotoAvailable && (requestsOpenCfMoto || legacy) { return .openCfMoto }
        if legacy { return .legacyUnavailable }
        return fordPlain ? .nativeFordPlain : .nativeAuthenticated
    }
}


/// Native PXC pull accounting, owned by the connection's existing condition.
/// No socket, timer, clock or scheduling ownership is transferred.
public struct PxcPullState {
    public enum Mode { case coalescing, everyPull, boundedEveryPull }
    public private(set) var pending = 0
    public private(set) var generation = 0
    public private(set) var lastRequestAt: Double?

    public init() {}

    /// Voge restart discards queued pulls and invalidates in-flight replies.
    /// Retain the last-request timestamp for existing progress diagnostics.
    public mutating func restart() {
        generation += 1
        pending = 0
    }

    /// False leaves accounting unchanged; caller retains dialect-specific error.
    @discardableResult
    public mutating func receive(mode: Mode, at time: Double) -> Bool {
        switch mode {
        case .coalescing: pending = 1
        case .everyPull: pending += 1
        case .boundedEveryPull:
            guard pending < 64 else { return false }
            pending += 1
        }
        lastRequestAt = time
        return true
    }

    public mutating func take() -> Int? {
        guard pending > 0 else { return nil }
        pending -= 1
        return generation
    }

    public func hasQueued(generation: Int) -> Bool {
        self.generation == generation && pending > 0
    }
}

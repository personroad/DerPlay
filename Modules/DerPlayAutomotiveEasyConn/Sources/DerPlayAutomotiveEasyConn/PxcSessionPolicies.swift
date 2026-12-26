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
    public enum Mode: Equatable { case coalescing, everyPull, boundedEveryPull }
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

/// Model-specific transport policy; the connection still owns sockets and authentication.
public enum PxcSessionVariant: Equatable, CaseIterable {
    case standard, standardHeartbeat, storr500, ns150la, ns125la, ns150gx25, yilianTravel, qj600RS, ufr150vvl, easyConnLegacy, zontes150D, cfmoto800MTX, voge250RR, nwt150Pro2025

    public var packageName: String? { self == .ns125la || usesWakeProbe ? "com.sundirohonda.app" : nil }
    public var reverseMediaPorts: (media: UInt16, video: UInt16) { self == .zontes150D ? (10711, 10710) : (10921, 10920) }
    public var skipsEasyConnDiscovery: Bool { self == .ns150la || self == .ns150gx25 || self == .zontes150D || self == .cfmoto800MTX || self == .storr500 }
    public var usesWakeProbe: Bool { self == .ns150la || self == .ns150gx25 }
    public var respondsToEveryPull: Bool { self == .ufr150vvl || self == .ns150la || self == .ns150gx25 || self == .zontes150D || self == .voge250RR }
    /// 800MT-X、赛 600RS 与上游明确指定的普通 PXC 档位使用主动保活。
    public var sendsControlHeartbeat: Bool { self == .cfmoto800MTX || self == .qj600RS || self == .standardHeartbeat }

    /// Ford plain is an explicit route selection and does not change the model.
    public func pullMode(fordPlain: Bool) -> PxcPullState.Mode {
        if self == .voge250RR || self == .ufr150vvl || fordPlain { return .boundedEveryPull }
        return respondsToEveryPull ? .everyPull : .coalescing
    }
}


/// Connection-local ownership of an automotive touch gesture. The concrete
/// socket and delivery remain host-owned, serialized by its existing condition.
public struct PxcTouchOwnership<Owner: AnyObject> {
    private var owner: Owner?
    private var slots = Set<Int>()

    public init() {}

    public mutating func accept(_ event: AutomotiveEasyConnAdapter.TouchEvent, from candidate: Owner) -> Bool {
        switch event.phase {
        case .down:
            guard owner == nil || owner === candidate, slots.insert(event.slot).inserted else { return false }
            owner = candidate
        case .move, .up:
            guard owner === candidate, slots.contains(event.slot) else { return false }
            if event.phase == .up {
                slots.remove(event.slot)
                if slots.isEmpty { owner = nil }
            }
        }
        return true
    }

    /// A late socket close must not release a replacement socket's gesture.
    @discardableResult
    public mutating func release(_ candidate: Owner) -> Bool {
        guard owner === candidate else { return false }
        return reset()
    }

    /// Returns whether the consumer needs a synthetic release on teardown.
    @discardableResult
    public mutating func reset() -> Bool {
        let held = owner != nil
        owner = nil
        slots.removeAll()
        return held
    }
}

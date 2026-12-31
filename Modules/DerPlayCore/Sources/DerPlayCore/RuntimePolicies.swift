import Foundation
import DerPlayIntegrationContracts

/// Existing preview backlog policy, confined to the receiver queue. Outstanding
/// main-thread deliveries survive a run reset and must still be accounted for.
public struct LocalPreviewFlow {
    public enum Admission: Equatable { case deliver, skip }
    public private(set) var inFlight = 0
    public private(set) var enabled = true
    private var skipping = false
    private let limit: Int
    public init(limit: Int = 12) { precondition(limit >= 2); self.limit = limit }
    public mutating func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        if !enabled { skipping = false }
    }
    public mutating func admit(isKeyFrame: Bool) -> Admission {
        guard enabled else { return .skip }
        if skipping {
            guard isKeyFrame, inFlight < limit / 2 else { return .skip }
            skipping = false
        } else if inFlight >= limit {
            skipping = true
            return .skip
        }
        inFlight += 1
        return .deliver
    }
    /// Signal one recovery only when the backlog crosses below half capacity.
    /// A dropped IDR while the main queue is still full must not start a recovery loop.
    @discardableResult
    public mutating func consumed() -> Bool {
        guard inFlight > 0 else { return false }
        inFlight -= 1
        return enabled && skipping && inFlight == limit / 2 - 1
    }
    public mutating func resetRun() { skipping = false }
}

/// Global request accounting only; source selection, event channel send, and
/// scheduled retry ownership stay in the concrete engine adapter. A failed send
/// still counts, matching the existing receiver behavior.
public struct KeyFrameRecovery {
    public struct Attempt: Equatable {
        public let number: Int
        public let reason: String
        public var exhausted: Bool { number >= 8 }
    }
    public struct Completion: Equatable {
        public let elapsedMilliseconds: UInt64
        public let attempts: Int
    }
    public private(set) var pendingSince: UInt64?
    private var lastSent: UInt64?
    public var lastAttemptUptime: UInt64? { lastSent }
    private var attempts = 0
    private var reason = ""
    public init() {}
    public mutating func request(reason: String, now: UInt64) -> Bool {
        if pendingSince == nil {
            pendingSince = now; attempts = 0; self.reason = reason
            // A completed recovery no longer owns a retry timer. A new loss
            // must start its own attempt rather than inherit the old throttle.
            lastSent = nil
        }
        if let lastSent, now >= lastSent, now - lastSent < 250_000_000 { return false }
        return true
    }
    public mutating func recordAttempt(now: UInt64) -> Attempt {
        precondition(pendingSince != nil)
        attempts += 1; lastSent = now
        return Attempt(number: attempts, reason: reason)
    }
    public mutating func finishSuccessfulAttempt(_ attempt: Attempt) -> Bool {
        if attempt.exhausted { pendingSince = nil; return false }
        return true
    }
    public mutating func arrived(now: UInt64) -> Completion? {
        guard let since = pendingSince else { return nil }
        pendingSince = nil
        return Completion(elapsedMilliseconds: (now >= since ? now - since : 0) / 1_000_000, attempts: attempts)
    }
    public mutating func resetSource() { pendingSince = nil; lastSent = nil }
    public mutating func resetRun() { resetSource(); attempts = 0 }
}

/// Single owner of local-vs-remote touch attribution and the configured HID canvas.
/// Retain legacy clamping for canvas sizes outside the SDK's valid range.
public struct ProjectionInputState {
    private var size: (width: Int, height: Int)?
    private var slots: TouchSlots
    private var lastLocalTap: TimeInterval?
    private var localTouchInProgress = false
    private var nightMode: Bool?
    public init(contactCount: Int) { slots = TouchSlots(count: contactCount) }
    public mutating func configure(width: Int, height: Int) { size = (width, height) }
    public var configuredCanvas: ProjectionCanvas? {
        size.flatMap { ProjectionCanvas(width: $0.width, height: $0.height) }
    }
    public typealias PixelContact = ProjectionPixelContact
    public mutating func update(source: String, points: [TouchPoint], now: TimeInterval) -> [[PixelContact]] {
        guard let size else { return [] }
        // Invalid coordinates cannot be converted to HID pixels. Treat an
        // invalid held contact as released at its last valid slot position.
        // Reuse the input array for normal finite snapshots; allocate only on invalid input.
        let points = points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
            ? points : points.filter { $0.x.isFinite && $0.y.isFinite }
        // Reject ambiguous snapshots before changing local tap attribution.
        // TouchSlots rejects the same snapshot before changing HID ownership.
        guard Set(points.lazy.map(\.id)).count == points.count else { return [] }
        if source == "local" {
            if !points.isEmpty { localTouchInProgress = true; lastLocalTap = nil }
            else if localTouchInProgress { localTouchInProgress = false; lastLocalTap = now }
        } else if !points.isEmpty { lastLocalTap = nil }
        let canvas = configuredCanvas
        return slots.update(source: source, points: points).map { report in
            report.map { entry in
                let pixel = canvas?.touchPixels(x: entry.x, y: entry.y)
                return PixelContact(slot: entry.slot,
                    x: pixel?.x ?? UInt16(clamping: Int((min(max(entry.x, 0), 1) * Double(max(size.width - 1, 0))).rounded())),
                    y: pixel?.y ?? UInt16(clamping: Int((min(max(entry.y, 0), 1) * Double(max(size.height - 1, 0))).rounded())), down: entry.down)
            }
        }
    }
    /// Route every full slot report, including releases, to the selected input endpoint.
    public static func dispatch(_ reports: [[PixelContact]], endpoint: () -> ProjectionInputEndpoint?) {
        for report in reports { endpoint()?.sendPixelContacts(report) }
    }
    @discardableResult public static func press(_ command: ProjectionControlCommand, endpoint: ProjectionInputEndpoint?) -> Bool {
        guard let endpoint else { return false }
        endpoint.sendControl(command); return true
    }
    /// Preserve global appearance across reconnects, applying to every new session.
    public mutating func changeAppearance(_ night: Bool) -> Bool {
        guard nightMode != night else { return false }
        nightMode = night; return true
    }
    public func applyAppearance(to endpoint: ProjectionInputEndpoint) {
        if let nightMode { endpoint.setNightMode(nightMode) }
    }
    public mutating func consumeLocalTap() -> TimeInterval? {
        defer { lastLocalTap = nil }
        return lastLocalTap
    }
    public mutating func resetRun() { slots.reset(); lastLocalTap = nil; localTouchInProgress = false }
}

/// Concrete listener implementation remains injected; the core owns its
/// resource identity and rejects callbacks belonging to a replaced listener.
public final class ListenerResource<Listener: AnyObject> {
    private var active: Listener?
    public init() {}
    public func install(_ listener: Listener) { precondition(active == nil); active = listener }
    public func matches(_ candidate: Listener?) -> Bool {
        guard let active, let candidate else { return false }
        return active === candidate
    }
    public func cancel(_ cancel: (Listener) -> Void) {
        if let active { cancel(active) }
        active = nil
    }
}

import Foundation
import DerPlayIntegrationContracts

/// Queue-confined foundation. The AppHost owns queue marshalling and concrete transports.
/// No socket, UI, CarWithin, or vendor imports. No hidden async lifecycle changes.
public final class DerPlayRuntime {
    public private(set) var generation = UUID()
    public init() {}

    /// Invalidate callbacks before existing transports are cancelled, even on repeated stops.
    public func invalidateGeneration() { generation = UUID() }
    public func isCurrent(_ token: UUID) -> Bool { generation == token }

    /// Validates the complete batch before invoking any action. The caller supplies the
    /// compatibility order (startup and teardown may be asymmetric).
    public func runOutputActions<ID: Hashable>(order: [ID], actions: [ID: () -> Void]) {
        precondition(Self.isCompletePlan(order: order, actions: actions), "Incomplete or duplicate output plan")
        for id in order { actions[id]?() }
    }

    public static func isCompletePlan<ID: Hashable>(order: [ID], actions: [ID: () -> Void]) -> Bool {
        Set(order).count == order.count && Set(order) == Set(actions.keys)
    }
}

/// Synchronous media dispatch on the existing owner queue. No copies, buffering, or PTS synthesis.
/// A slow callback still blocks the owner queue; asynchronous per-output isolation is a later gate.
public final class MediaRouter {
    private var outputs: [(id: String, receive: (ProjectionVideoFrame) -> Void)] = []
    public init() {}
    @discardableResult public func register(id: String, receive: @escaping (ProjectionVideoFrame) -> Void) -> Bool {
        guard !id.isEmpty, !outputs.contains(where: { $0.id == id }) else { return false }
        outputs.append((id, receive)); return true
    }
    public func unregister(id: String) { outputs.removeAll { $0.id == id } }
    public func publish(_ frame: ProjectionVideoFrame) {
        // Snapshot permits callbacks to unregister without mutating the active traversal.
        let current = outputs
        for output in current { output.receive(frame) }
    }
}

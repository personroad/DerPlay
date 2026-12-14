/// Queue-confined lifecycle plan for bundled output providers. AppHost injects
/// the actual resource callbacks and compatibility order once. The shutdown
/// plan is intentionally unconditional: inactive and partially started outputs
/// may still own resources. Startup groups and stop endpoints need not match.
public final class OutputLifecycle<ID: Hashable> {
    private let startupOrder: [ID]
    private let shutdownOrder: [ID]
    private let shutdownActions: [ID: () -> Void]

    public init(startupOrder: [ID], shutdownOrder: [ID], shutdownActions: [ID: () -> Void]) {
        precondition(Set(startupOrder).count == startupOrder.count, "Duplicate output startup group")
        precondition(Self.isCompletePlan(order: shutdownOrder, actions: shutdownActions), "Incomplete or duplicate output shutdown plan")
        self.startupOrder = startupOrder
        self.shutdownOrder = shutdownOrder
        self.shutdownActions = shutdownActions
    }

    public func start(actions: [ID: () -> Void]) {
        precondition(Self.isCompletePlan(order: startupOrder, actions: actions), "Incomplete or duplicate output startup plan")
        for id in startupOrder { actions[id]?() }
    }

    public func stop() {
        for id in shutdownOrder { shutdownActions[id]?() }
    }

    public static func isCompletePlan(order: [ID], actions: [ID: () -> Void]) -> Bool {
        Set(order).count == order.count && Set(order) == Set(actions.keys)
    }
}

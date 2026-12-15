/// Queue-confined lifecycle plan for bundled output providers. AppHost injects
/// the actual resource callbacks and compatibility order once. The shutdown
/// plan is intentionally unconditional: inactive and partially started outputs
/// may still own resources. Startup groups and stop endpoints need not match.
public final class OutputLifecycle<ID: Hashable, Resources: AnyObject> {
    private let startupOrder: [ID]
    private let shutdownOrder: [ID]
    public let resources: Resources
    private let shutdownActions: [ID: (Resources) -> Void]

    public init(resources: Resources, startupOrder: [ID], shutdownOrder: [ID], shutdownActions: [ID: (Resources) -> Void]) {
        precondition(Set(startupOrder).count == startupOrder.count, "Duplicate output startup group")
        precondition(Self.isCompletePlan(order: shutdownOrder, actions: shutdownActions), "Incomplete or duplicate output shutdown plan")
        self.resources = resources
        self.startupOrder = startupOrder
        self.shutdownOrder = shutdownOrder
        self.shutdownActions = shutdownActions
    }

    public func start(actions: [ID: () -> Void], whileCurrent: () -> Bool = { true }) {
        precondition(Self.isCompletePlan(order: startupOrder, actions: actions), "Incomplete or duplicate output startup plan")
        for id in startupOrder {
            guard whileCurrent() else { return }
            actions[id]?()
        }
    }

    public func stop() {
        for id in shutdownOrder { shutdownActions[id]?(resources) }
    }

    public static func isCompletePlan<Action>(order: [ID], actions: [ID: Action]) -> Bool {
        Set(order).count == order.count && Set(order) == Set(actions.keys)
    }
}

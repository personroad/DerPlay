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
        startSelected(actions: actions, selected: startupOrder, whileCurrent: whileCurrent)
    }

    /// Starts a selected subset while retaining the same owner-queue and compatibility order.
    /// The action keys must exactly match the selected IDs; shutdown remains unconditional.
    public func startSelected(actions: [ID: () -> Void], selected: [ID], whileCurrent: () -> Bool = { true }) {
        precondition(Self.isValidSelection(order: startupOrder, selected: selected, actions: actions),
                     "Invalid selected output startup plan")
        let selectedIDs = Set(selected)
        for id in startupOrder where selectedIDs.contains(id) {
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

    public static func isValidSelection<Action>(order: [ID], selected: [ID], actions: [ID: Action]) -> Bool {
        let orderIDs = Set(order)
        let selectedIDs = Set(selected)
        return orderIDs.count == order.count && selectedIDs.count == selected.count &&
            selectedIDs.isSubset(of: orderIDs) && Set(actions.keys) == selectedIDs
    }
}

import Foundation

/// Main-queue owned foreground auto-start arbitration shared by instrument and
/// bound automotive-network discovery. System/UI eligibility and concrete
/// verified probes remain supplied by the host. Invalidation does not release
/// an in-flight operation prematurely; its eventual completion releases it.
public struct DeviceAutoStart<Network: Equatable> {
    public struct Ticket: Equatable {
        fileprivate let generation: UUID
        fileprivate let id: UUID
    }
    private var generation = UUID()
    private var pending: Ticket?
    private var suppressedInstrument: String?
    private var observedNetwork: Network?
    private var suppressedNetwork: Network?
    private var suppressUntilDisconnect = false
    public init() {}
    public var isProbing: Bool { pending != nil }
    public mutating func invalidate() { generation = UUID() }
    public mutating func begin() -> Ticket? {
        guard pending == nil else { return nil }
        let ticket = Ticket(generation: generation, id: UUID()); pending = ticket; return ticket
    }
    /// Only the actual pending operation can free its slot, and an old
    /// generation cannot start projection even after a successful reply.
    public mutating func finish(_ ticket: Ticket) -> Bool {
        guard pending == ticket else { return false }
        pending = nil
        return ticket.generation == generation
    }
    public func allowsInstrument(_ key: String) -> Bool { suppressedInstrument != key }
    public mutating func suppressInstrument(_ key: String?) { suppressedInstrument = key }
    public mutating func observeAutomotive(_ network: Network) {
        if let previous = observedNetwork, previous != network { clearAutomotiveSuppression() }
        observedNetwork = network
    }
    public mutating func automotiveDisconnected() {
        observedNetwork = nil; clearAutomotiveSuppression()
    }
    public mutating func clearAutomotiveSuppression() {
        suppressedNetwork = nil; suppressUntilDisconnect = false
    }
    public mutating func suppressObservedAutomotive() {
        suppressedNetwork = observedNetwork; suppressUntilDisconnect = observedNetwork == nil
    }
    public mutating func suppressAutomotive(_ network: Network) { suppressedNetwork = network }
    public func allowsAutomotive(_ network: Network) -> Bool {
        !suppressUntilDisconnect && suppressedNetwork != network
    }
}

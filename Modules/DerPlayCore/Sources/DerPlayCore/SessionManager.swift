import Foundation

/// Owns admitted transport and protocol session lifetimes on the host's serial queue.
/// A transport can finish before its protocol state is retired (legacy close callback).
/// The manager deliberately preserves that two-phase lifetime and the shutdown order.
public final class SessionManager<Connection: AnyObject, Session: AnyObject> {
    private var connections: [UUID: Connection] = [:]
    private var sessions: [UUID: Session] = [:]
    private var deliveries: [UUID: DeliveryLifetime] = [:]
    private let maximumConnections: Int
    private var isShuttingDown = false
    private var admissionSuspended = false
    private var admissionGeneration = UUID()

    // Runtime teardown starts before the session cleanup phase.
    func suspendAdmission() { admissionSuspended = true; admissionGeneration = UUID() }
    func resumeAdmission() { admissionSuspended = false }

    public init(maximumConnections: Int) {
        precondition(maximumConnections > 0)
        self.maximumConnections = maximumConnections
    }

    /// An admitted session's cross-queue delivery gate. Only Core mutates it;
    /// queued UI/audio consumers never read the queue-confined dictionaries.
    public final class DeliveryLifetime: @unchecked Sendable {
        private let lock = NSLock()
        private var receiving = true
        private var mediaCurrent = true
        public var isReceiving: Bool { lock.withLock { receiving } }
        public var isMediaCurrent: Bool { lock.withLock { mediaCurrent } }
        fileprivate func endRead() { lock.withLock { receiving = false } }
        fileprivate func retire() { lock.withLock { receiving = false; mediaCurrent = false } }
    }

    public func deliveryLifetime(id: UUID) -> DeliveryLifetime? { deliveries[id] }

    public var connectionCount: Int { connections.count }
    public var canAdmitConnection: Bool { !admissionSuspended && !isShuttingDown && connectionCount < maximumConnections }
    public var sessionValues: Dictionary<UUID, Session>.Values { sessions.values }
    public func connection(id: UUID) -> Connection? { connections[id] }
    public func session(id: UUID) -> Session? { sessions[id] }

    @discardableResult
    public func admit(id: UUID, connection: Connection, session: Session) -> Bool {
        guard canAdmitConnection, connections[id] == nil, sessions[id] == nil else { return false }
        connections[id] = connection
        sessions[id] = session
        deliveries[id] = DeliveryLifetime()
        return true
    }

    public func matches(id: UUID, connection: Connection, session: Session) -> Bool {
        connections[id] === connection && sessions[id] === session
    }

    public func detachTransport(id: UUID) {
        deliveries[id]?.endRead()
        let removed = connections.removeValue(forKey: id)
        withExtendedLifetime(removed) {}
    }

    public func retire(id: UUID) {
        deliveries.removeValue(forKey: id)?.retire()
        let removedSession = sessions.removeValue(forKey: id)
        let removedConnection = connections.removeValue(forKey: id)
        withExtendedLifetime((removedSession, removedConnection)) {}
    }

    /// The verified-video path retires media on EOF; legacy sessions keep their
    /// media until the transport terminal callback. Capture this choice at admission,
    /// never read a subsequent run's configuration from a late callback.
    public enum ControlRetirement { case onReadEnd, onTransportEnd }
    public struct ControlTicket {
        public let id: UUID
        fileprivate let retirement: ControlRetirement
        fileprivate let transportID: ObjectIdentifier
    }

    public func admitControl(connection: Connection, retirement: ControlRetirement,
                             makeSession: () -> Session, discardSession: (Session) -> Void = { _ in }) -> (ControlTicket, Session)? {
        guard canAdmitConnection else { return nil }
        let generation = admissionGeneration
        let id = UUID(), state = makeSession()
        // A provider factory may synchronously retire the whole run. Admission
        // being open again does not make a session from that run current.
        guard admissionGeneration == generation,
              admit(id: id, connection: connection, session: state) else {
            discardSession(state)
            return nil
        }
        return (ControlTicket(id: id, retirement: retirement, transportID: ObjectIdentifier(connection)), state)
    }

    public func isControlReceiving(_ ticket: ControlTicket, connection: Connection, session: Session) -> Bool {
        ticket.transportID == ObjectIdentifier(connection) && matches(id: ticket.id, connection: connection, session: session)
    }

    /// A detached legacy connection may still deliver its terminal state. No
    /// callback from a fully retired or stopped session may affect a new run.
    public func isControlTransportCurrent(_ ticket: ControlTicket, connection: Connection, session: Session) -> Bool {
        guard ticket.transportID == ObjectIdentifier(connection), sessions[ticket.id] === session else { return false }
        if let registered = connections[ticket.id] { return registered === connection }
        return ticket.retirement == .onTransportEnd
    }

    public func finishControlRead(_ ticket: ControlTicket, connection: Connection, session: Session,
                                  retireVerification: (Session) -> Void, stop: (Session, Bool) -> Void,
                                  cancel: (Connection) -> Void) {
        guard isControlReceiving(ticket, connection: connection, session: session) else { return }
        // Retire ownership before calling provider code: stop/cancel may
        // synchronously deliver the same EOF or terminal callback. Legacy
        // sessions still retain their media until the terminal notification.
        if ticket.retirement == .onReadEnd {
            retire(id: ticket.id)
            retireVerification(session); stop(session, true); cancel(connection)
        } else {
            detachTransport(id: ticket.id)
            retireVerification(session); cancel(connection)
        }
    }

    public func finishControlTransport(_ ticket: ControlTicket, connection: Connection, session: Session,
                                       retireVerification: (Session) -> Void, stop: (Session, Bool) -> Void) {
        guard isControlTransportCurrent(ticket, connection: connection, session: session) else { return }
        retire(id: ticket.id)
        retireVerification(session)
        stop(session, ticket.retirement == .onReadEnd)
    }

    /// Cancel transports first, then stop remaining protocol sessions, as before.
    public func shutdown(cancel: (Connection) -> Void, stop: (Session) -> Void) {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        admissionGeneration = UUID()
        defer { isShuttingDown = false }
        // Transfer ownership out of the registry before invoking any provider.
        // Cancellation may synchronously deliver EOF/terminal callbacks, and
        // detached legacy sessions must still be stopped exactly once.
        let retiredConnections = connections, retiredSessions = sessions
        for delivery in deliveries.values { delivery.retire() }
        deliveries.removeAll()
        connections.removeAll()
        sessions.removeAll()
        for connection in retiredConnections.values { cancel(connection) }
        for session in retiredSessions.values { stop(session) }
    }
}

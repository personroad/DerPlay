import Foundation

/// Owns admitted transport and protocol session lifetimes on the host's serial queue.
/// A transport can finish before its protocol state is retired (legacy close callback).
/// The manager deliberately preserves that two-phase lifetime and the shutdown order.
public final class SessionManager<Connection: AnyObject, Session: AnyObject> {
    private var connections: [UUID: Connection] = [:]
    private var sessions: [UUID: Session] = [:]
    private let maximumConnections: Int

    public init(maximumConnections: Int) {
        precondition(maximumConnections > 0)
        self.maximumConnections = maximumConnections
    }

    public var connectionCount: Int { connections.count }
    public var canAdmitConnection: Bool { connectionCount < maximumConnections }
    public var sessionValues: Dictionary<UUID, Session>.Values { sessions.values }
    public func connection(id: UUID) -> Connection? { connections[id] }
    public func session(id: UUID) -> Session? { sessions[id] }

    @discardableResult
    public func admit(id: UUID, connection: Connection, session: Session) -> Bool {
        guard canAdmitConnection, connections[id] == nil, sessions[id] == nil else { return false }
        connections[id] = connection
        sessions[id] = session
        return true
    }

    public func matches(id: UUID, connection: Connection, session: Session) -> Bool {
        connections[id] === connection && sessions[id] === session
    }

    public func detachTransport(id: UUID) { connections.removeValue(forKey: id) }

    public func retire(id: UUID) {
        sessions.removeValue(forKey: id)
        connections.removeValue(forKey: id)
    }

    /// Cancel transports first, then stop remaining protocol sessions, as before.
    public func shutdown(cancel: (Connection) -> Void, stop: (Session) -> Void) {
        for connection in connections.values { cancel(connection) }
        connections.removeAll()
        for session in sessions.values { stop(session) }
        sessions.removeAll()
    }
}

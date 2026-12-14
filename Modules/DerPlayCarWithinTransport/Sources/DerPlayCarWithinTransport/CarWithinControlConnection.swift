import Foundation
import Network

/// Owns Network.framework control-channel operations; admission and the
/// protocol session's legacy/two-phase retirement remain injected by the host.
public enum CarWithinControlConnection {
    public static func start(_ connection: NWConnection, queue: DispatchQueue,
                             isCurrent: @escaping (NWConnection) -> Bool,
                             onReady: @escaping (NWConnection) -> Void,
                             onTerminal: @escaping (NWConnection) -> Void) {
        connection.stateUpdateHandler = { [weak connection] update in
            guard let connection, isCurrent(connection) else { return }
            switch update {
            case .ready: onReady(connection)
            case .failed, .cancelled: onTerminal(connection)
            default: break
            }
        }
        connection.start(queue: queue)
    }
    public static func receive(_ connection: NWConnection,
                               isCurrent: @escaping () -> Bool,
                               process: @escaping (Data) throws -> Void,
                               finish: @escaping () -> Void,
                               reject: @escaping (Error) -> Void) {
        ControlConnectionIO.receive(read: { completion in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 32768) { data, _, complete, error in
                completion(data, complete, error)
            }
        }, isCurrent: isCurrent, process: process, finish: finish, reject: reject)
    }
    public static func send(_ wire: Data, connection: NWConnection, onFailure: @escaping (Error) -> Void) {
        connection.send(content: wire, completion: .contentProcessed { error in
            if let error { onFailure(error); connection.cancel() }
        })
    }
}

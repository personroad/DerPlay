import Foundation
import Network

/// Owns only the original UDP uplink. The provider still owns capture permission,
/// encoding, encrypted packet construction, callback lifetime and error recovery.
public final class MicrophoneDatagramTransport {
    private let connection: NWConnection
    public init(address: String, port: UInt16) {
        connection = NWConnection(host: NWEndpoint.Host(address), port: NWEndpoint.Port(rawValue: port)!, using: .udp)
    }
    public func start(queue: DispatchQueue) { connection.start(queue: queue) }
    public func send(_ wire: Data, onError: @escaping () -> Void) {
        connection.send(content: wire, completion: .contentProcessed { error in
            if error != nil { onError() }
        })
    }
    public func stop() { connection.cancel() }
}

import Foundation

/// A control connection owns exactly one incremental parser and one optional
/// negotiated cipher. Concrete upstream parser and crypto implementations are
/// injected without copying or modifying their protocol code. All calls are
/// synchronous on the existing receiver queue; send enqueues the existing write.
public final class ControlMessagePump<Parser, Cipher> {
    private var parser: Parser
    private var cipher: Cipher?
    public init(parser: Parser) { self.parser = parser }
    public var isEncrypted: Bool { cipher != nil }

    public func receive<Request>(_ data: Data,
        parse: (inout Parser, Data) throws -> Request?,
        takeBufferedData: (inout Parser) -> Data,
        decrypt: (Cipher, Data) throws -> Data,
        encrypt: (Cipher, Data) throws -> Data,
        respond: (Request) throws -> Data,
        send: (Data) -> Void,
        negotiateCipher: () -> Cipher?, onVerified: () -> Void) throws {
        guard !data.isEmpty else { return }
        var input = data
        while true {
            let plaintext = try cipher.map { try decrypt($0, input) } ?? input
            guard let request = try parse(&parser, plaintext) else { break }
            let response = try respond(request)
            let wire = try cipher.map { try encrypt($0, response) } ?? response
            send(wire)
            input = Data()
            // M4 is plaintext. Any bytes following it in the parser belong
            // to the negotiated record layer, not the plaintext RTSP parser.
            if cipher == nil, let negotiated = negotiateCipher() {
                cipher = negotiated
                input = takeBufferedData(&parser)
                onVerified()
            }
        }
    }
}

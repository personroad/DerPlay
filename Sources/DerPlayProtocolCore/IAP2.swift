import Foundation

/// iAP2 link packet framing and checksums.
public struct IAP2Packet: Equatable {
    public static let presence = Data([0xff, 0x55, 0x02, 0x00, 0xee, 0x10])
    public var control: UInt8
    public var sequence: UInt8
    public var acknowledgement: UInt8
    public var session: UInt8
    public var payload: Data

    public init(control: UInt8, sequence: UInt8, acknowledgement: UInt8, session: UInt8, payload: Data = Data()) {
        self.control = control; self.sequence = sequence
        self.acknowledgement = acknowledgement; self.session = session; self.payload = payload
    }
    public func encoded() throws -> Data {
        let count = 9 + (payload.isEmpty ? 0 : payload.count + 1)
        guard count <= 65535 else { throw ProtocolError.limitExceeded("iAP2 packet") }
        var result = Data([0xff, 0x5a])
        result.putBE16(UInt16(count))
        result.append(contentsOf: [control, sequence, acknowledgement, session])
        result.append(Self.checksum(result))
        if !payload.isEmpty { result.append(payload); result.append(Self.checksum(payload)) }
        return result
    }
    static func checksum(_ bytes: Data) -> UInt8 { 0 &- bytes.reduce(UInt8(0), &+) }
}

public enum IAP2Event: Equatable { case presence; case packet(IAP2Packet) }

/// Incremental, bounded parser. No unvalidated peer lengths are used to allocate memory.
public struct IAP2Parser {
    private var bytes = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [IAP2Event] {
        guard bytes.count + data.count <= 131072 else { throw ProtocolError.limitExceeded("iAP2 input buffer") }
        bytes.append(data)
        var result: [IAP2Event] = []
        while bytes.count >= 2 {
            if bytes.prefix(2) == IAP2Packet.presence.prefix(2) {
                guard bytes.count >= 6 else { break }
                guard bytes.prefix(6) == IAP2Packet.presence else { throw ProtocolError.malformed("presence signature") }
                bytes = Data(bytes.dropFirst(6)); result.append(.presence); continue
            }
            guard bytes.prefix(2) == Data([0xff, 0x5a]) else { throw ProtocolError.malformed("iAP2 sync") }
            guard bytes.count >= 9 else { break }
            let length = Int(bytes.be16(2))
            guard length >= 9, length != 10 else { throw ProtocolError.malformed("iAP2 length") }
            guard IAP2Packet.checksum(Data(bytes.prefix(9))) == 0 else { throw ProtocolError.malformed("iAP2 header checksum") }
            guard bytes.count >= length else { break }
            let payload = length > 9 ? Data(bytes.dropFirst(9).prefix(length - 10)) : Data()
            if length > 9, IAP2Packet.checksum(payload) != bytes.byte(length - 1) {
                throw ProtocolError.malformed("iAP2 payload checksum")
            }
            result.append(.packet(IAP2Packet(control: bytes.byte(4), sequence: bytes.byte(5),
                acknowledgement: bytes.byte(6), session: bytes.byte(7), payload: payload)))
            bytes = Data(bytes.dropFirst(length))
        }
        return result
    }
}

public struct IAP2Parameter: Equatable {
    public let id: UInt16
    public let value: Data
    public init(id: UInt16, value: Data) { self.id = id; self.value = value }
    public func encoded() throws -> Data {
        guard value.count <= 65531 else { throw ProtocolError.limitExceeded("iAP2 parameter") }
        var data = Data(); data.putBE16(UInt16(value.count + 4)); data.putBE16(id); data.append(value)
        return data
    }
    public static func parse(_ data: Data) throws -> [Self] {
        var rest = data; var values: [Self] = []
        while !rest.isEmpty {
            guard rest.count >= 4 else { throw ProtocolError.malformed("parameter header") }
            let count = Int(rest.be16(0))
            guard count >= 4, count <= rest.count else { throw ProtocolError.malformed("parameter length") }
            values.append(Self(id: rest.be16(2), value: Data(rest.dropFirst(4).prefix(count - 4))))
            rest = Data(rest.dropFirst(count))
        }
        return values
    }
}

public struct IAP2Message: Equatable {
    public let id: UInt16
    public let parameters: [IAP2Parameter]
    public init(id: UInt16, parameters: [IAP2Parameter] = []) { self.id = id; self.parameters = parameters }
    public func encoded() throws -> Data {
        var body = Data()
        for parameter in parameters { body.append(try parameter.encoded()) }
        guard body.count <= 65529 else { throw ProtocolError.limitExceeded("control message") }
        var data = Data([0x40, 0x40]); data.putBE16(UInt16(body.count + 6)); data.putBE16(id); data.append(body)
        return data
    }
    public static func parse(_ data: Data) throws -> Self {
        guard data.count >= 6, data.prefix(2) == Data([0x40, 0x40]), Int(data.be16(2)) == data.count else {
            throw ProtocolError.malformed("control message header")
        }
        return Self(id: data.be16(4), parameters: try IAP2Parameter.parse(Data(data.dropFirst(6))))
    }
}

/// Experimental receiver-side Now Playing artwork. Wire layout corroborated by
/// public receiver implementations (see Tools/CarPlayArtworkNotes.md).
/// No media control commands, no persistent media metadata or artwork.
public struct IAP2ArtworkReceiver {
    public static let preferenceKey = "derplay.carPlayArtworkExperimental"
    public static let maxBytes = 2 * 1024 * 1024
    public static func subscription() throws -> IAP2Message {
        func group(_ id: UInt16, _ fields: [UInt16]) throws -> IAP2Parameter {
            .init(id: id, value: try fields.reduce(into: Data()) { $0.append(try IAP2Parameter(id: $1, value: Data()).encoded()) })
        }
        return .init(id: 0x5000, parameters: [try group(0, [1, 6, 12, 26]), try group(1, [0, 7])])
    }
    private struct Transfer {
        let id: UInt8
        let length: Int
        let deadline: TimeInterval
        var started = false
        var bytes = Data()
    }
    private var transfer: Transfer?
    private var reference: UInt8?
    private var referenceDeadline: TimeInterval?
    private var track: [UInt16: Data] = [:]
    private var app: Data?
    private var playbackStatus: UInt8?
    public private(set) var artwork: Data?
    public private(set) var updates = 0
    public private(set) var completed = 0
    public private(set) var rejected = 0
    public init() {}
    public mutating func reset() { self = Self() }
    public mutating func update(_ message: IAP2Message, now: TimeInterval = ProcessInfo.processInfo.systemUptime) throws {
        guard message.id == 0x5001 else { return }
        func unique(_ fields: [IAP2Parameter]) throws -> [UInt16: Data] {
            var result: [UInt16: Data] = [:]
            for field in fields {
                guard result[field.id] == nil, field.value.count <= 4096 else { throw ProtocolError.malformed("Now Playing fields") }
                result[field.id] = field.value
            }
            return result
        }
        let groups = try unique(message.parameters)
        let media = try unique(IAP2Parameter.parse(groups[0] ?? Data()))
        let playback = try unique(IAP2Parameter.parse(groups[1] ?? Data()))
        if let id = media[26], id.count != 1 { throw ProtocolError.malformed("artwork reference") }
        if let status = playback[0], status.count != 1 { throw ProtocolError.malformed("playback status") }
        updates += 1
        var changed = false, albumOrSourceChanged = false
        for id: UInt16 in [1, 6, 12] {
            if let value = media[id], track[id] != value {
                track[id] = value; changed = true
                if id == 6 { albumOrSourceChanged = true }
            }
        }
        if let value = playback[7], app != value { app = value; changed = true; albumOrSourceChanged = true }
        let newReference = media[26]?.first
        if (newReference != nil && (changed || reference != newReference)) || albumOrSourceChanged {
            transfer = nil; reference = nil; referenceDeadline = nil
            // The protocol sends incremental updates. A title-only update may
            // reuse the album artwork. For a new album/source with no reference,
            // fall back rather than indefinitely display an unrelated cover.
            if newReference == nil { referenceDeadline = now + 5 }
        }
        if let newReference, reference != newReference { reference = newReference; referenceDeadline = now + 30 }
        if let status = playback[0]?.first { playbackStatus = status }
        // Omitted fields retain; explicit empties signal the end of a stopped
        // session even when they arrive in a subsequent incremental update.
        if playbackStatus == 0 && (app?.allSatisfy({ $0 == 0 }) == true || track[1]?.allSatisfy({ $0 == 0 }) == true) {
            transfer = nil; reference = nil; referenceDeadline = nil; artwork = nil
        }
    }
    public mutating func expire(now: TimeInterval) -> Data? {
        if let deadline = referenceDeadline, now >= deadline {
            referenceDeadline = nil
            if transfer == nil { reference = nil; artwork = nil; rejected += 1 }
        }
        guard let pending = transfer, now >= pending.deadline else { return nil }
        transfer = nil; rejected += 1
        if reference == pending.id { reference = nil; artwork = nil }
        return Data([pending.id, 6])
    }
    public mutating func receive(_ payload: Data, now: TimeInterval) -> Data? {
        let bytes = [UInt8](payload)
        guard bytes.count >= 2 else { rejected += 1; return nil }
        let id = bytes[0], opcode = bytes[1]
        func reply(_ code: UInt8) -> Data { Data([id, code]) }
        if opcode == 4 {
            guard bytes.count >= 12 else { rejected += 1; return reply(6) }
            let length = bytes[2..<10].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard bytes[10] == 0, bytes[11] == 2, length <= UInt64(Self.maxBytes), reference == id else {
                rejected += 1; return reply(6)
            }
            referenceDeadline = nil
            if length == 0 { transfer = nil; artwork = nil; return reply(5) }
            transfer = Transfer(id: id, length: Int(length), deadline: now + 30)
            return reply(1)
        }
        guard var pending = transfer, pending.id == id else { return nil }
        if opcode == 2 { transfer = nil; if reference == id { artwork = nil }; return nil }
        guard [UInt8(0), 0x40, 0x80, 0xc0].contains(opcode) else { return nil }
        let first = opcode & 0x80 != 0, last = opcode & 0x40 != 0
        guard now < pending.deadline, first != pending.started, bytes.count - 2 <= pending.length - pending.bytes.count else {
            transfer = nil; rejected += 1; if reference == id { artwork = nil }; return reply(6)
        }
        transfer = nil // release the stored buffer before mutating its copy
        pending.started = true
        pending.bytes.append(contentsOf: bytes.dropFirst(2))
        if last {
            transfer = nil
            guard pending.bytes.count == pending.length, reference == id else { rejected += 1; artwork = nil; return reply(6) }
            artwork = pending.bytes; completed += 1; return reply(5)
        }
        transfer = pending
        return nil
    }
}

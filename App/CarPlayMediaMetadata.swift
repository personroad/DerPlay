import Foundation

/// Local presentation contract, not an iAP2 wire schema. No values are inferred.
struct CarPlayMediaMetadata: Equatable {
    enum Playback: String { case playing, paused, stopped }
    let title: String?
    let artist: String?
    let album: String?
    let playback: Playback?
    let artwork: Data?

    var isValid: Bool {
        [title, artist, album].allSatisfy { value in
            guard let value else { return true }
            return !value.isEmpty && value.utf8.count <= 4096 && !value.contains("\0")
        } && (artwork.map { !$0.isEmpty && $0.count <= 2_097_152 } ?? true)
    }
}

/// Only a future evidence-backed decoder may supply snapshots. Session tokens
/// prevent late callbacks from publishing information belonging to another phone.
struct CarPlayMediaMetadataSession {
    private(set) var generation: UUID?
    private(set) var snapshot: CarPlayMediaMetadata?
    mutating func start() -> UUID {
        let token = UUID(); generation = token; snapshot = nil; return token
    }
    mutating func stop() { generation = nil; snapshot = nil }
    @discardableResult
    mutating func replace(_ value: CarPlayMediaMetadata?, generation token: UUID) -> Bool {
        guard generation == token, value?.isValid ?? true else { return false }
        snapshot = value; return true
    }
}

/// Opt-in, in-memory protocol shape inventory. Never retains parameter values,
/// device identifiers, media text, or authentication material. No wire messages sent.
struct CarPlayMediaEvidence {
    struct Field: Equatable { let id: UInt16; let length: Int }
    struct Shape: Equatable { let messageID: UInt16; let fields: [Field]; var count: Int }
    private(set) var enabled = false
    private(set) var captureID: UUID?
    private var deadline: TimeInterval?
    private(set) var shapes: [Shape] = []
    private(set) var dropped = 0
    mutating func start(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        reset(); enabled = true; captureID = UUID(); deadline = now + 120
    }
    mutating func freeze(_ token: UUID) {
        guard captureID == token else { return }
        enabled = false
    }
    // Only structural fields; no raw values, timestamps, or device identifiers.
    func report() -> String? {
        guard captureID != nil else { return nil }
        var lines = ["DerPlay iAP2 unknown message shapes v1", "Not a verified metadata schema", "shapes=\(shapes.count) dropped=\(dropped)"]
        for shape in shapes {
            let fields = shape.fields.map { String(format: "%04X:%d", Int($0.id), $0.length) }.joined(separator: ",")
            lines.append(String(format: "%04X", Int(shape.messageID)) + " count=\(shape.count) fields=[\(fields)]")
        }
        return lines.joined(separator: "\n")
    }
    mutating func reset() { enabled = false; captureID = nil; deadline = nil; shapes = []; dropped = 0 }
    mutating func observe(_ message: IAP2Message, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard enabled, let deadline else { return }
        guard now < deadline else { enabled = false; return }
        // Authentication, identification and session setup are not media evidence.
        guard ![UInt16(0xaa), 0x1d, 0x43].contains(message.id >> 8) else { return }
        guard message.parameters.count <= 64 else { drop(); return }
        let fields = message.parameters.map { Field(id: $0.id, length: $0.value.count) }
        if let index = shapes.firstIndex(where: { $0.messageID == message.id && $0.fields == fields }) {
            if shapes[index].count < Int.max { shapes[index].count += 1 }
        } else if shapes.count < 128 {
            shapes.append(Shape(messageID: message.id, fields: fields, count: 1))
        } else { drop() }
    }
    private mutating func drop() { if dropped < Int.max { dropped += 1 } }
}

import Foundation

/// Opt-in, in-memory protocol shape inventory. Never retains parameter values,
/// device identifiers, media text, or authentication material. No wire messages sent.
struct CarPlayMediaEvidence {
    struct Field: Equatable { let id: UInt16; let length: Int }
    struct Shape: Equatable { let messageID: UInt16; let fields: [Field]; var count: Int }
    private(set) var enabled = false
    private(set) var captureID: UUID?
    private var deadline: TimeInterval?
    private var lastObservationUptime: TimeInterval?
    private(set) var shapes: [Shape] = []
    private(set) var dropped = 0
    mutating func start(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        reset()
        let end = now + 120
        guard now.isFinite, now >= 0, end.isFinite, end > now else { return }
        enabled = true; captureID = UUID(); deadline = end; lastObservationUptime = now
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
    mutating func reset() { enabled = false; captureID = nil; deadline = nil; lastObservationUptime = nil; shapes = []; dropped = 0 }
    mutating func observe(_ message: IAP2Message, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard enabled, let deadline, let previous = lastObservationUptime else { return }
        // A broken or regressing monotonic clock must not extend capture.
        guard now.isFinite, now >= previous, now < deadline else { enabled = false; return }
        lastObservationUptime = now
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

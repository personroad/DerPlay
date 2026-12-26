import Foundation

/// Main-queue confined transport state. Only the caller's already validated
/// read-only protocol requests enter this queue; it does not construct commands.
public struct GATTWriteQueue {
    private var chunks: [Data] = []
    public private(set) var awaitingResponse = false
    public init() {}
    public var outstanding: Bool { awaitingResponse || !chunks.isEmpty }
    @discardableResult public mutating func enqueue(_ frame: Data, maximum: Int) -> Bool {
        guard maximum > 0, !outstanding else { return false }
        chunks = stride(from: 0, to: frame.count, by: maximum).map { offset in
            let start = frame.startIndex + offset
            let count = min(maximum, frame.count - offset)
            return frame.subdata(in: start..<(start + count))
        }
        return true
    }
    public mutating func next(withResponse: Bool, canSendWithoutResponse: Bool) -> Data? {
        guard !awaitingResponse, !chunks.isEmpty, withResponse || canSendWithoutResponse else { return nil }
        awaitingResponse = withResponse
        return chunks.removeFirst()
    }
    public mutating func acknowledge() { awaitingResponse = false }
    public mutating func reset() { chunks.removeAll(); awaitingResponse = false }
}

import Foundation

/// A finger in normalized display coordinates (0…1). `id` is unique per source while held.
public struct TouchPoint: Equatable, Sendable {
    public let id: Int
    public let x: Double
    public let y: Double
    public init(id: Int, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
}

/// Keeps each finger in one HID slot from press to release. Several sources (this iPhone,
/// browser viewers) share the advertised CarPlay slots; excess contacts await free slots.
/// A released finger is reported up at its last position, never at (0,0), which would first
/// drag it into the corner.
public struct TouchSlots {
    private struct Held { let source: String; let id: Int; var x: Double; var y: Double }
    private var slots: [Held?]
    public init(count: Int) { slots = Array(repeating: nil, count: count) }

    public typealias Contact = (slot: Int, x: Double, y: Double, down: Bool)
    /// Replaces every finger of `source` with `points`. If a slot is reused
    /// within this update, emit its release first, then the new contact.
    public mutating func update(source: String, points: [TouchPoint]) -> [[Contact]] {
        // A snapshot is an atomic view of one source's held contacts. Duplicate
        // IDs make ownership ambiguous, so reject the whole snapshot and keep
        // the previous slot state unchanged.
        let incomingIDs = Set(points.lazy.map(\.id))
        guard incomingIDs.count == points.count else { return [] }
        var released: [Contact] = []
        for (slot, held) in slots.enumerated() {
            guard let held, held.source == source, !incomingIDs.contains(held.id) else { continue }
            released.append((slot, held.x, held.y, false)); slots[slot] = nil
        }
        for point in points {
            if let slot = slots.firstIndex(where: { $0?.source == source && $0?.id == point.id }) {
                slots[slot]?.x = point.x; slots[slot]?.y = point.y
            }
        }
        // A release report is only needed when a released slot will be reused.
        let releaseReport = released.isEmpty ? [] : heldReport() + released
        for point in points {
            guard !slots.contains(where: { $0?.source == source && $0?.id == point.id }),
                  let free = slots.firstIndex(where: { $0 == nil }) else { continue }
            slots[free] = Held(source: source, id: point.id, x: point.x, y: point.y)
        }
        let current = heldReport()
        if released.contains(where: { slots[$0.slot] != nil }) {
            return [releaseReport, current]
        }
        // The common move-only path already has the complete report.
        let report = released.isEmpty ? current : current + released
        return report.isEmpty ? [] : [report]
    }

    private func heldReport() -> [Contact] {
        slots.enumerated().compactMap { slot, held in held.map { (slot, $0.x, $0.y, true) } }
    }

    public var isEmpty: Bool { slots.allSatisfy { $0 == nil } }
    public mutating func reset() { slots = Array(repeating: nil, count: slots.count) }
}

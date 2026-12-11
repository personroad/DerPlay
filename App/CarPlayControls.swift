import Foundation

/// Buttons CarWithin can press on the iPhone's behalf. Raw values are the browser message names.
enum CarPlayControl: String, CaseIterable {
    case home, back, select, knobPrevious, knobNext
    case previous, playPause, next
    case siri, hookSwitch

    var title: String {
        switch self {
        case .home: CWL("主页")
        case .back: CWL("返回")
        case .select: CWL("选择")
        case .knobPrevious: CWL("上一项")
        case .knobNext: CWL("下一项")
        case .previous: CWL("上一曲")
        case .playPause: CWL("播放/暂停")
        case .next: CWL("下一曲")
        case .siri: "Siri"
        case .hookSwitch: CWL("接听/挂断")
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .back: "chevron.backward"
        case .select: "smallcircle.filled.circle"
        case .knobPrevious: "chevron.up"
        case .knobNext: "chevron.down"
        case .previous: "backward.fill"
        case .playPause: "playpause.fill"
        case .next: "forward.fill"
        case .siri: "mic.fill"
        case .hookSwitch: "phone.fill"
        }
    }
}

/// A finger in normalized display coordinates (0…1). `id` is unique per source while held.
struct TouchPoint: Equatable { let id: Int; let x: Double; let y: Double }

/// Main-queue-confined filter for local full-raster input in a configured startup View Area.
/// A finger rejected at begin or after crossing a boundary stays rejected until lift.
struct StartupTouchBoundary {
    private var rejected = Set<Int>()
    mutating func filter(_ points: [TouchPoint], width: Int, height: Int,
                         x: Int, y: Int, areaWidth: Int, areaHeight: Int) -> [TouchPoint] {
        rejected.formIntersection(points.map(\.id))
        return points.filter { point in
            guard !rejected.contains(point.id) else { return false }
            guard width > 0, height > 0, point.x.isFinite, point.y.isFinite,
                  (0...1).contains(point.x), (0...1).contains(point.y) else {
                rejected.insert(point.id); return false
            }
            let px = Int((point.x * Double(width - 1)).rounded())
            let py = Int((point.y * Double(height - 1)).rounded())
            guard px >= x, px < x + areaWidth, py >= y, py < y + areaHeight else {
                rejected.insert(point.id); return false
            }
            return true
        }
    }
}

/// Keeps each finger in one HID slot from press to release. Several sources (this iPhone,
/// browser viewers) share the advertised CarPlay slots; excess contacts await free slots.
/// A released finger is reported up at its last position, never at (0,0), which would first
/// drag it into the corner.
struct TouchSlots {
    private struct Held { let source: String; let id: Int; var x: Double; var y: Double }
    private var slots: [Held?]
    init(count: Int) { slots = Array(repeating: nil, count: count) }

    typealias Contact = (slot: Int, x: Double, y: Double, down: Bool)
    /// Replaces every finger of `source` with `points`. If a slot is reused
    /// within this update, emit its release first, then the new contact.
    mutating func update(source: String, points: [TouchPoint]) -> [[Contact]] {
        var released: [Contact] = []
        for (slot, held) in slots.enumerated() {
            guard let held, held.source == source, !points.contains(where: { $0.id == held.id }) else { continue }
            released.append((slot, held.x, held.y, false)); slots[slot] = nil
        }
        for point in points {
            if let slot = slots.firstIndex(where: { $0?.source == source && $0?.id == point.id }) {
                slots[slot]?.x = point.x; slots[slot]?.y = point.y
            }
        }
        let releaseReport = heldReport() + released
        for point in points {
            guard !slots.contains(where: { $0?.source == source && $0?.id == point.id }),
                  let free = slots.firstIndex(where: { $0 == nil }) else { continue }
            slots[free] = Held(source: source, id: point.id, x: point.x, y: point.y)
        }
        let current = heldReport()
        if released.contains(where: { slots[$0.slot] != nil }) {
            return [releaseReport, current]
        }
        let report = current + released
        return report.isEmpty ? [] : [report]
    }

    private func heldReport() -> [Contact] {
        slots.enumerated().compactMap { slot, held in held.map { (slot, $0.x, $0.y, true) } }
    }

    var isEmpty: Bool { slots.allSatisfy { $0 == nil } }
    mutating func reset() { slots = Array(repeating: nil, count: slots.count) }
}

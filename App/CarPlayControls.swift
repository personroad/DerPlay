import Foundation

#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif

// Preserve the existing app-facing name and localization without duplicating IDs.
typealias CarPlayControl = ProjectionControlCommand
extension ProjectionControlCommand {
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

// The package owns the legacy snapshot and shared touch arbitration. Standalone
// smoke tools compile that same source directly, never a duplicate implementation.
#if canImport(DerPlayCore)
import DerPlayCore
typealias TouchPoint = DerPlayCore.TouchPoint
#endif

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

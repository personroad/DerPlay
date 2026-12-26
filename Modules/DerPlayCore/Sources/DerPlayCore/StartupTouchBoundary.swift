import Foundation

/// Main-queue-confined filter for local full-raster input in a configured startup View Area.
/// A finger rejected at begin or after crossing a boundary stays rejected until lift.
public struct StartupTouchBoundary {
    public init() {}
    private var rejected = Set<Int>()
    public mutating func filter(_ points: [TouchPoint], width: Int, height: Int,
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

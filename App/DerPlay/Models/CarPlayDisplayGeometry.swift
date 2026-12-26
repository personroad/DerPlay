// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Geometry in display pixels. Local composition is not a CarPlay wire format.
/// No implicit conversion of the legacy operation rectangle into a view area.
enum CarPlayDisplayGeometry {
    typealias Rect = ModeRegionGeometry.Region
    typealias Evidence = ModeRegionGeometry.Evidence
    struct Geometry: Equatable, Codable {
        var display: Evidence?
        var viewArea: Evidence?
        var safeArea: Evidence?
        var valid: Bool {
            guard let d = display?.region else { return viewArea == nil && safeArea == nil }
            guard d.valid, d.x == 0, d.y == 0 else { return false }
            guard let v = viewArea?.region else { return safeArea == nil }
            return d.contains(v) && (safeArea.map { v.contains($0.region) } ?? true)
        }
    }
    struct Policy: Equatable, Codable {
        var display: Rect? = nil
        var viewArea: Rect? = nil
        var safeArea: Rect? = nil
        var drawOutsideSafeArea: Bool? = nil
        func resolve(_ observed: Geometry) -> Geometry? {
            guard observed.valid else { return nil }
            let result = Geometry(display: display.map { Evidence(region: $0, origin: .configured) } ?? observed.display,
                                  viewArea: viewArea.map { Evidence(region: $0, origin: .configured) } ?? observed.viewArea,
                                  safeArea: safeArea.map { Evidence(region: $0, origin: .configured) } ?? observed.safeArea)
            return result.valid ? result : nil
        }
    }
    /// Legacy canvas could mean a stream raster, not a physical display.
    /// Preserve all legacy values for explicit review; do not infer official geometry.
    struct LegacyReview: Equatable, Codable {
        let original: ModeRegionGeometry.Definitions
    }
    enum Layout: String, Codable { case full, localLeft, localRight, localTop, localBottom }
    enum Destination: Equatable { case carPlay, local, outside }
    struct Composition: Equatable, Codable {
        let display: Rect
        let carPlay: Rect
        let local: Rect?
        static func plan(display: Rect, layout: Layout, localPixels: Int = 0) -> Composition? {
            guard display.valid, display.x == 0, display.y == 0 else { return nil }
            if layout == .full {
                guard localPixels == 0 else { return nil }
                return Composition(display: display, carPlay: display, local: nil)
            }
            let horizontal = layout == .localLeft || layout == .localRight
            let length = horizontal ? display.width : display.height
            guard localPixels > 0, localPixels < length else { return nil }
            let remaining = length - localPixels
            let first = layout == .localLeft || layout == .localTop
            let cp = Rect(x: horizontal && first ? localPixels : 0,
                          y: !horizontal && first ? localPixels : 0,
                          width: horizontal ? remaining : display.width,
                          height: horizontal ? display.height : remaining)
            let local = Rect(x: horizontal && !first ? remaining : 0,
                             y: !horizontal && !first ? remaining : 0,
                             width: horizontal ? localPixels : display.width,
                             height: horizontal ? display.height : localPixels)
            return Composition(display: display, carPlay: cp, local: local)
        }
        private func hit(_ r: Rect, _ x: Int, _ y: Int) -> Bool {
            r.valid && x >= r.x && y >= r.y && x < r.x + r.width && y < r.y + r.height
        }
        func destination(x: Int, y: Int) -> Destination {
            guard hit(display, x, y) else { return .outside }
            if let local, hit(local, x, y) { return .local }
            return hit(carPlay, x, y) ? .carPlay : .outside
        }
        /// Local viewport coordinates only; not yet HID or negotiated video coordinates.
        func carPlayPoint(x: Int, y: Int) -> (Int, Int)? {
            guard destination(x: x, y: y) == .carPlay else { return nil }
            return (x - carPlay.x, y - carPlay.y)
        }
    }
}

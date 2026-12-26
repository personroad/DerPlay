// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// One verified pixel-to-point projection shared by video, BMS, warning and
/// metadata panes. Never infer a display from a merely proportional viewport.
struct CarPlayPaneProjection {
    let display: CarPlayDisplayGeometry.Rect
    let bounds: CGRect
    let pixelError: CGFloat

    init?(display: CarPlayDisplayGeometry.Rect, bounds: CGRect, scale: CGFloat, pixelTolerance: CGFloat) {
        guard display.valid, display.x == 0, display.y == 0,
              bounds.origin == .zero, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0, scale.isFinite, scale > 0,
              pixelTolerance.isFinite, pixelTolerance >= 0, pixelTolerance <= 2 else { return nil }
        let measuredWidth = bounds.width * scale, measuredHeight = bounds.height * scale
        // A tolerance must not turn an underflowed measurement into a display.
        guard measuredWidth >= 0.5, measuredHeight >= 0.5,
              (bounds.width / CGFloat(display.width)).isNormal,
              (bounds.height / CGFloat(display.height)).isNormal else { return nil }
        let error = max(abs(measuredWidth - CGFloat(display.width)),
                        abs(measuredHeight - CGFloat(display.height)))
        guard error.isFinite, error <= pixelTolerance else { return nil }
        self.display = display; self.bounds = bounds; self.pixelError = error
    }

    /// Convert a measured UIKit safe rectangle into contained physical pixels.
    /// Use the same axes as frame(_:); never round out into system gesture areas.
    func containedPixels(in rect: CGRect) -> CarPlayDisplayGeometry.Rect? {
        guard [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height,
               rect.maxX, rect.maxY].allSatisfy({ $0.isFinite }),
              rect.size.width > 0, rect.size.height > 0, bounds.contains(rect) else { return nil }
        let sx = CGFloat(display.width) / bounds.width, sy = CGFloat(display.height) / bounds.height
        let edges = [ceil(rect.minX * sx), ceil(rect.minY * sy),
                     floor(rect.maxX * sx), floor(rect.maxY * sy)]
        guard edges.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 16384 }) else { return nil }
        var left = Int(edges[0]), top = Int(edges[1]), right = Int(edges[2]), bottom = Int(edges[3])
        func candidate() -> CarPlayDisplayGeometry.Rect {
            .init(x: left, y: top, width: right - left, height: bottom - top)
        }
        let region = candidate()
        guard display.contains(region), let projected = frame(region) else { return nil }
        if rect.contains(projected) { return region }
        // Reciprocal scale arithmetic and CGRect's origin+size can disagree by
        // a floating-point ulp at an exact pixel boundary. Repair inward only;
        // never grant a tolerance that includes a system gesture area.
        if projected.minX < rect.minX { left += 1 }
        if projected.minY < rect.minY { top += 1 }
        if projected.maxX > rect.maxX { right -= 1 }
        if projected.maxY > rect.maxY { bottom -= 1 }
        let corrected = candidate()
        guard display.contains(corrected), let verified = frame(corrected), rect.contains(verified) else { return nil }
        return corrected
    }

    /// Conservative minimum on both physical axes, including native-scale rounding.
    func minimumPixels(forPoints points: CGFloat) -> Int? {
        guard points.isFinite, points > 0 else { return nil }
        let value = ceil(points * max(CGFloat(display.width) / bounds.width,
                                      CGFloat(display.height) / bounds.height))
        guard value.isFinite, value >= 1, value <= 16384 else { return nil }
        return Int(value)
    }

    func frame(_ rect: CarPlayDisplayGeometry.Rect) -> CGRect? {
        guard display.contains(rect) else { return nil }
        let sx = bounds.width / CGFloat(display.width), sy = bounds.height / CGFloat(display.height)
        let left = CGFloat(rect.x) * sx, top = CGFloat(rect.y) * sy
        let right = rect.x + rect.width == display.width ? bounds.maxX : CGFloat(rect.x + rect.width) * sx
        let bottom = rect.y + rect.height == display.height ? bounds.maxY : CGFloat(rect.y + rect.height) * sy
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

/// A validated local composition transaction. UIKit owns the real viewport;
/// this model never expands the set of supported protocol/layout combinations.
struct CarPlayPanePlacement {
    let main: CGRect
    let battery: CGRect
    let status: CGRect?
    let touchPlan: CarPlayGeometrySession.LayerPlan
    let adaptiveBMS: Bool
    let projection: CarPlayPaneProjection

    static func make(plan: CarPlayGeometrySession.LayerPlan, projection: CarPlayPaneProjection,
                     videoViewport: CGRect, safe: CGRect, preset: Bool,
                     batteryEnabled: Bool, explicitVehicleStatus: Bool = false) -> Self? {
        func validViewport(_ rect: CGRect) -> Bool {
            [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height,
             rect.maxX, rect.maxY].allSatisfy { $0.isFinite } &&
                rect.size.width > 0 && rect.size.height > 0 && projection.bounds.contains(rect)
        }
        guard validViewport(videoViewport), validViewport(safe),
              let surfaces = CarPlayGeometrySession.liveCardSurfacePlan(plan, actualDisplay: projection.display),
              let main = projection.frame(surfaces.main), let battery = projection.frame(surfaces.battery),
              videoViewport.contains(main), safe.contains(battery) else { return nil }
        let interactive = plan.backToFront[1].layer.touch == .receive
        guard !preset || batteryEnabled,
              !interactive || (batteryEnabled && safe.contains(main) && battery.width >= 44 && battery.height >= 44) else { return nil }
        var status: CGRect?
        if let warning = plan.backToFront.first(where: { $0.content == .warning }) {
            if explicitVehicleStatus && !preset {
                // An explicit local vehicle status binding uses the same real
                // ANT presenter as the preset. Keep all three panes disjoint
                // and within the measured safe area, with readable status.
                guard batteryEnabled, safe.contains(main),
                      let frame = projection.frame(warning.region), safe.contains(frame),
                      frame.width >= 44, frame.height >= 44,
                      battery.width >= 44, battery.height >= 44 else { return nil }
                status = frame
            } else {
                guard preset, let frame = projection.frame(warning.region), safe.contains(frame) else { return nil }
                status = frame
            }
        }
        if status != nil {
            for entry in plan.backToFront.dropFirst(2) where entry.content != .warning {
                guard let frame = projection.frame(entry.region), safe.contains(frame) else { return nil }
            }
        }
        return .init(main: main, battery: battery, status: status, touchPlan: plan,
                     adaptiveBMS: preset || interactive || (explicitVehicleStatus && status != nil), projection: projection)
    }
}


// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Conservative startup wire stage: allow one configured View Area and Safe Area
/// on the unchanged encoded raster. Dynamic resizing still requires separate
/// negotiation, HID remains tied to the full raster, and local composition is
/// unchanged.
enum CarPlayGeometryWire {
    typealias Rect = CarPlayDisplayGeometry.Rect
    enum Decision: Equatable {
        case unchanged, invalid, requiresCoordinatedResize, dynamicConflict
        case safeArea(Rect, drawOutside: Bool)
        case viewArea(Rect, safeArea: Rect, drawOutside: Bool)
    }
    static func decide(_ snapshot: CarPlayGeometrySession.Snapshot?, width: Int, height: Int, dynamic: Bool) -> Decision {
        guard let snapshot else { return .unchanged }
        switch snapshot.definition {
        case .absent: return .unchanged
        case .invalid: return .invalid
        case .defined(let definition):
            let p = definition.protocolPolicy
            guard p.display != nil || p.viewArea != nil || p.safeArea != nil || p.drawOutsideSafeArea != nil else { return .unchanged }
            guard definition.valid, snapshot.observed.valid else { return .invalid }
            guard !dynamic else { return .dynamicConflict }
            if p.display == nil && p.viewArea == nil && p.safeArea == nil { return .invalid }
            let raster = Rect(x: 0, y: 0, width: width, height: height)
            guard raster.valid, snapshot.rasterWidth == width, snapshot.rasterHeight == height else { return .requiresCoordinatedResize }
            // Startup path still advertises the encoded raster as the display.
            // Missing overrides inherit that wire baseline, not measured or
            // physical pixels.
            guard (p.display ?? raster) == raster else { return .requiresCoordinatedResize }
            let view = p.viewArea ?? raster
            guard raster.contains(view) else { return .invalid }
            // Missing safe area inherits the effective View Area so a startup
            // split layout does not need redundant duplicate coordinates.
            // Full-raster automatic Safe Area must retain measured fallback.
            if view == raster && p.safeArea == nil { return .unchanged }
            let safe = p.safeArea ?? view
            guard view.contains(safe) else { return .invalid }
            // If there is actual negotiated topology evidence, do not silently
            // replace it with a different startup baseline.
            if let display = snapshot.observed.display, display.origin == .negotiated, display.region != raster {
                return .requiresCoordinatedResize
            }
            if let negotiatedView = snapshot.observed.viewArea, negotiatedView.origin == .negotiated, negotiatedView.region != view {
                return .requiresCoordinatedResize
            }
            let drawOutside = p.drawOutsideSafeArea ?? true
            if definition.sharedWallpaper == true {
                guard snapshot.mode == "local", view == raster, drawOutside,
                      reservedStrip(.viewArea(safe, safeArea: safe, drawOutside: true), width: width, height: height) != nil else { return .invalid }
            }
            return view == raster ? .safeArea(safe, drawOutside: drawOutside)
                                  : .viewArea(view, safeArea: safe, drawOutside: drawOutside)
        }
    }
    /// The local full-canvas surface may omit UIKit's cutout inset only when
    /// the effective startup wire geometry still protects the measured region.
    /// An explicit startup View Area no longer represents a full local canvas.
    static func permitsLocalFullCanvas(measured: Rect?, width: Int, height: Int,
                                       decision: Decision, dynamic: Bool) -> Bool {
        let raster = Rect(x: 0, y: 0, width: width, height: height)
        guard !dynamic, let measured, raster.contains(measured) else { return false }
        switch decision {
        case let .safeArea(effective, drawOutside):
            return drawOutside && measured.contains(effective)
        case .viewArea:
            return false
        default:
            // Other decisions emit no override; CarPlayInfo retains measured fields.
            return true
        }
    }

    /// Preview-only crop, in the immutable startup raster coordinate space.
    /// Dynamic sessions have no fixed crop. Never infer a crop from black pixels.
    static func previewOperation(measured: Rect?, width: Int, height: Int,
                                 decision: Decision, dynamic: Bool) -> Rect? {
        let raster = Rect(x: 0, y: 0, width: width, height: height)
        guard !dynamic, raster.valid else { return nil }
        let candidate: Rect?
        switch decision {
        case let .safeArea(safe, _): candidate = safe
        case let .viewArea(view, safe, _): candidate = view.contains(safe) ? safe : nil
        default: candidate = measured
        }
        guard let candidate, raster.contains(candidate), candidate != raster else { return nil }
        return candidate
    }

    /// Startup configuration evidence only, not a transmission or peer acknowledgement.
    static func startupEvidence(measured: Rect?, width: Int, height: Int,
                                decision: Decision, dynamic: Bool) -> String {
        func describe(_ rect: Rect) -> String {
            "\(rect.x),\(rect.y),\(rect.width),\(rect.height)"
        }
        let raster = Rect(x: 0, y: 0, width: width, height: height)
        let validMeasured = measured.flatMap { raster.contains($0) ? $0 : nil }
        let measurement = validMeasured.map(describe) ?? "unknown"
        let prefix = "plannedRaster=\(width)x\(height) measuredSafeXYWH=\(measurement)"
        if dynamic { return prefix + " plannedSafeXYWH=unknown policy=dynamic plannedViewXYWH=unknown" }
        switch decision {
        case let .safeArea(rect, drawOutside):
            return prefix + " plannedSafeXYWH=\(describe(rect)) policy=explicit drawOutside=\(drawOutside) plannedViewXYWH=\(describe(raster))"
        case let .viewArea(view, safeArea, drawOutside):
            return prefix + " plannedSafeXYWH=\(describe(safeArea)) policy=explicitViewArea drawOutside=\(drawOutside) plannedViewXYWH=\(describe(view))"
        default:
            return prefix + " plannedSafeXYWH=\(describe(validMeasured ?? raster)) policy=\(validMeasured == nil ? "fallback" : "measured") drawOutside=true plannedViewXYWH=\(describe(raster))"
        }
    }

    /// Explicit shared mode only; ordinary measured/edited safe areas never reserve content.
    static func sharedOperation(_ snapshot: CarPlayGeometrySession.Snapshot?, decision: Decision, width: Int, height: Int) -> Rect? {
        guard let snapshot, snapshot.mode == "local", case let .defined(d) = snapshot.definition, d.sharedWallpaper == true,
              case let .safeArea(safe, drawOutside: true) = decision,
              reservedStrip(.viewArea(safe, safeArea: safe, drawOutside: true), width: width, height: height) != nil else { return nil }
        return safe
    }

    /// Reserved strip in full-raster coordinates, never a second video viewport.
    /// Only an unambiguous single-edge split is eligible for automatic mounting.
    static func reservedStrip(_ decision: Decision, width: Int, height: Int) -> Rect? {
        guard case let .viewArea(v, _, _) = decision else { return nil }
        let raster = Rect(x: 0, y: 0, width: width, height: height)
        guard raster.contains(v) else { return nil }
        for layout in [CarPlayDisplayGeometry.Layout.localLeft, .localRight, .localTop, .localBottom] {
            let horizontal = layout == .localLeft || layout == .localRight
            let pixels = horizontal ? width - v.width : height - v.height
            if let plan = CarPlayDisplayGeometry.Composition.plan(display: raster, layout: layout, localPixels: pixels), plan.carPlay == v { return plan.local }
        }
        return nil
    }

    /// Project reserved raster pixels through the existing aspect-fit video viewport.
    static func reservedFrame(_ strip: Rect, width: Int, height: Int, viewport: CGRect, safe: CGRect) -> CGRect? {
        let raster = Rect(x: 0, y: 0, width: width, height: height)
        guard raster.contains(strip), viewport.width > 0, viewport.height > 0,
              [viewport.minX, viewport.minY, viewport.width, viewport.height, safe.minX, safe.minY, safe.width, safe.height].allSatisfy({ $0.isFinite }) else { return nil }
        let scale = min(viewport.width / CGFloat(width), viewport.height / CGFloat(height))
        let x = viewport.midX - CGFloat(width) * scale / 2
        let y = viewport.midY - CGFloat(height) * scale / 2
        let frame = CGRect(x: x + CGFloat(strip.x) * scale, y: y + CGFloat(strip.y) * scale,
                           width: CGFloat(strip.width) * scale, height: CGFloat(strip.height) * scale).intersection(safe)
        guard !frame.isNull, frame.width >= 44, frame.height >= 44 else { return nil }
        return frame
    }

    /// Inspect only geometry in the actual serialized response, never identifiers or credentials.
    static func declarationEvidence(_ body: Data) -> String {
        guard let info = (try? PropertyListSerialization.propertyList(from: body, options: [], format: nil)) as? [String: Any],
              let display = (info["displays"] as? [[String: Any]])?.first,
              let areas = display["viewAreas"] as? [[String: Any]] else { return "unavailable" }
        func rect(_ fields: [String: Any]) -> String {
            guard let w = fields["widthPixels"] as? Int, let h = fields["heightPixels"] as? Int else { return "unknown" }
            return "\(fields["originXPixels"] as? Int ?? 0),\(fields["originYPixels"] as? Int ?? 0),\(w),\(h)"
        }
        let initial = display["initialViewArea"] as? Int ?? -1
        guard areas.indices.contains(initial) else { return "displayXYWH=\(rect(display)) areas=\(areas.count) initial=unknown" }
        let view = areas[initial]
        let safe = (view["safeArea"] as? [String: Any]).map(rect) ?? "unknown"
        return "displayXYWH=\(rect(display)) areas=\(areas.count) initial=\(initial) viewXYWH=\(rect(view)) safeXYWH=\(safe)"
    }

    static func safeFields(_ decision: Decision) -> [String: Any]? {
        let rect: Rect
        let drawOutside: Bool
        switch decision {
        case let .safeArea(value, drawOutside: flag): rect = value; drawOutside = flag
        case let .viewArea(_, safeArea: value, drawOutside: flag): rect = value; drawOutside = flag
        default: return nil
        }
        var fields: [String: Any] = rect.fields.mapValues { $0 as Any }
        fields["drawUIOutsideSafeArea"] = drawOutside
        return fields
    }

    /// Returns a full View Area object only when startup geometry declares a
    /// non-full region. Full-raster decisions keep the legacy baseline wiring.
    static func viewFields(_ decision: Decision) -> [String: Any]? {
        guard case let .viewArea(rect, safeArea, drawOutside) = decision else { return nil }
        var fields: [String: Any] = rect.fields.mapValues { $0 as Any }
        var safe: [String: Any] = safeArea.fields.mapValues { $0 as Any }
        safe["drawUIOutsideSafeArea"] = drawOutside
        fields["safeArea"] = safe
        return fields
    }
}

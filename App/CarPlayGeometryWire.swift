// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Conservative first wire stage: only an explicitly configured safe area on
/// an unchanged full raster. A different display/view needs coordinated HID,
/// rendering and negotiation, so it must not silently alter the live stream.
enum CarPlayGeometryWire {
    typealias Rect = CarPlayDisplayGeometry.Rect
    enum Decision: Equatable {
        case unchanged, invalid, requiresCoordinatedResize, dynamicConflict
        case safeArea(Rect, drawOutside: Bool)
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
            let raster = Rect(x: 0, y: 0, width: width, height: height)
            guard raster.valid, snapshot.rasterWidth == width, snapshot.rasterHeight == height else { return .requiresCoordinatedResize }
            // CarPlayInfo declares a full-raster display and view in this static
            // path. Missing overrides inherit that wire baseline, not measured
            // physical screen pixels (which can differ from the encoded raster).
            guard (p.display ?? raster) == raster, (p.viewArea ?? raster) == raster else { return .requiresCoordinatedResize }
            // If there is actual negotiated topology evidence, do not silently
            // replace a non-full negotiated region with the static baseline.
            for evidence in [snapshot.observed.display, snapshot.observed.viewArea].compactMap({ $0 }) {
                if evidence.origin == .negotiated && evidence.region != raster { return .requiresCoordinatedResize }
            }
            guard let safe = p.safeArea, raster.contains(safe) else { return .invalid }
            return .safeArea(safe, drawOutside: p.drawOutsideSafeArea ?? true)
        }
    }
    /// The local full-canvas surface may omit UIKit's cutout inset only when
    /// the effective static wire safe area still protects the measured region.
    /// Explicit policy wins on the wire; it cannot silently authorize local
    /// edge-to-edge rendering if it weakens the measured protection.
    static func permitsLocalFullCanvas(measured: Rect?, width: Int, height: Int,
                                       decision: Decision, dynamic: Bool) -> Bool {
        let raster = Rect(x: 0, y: 0, width: width, height: height)
        guard !dynamic, let measured, raster.contains(measured) else { return false }
        if case let .safeArea(effective, drawOutside) = decision {
            return drawOutside && measured.contains(effective)
        }
        // Other decisions emit no override; CarPlayInfo retains measured fields.
        return true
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
        if dynamic { return prefix + " plannedSafeXYWH=unknown policy=dynamic" }
        if case let .safeArea(rect, drawOutside) = decision {
            return prefix + " plannedSafeXYWH=\(describe(rect)) policy=explicit drawOutside=\(drawOutside)"
        }
        return prefix + " plannedSafeXYWH=\(describe(validMeasured ?? raster)) policy=\(validMeasured == nil ? "fallback" : "measured") drawOutside=true"
    }

    static func safeFields(_ decision: Decision) -> [String: Any]? {
        guard case let .safeArea(rect, drawOutside) = decision else { return nil }
        var fields: [String: Any] = rect.fields.mapValues { $0 as Any }
        fields["drawUIOutsideSafeArea"] = drawOutside
        return fields
    }
}

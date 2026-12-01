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
            guard definition.valid, let geometry = snapshot.protocolCandidate, geometry.valid else { return .invalid }
            guard !dynamic else { return .dynamicConflict }
            let raster = Rect(x: 0, y: 0, width: width, height: height)
            guard raster.valid, snapshot.rasterWidth == width, snapshot.rasterHeight == height,
                  geometry.display?.region == raster, geometry.viewArea?.region == raster else { return .requiresCoordinatedResize }
            guard let safe = p.safeArea, raster.contains(safe) else { return .invalid }
            return .safeArea(safe, drawOutside: p.drawOutsideSafeArea ?? true)
        }
    }
    static func safeFields(_ decision: Decision) -> [String: Any]? {
        guard case let .safeArea(rect, drawOutside) = decision else { return nil }
        var fields: [String: Any] = rect.fields.mapValues { $0 as Any }
        fields["drawUIOutsideSafeArea"] = drawOutside
        return fields
    }
}

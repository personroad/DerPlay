// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Display-only rules: use real presentation geometry, not transport state.
/// The R518 aspect-fit and normalized HID mappings remain unchanged.
enum DerPlayVideoInteractionPolicy {
    // Classify existing codec NAL type evidence for local presentation only.
    // No change to what the renderer receives. AVC VCL types include extensions.
    static func isPictureNALType(_ type: UInt8?, isHEVC: Bool) -> Bool {
        guard let type else { return false }
        return isHEVC ? type <= 31 : (1...5).contains(type) || (19...21).contains(type)
    }

    static func videoIsPortrait(presentation: CGSize?, declaredWidth: Int, declaredHeight: Int) -> Bool {
        if let size = presentation, size.width.isFinite, size.height.isFinite,
           size.width > 0, size.height > 0, size.width != size.height {
            return size.height > size.width
        }
        return declaredHeight > declaredWidth
    }

    /// Only a new touch beginning on visible video may own a HID contact.
    /// Once accepted, the existing R518 mapping clamps movement to the edge.
    static func acceptsNewTouch(_ point: CGPoint, presentation: CGSize?, bounds: CGRect) -> Bool {
        guard point.x.isFinite, point.y.isFinite, let presentation,
              let rect = FullscreenSafeAreaGeometry.aspectFitRect(videoSize: presentation, in: bounds) else { return false }
        return point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }
}

/// Owns the native transition tokens, not the upstream video surface or session.
/// A delayed completion must match the current token before changing state.
struct DerPlayFullscreenLifecycle {
    private(set) var entryID: UUID?
    private(set) var exitID: UUID?
    private(set) var stopPending = false
    private(set) var geometryID: UUID?
    var isTransitioning: Bool { entryID != nil || exitID != nil }
    var isGeometryStable: Bool { !isTransitioning && geometryID == nil && !stopPending }

    mutating func beginEntry() -> UUID {
        let id = UUID(); entryID = id; stopPending = false; return id
    }
    mutating func finishEntry(_ id: UUID) -> Bool {
        guard entryID == id else { return false }; entryID = nil; return true
    }
    mutating func beginExit() -> UUID? {
        guard entryID == nil, exitID == nil else { return nil }; let id = UUID(); exitID = id; return id
    }
    mutating func cancelExit(_ id: UUID) -> Bool {
        guard exitID == id else { return false }; exitID = nil; return true
    }
    mutating func deferStopIfTransitioning() -> Bool {
        guard isTransitioning else { return false }; stopPending = true; return true
    }
    mutating func beginGeometry() -> UUID { let id = UUID(); geometryID = id; return id }
    mutating func finishGeometry(_ id: UUID) -> Bool {
        guard geometryID == id else { return false }; geometryID = nil; return true
    }
    mutating func resetNative() { entryID = nil; exitID = nil; stopPending = false }
    mutating func resetGeometry() { geometryID = nil }
}

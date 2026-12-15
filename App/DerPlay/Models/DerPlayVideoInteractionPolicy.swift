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

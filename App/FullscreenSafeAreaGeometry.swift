// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CoreGraphics

/// Pure geometry policy for the local iPhone fullscreen surface.
/// UIKit exposes safe-area insets, not the exact notch/Dynamic Island shape.  When
/// landscape insets clearly identify one larger obstruction edge, use only that
/// edge; when they are symmetric, retain both side insets conservatively.
enum FullscreenSafeAreaGeometry {
    enum Orientation { case portrait, landscape }
    enum Edge: String, Equatable { case none, top, left, right, bothSides }
    enum Confidence: String, Equatable { case unobstructed, directionalInset, conservativeSymmetricInsets }

    struct Insets: Equatable {
        let top: CGFloat
        let left: CGFloat
        let bottom: CGFloat
        let right: CGFloat

        static let zero = Insets(top: 0, left: 0, bottom: 0, right: 0)
    }

    struct Plan: Equatable {
        let canvas: CGRect
        let contentRect: CGRect
        let edge: Edge
        let confidence: Confidence

        var aspectRatio: CGFloat? {
            guard contentRect.width > 0, contentRect.height > 0 else { return nil }
            return contentRect.width / contentRect.height
        }
    }

    /// A 28pt threshold avoids treating ordinary status-bar/corner margins as a cutout.
    /// Landscape asymmetry must be at least 8pt before choosing one side exclusively.
    static func plan(bounds: CGRect, safeAreaInsets: Insets, orientation: Orientation,
                     cutoutThreshold: CGFloat = 28, sideAsymmetryThreshold: CGFloat = 8) -> Plan? {
        let values = [bounds.minX, bounds.minY, bounds.width, bounds.height,
                      safeAreaInsets.top, safeAreaInsets.left, safeAreaInsets.bottom, safeAreaInsets.right,
                      cutoutThreshold, sideAsymmetryThreshold]
        guard values.allSatisfy(\.isFinite), bounds.width > 0, bounds.height > 0,
              safeAreaInsets.top >= 0, safeAreaInsets.left >= 0,
              safeAreaInsets.bottom >= 0, safeAreaInsets.right >= 0,
              cutoutThreshold > 0, sideAsymmetryThreshold >= 0 else { return nil }

        let top = min(safeAreaInsets.top, bounds.height)
        let left = min(safeAreaInsets.left, bounds.width)
        let right = min(safeAreaInsets.right, bounds.width)

        switch orientation {
        case .portrait:
            // The top band protects the notch/Dynamic Island.  The bottom Home
            // Indicator band intentionally remains part of the visible video area.
            guard top >= cutoutThreshold else {
                return Plan(canvas: bounds, contentRect: bounds, edge: .none, confidence: .unobstructed)
            }
            let rect = CGRect(x: bounds.minX, y: bounds.minY + top,
                              width: bounds.width, height: bounds.height - top)
            guard rect.height > 0 else { return nil }
            return Plan(canvas: bounds, contentRect: rect, edge: .top, confidence: .directionalInset)

        case .landscape:
            let largest = max(left, right)
            guard largest >= cutoutThreshold else {
                return Plan(canvas: bounds, contentRect: bounds, edge: .none, confidence: .unobstructed)
            }
            if abs(left - right) >= sideAsymmetryThreshold {
                if left > right {
                    let rect = CGRect(x: bounds.minX + left, y: bounds.minY,
                                      width: bounds.width - left, height: bounds.height)
                    guard rect.width > 0 else { return nil }
                    return Plan(canvas: bounds, contentRect: rect, edge: .left, confidence: .directionalInset)
                } else {
                    let rect = CGRect(x: bounds.minX, y: bounds.minY,
                                      width: bounds.width - right, height: bounds.height)
                    guard rect.width > 0 else { return nil }
                    return Plan(canvas: bounds, contentRect: rect, edge: .right, confidence: .directionalInset)
                }
            }
            // UIKit does not expose the notch's exact shape.  Equal left/right
            // insets cannot safely tell us which side is the notch versus corners.
            // Keep both side insets rather than risking content under the cutout.
            let width = bounds.width - left - right
            guard width > 0 else { return nil }
            let rect = CGRect(x: bounds.minX + left, y: bounds.minY,
                              width: width, height: bounds.height)
            return Plan(canvas: bounds, contentRect: rect, edge: .bothSides,
                        confidence: .conservativeSymmetricInsets)
        }
    }

    /// Matches AVPlayer's aspect-fit display geometry for a video inside a view.
    static func aspectFitRect(videoSize: CGSize, in bounds: CGRect) -> CGRect? {
        guard videoSize.width.isFinite, videoSize.height.isFinite,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              videoSize.width > 0, videoSize.height > 0,
              bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height)
        let width = videoSize.width * scale
        let height = videoSize.height * scale
        guard scale.isFinite, width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                      width: width, height: height)
    }

    /// Converts a view-local touch to the same normalized video coordinates used by HID.
    /// Letterbox touches retain the legacy edge-clamping behavior.
    static func normalizedTouch(_ point: CGPoint, videoSize: CGSize, in bounds: CGRect) -> CGPoint? {
        guard point.x.isFinite, point.y.isFinite,
              let videoRect = aspectFitRect(videoSize: videoSize, in: bounds) else { return nil }
        return CGPoint(x: min(max((point.x - videoRect.minX) / videoRect.width, 0), 1),
                       y: min(max((point.y - videoRect.minY) / videoRect.height, 0), 1))
    }
}

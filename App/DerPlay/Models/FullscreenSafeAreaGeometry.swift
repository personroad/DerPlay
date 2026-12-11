// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Pure geometry policy for the local iPhone fullscreen surface.
/// UIKit exposes safe-area insets, not the exact notch/Dynamic Island shape.  When
/// landscape insets clearly identify one larger obstruction edge, use only that
/// edge; when they are symmetric, retain both side insets conservatively.
enum FullscreenSafeAreaGeometry {
    /// Protocol safe-area coordinates are raster pixels. A merely proportional
    /// stream is not evidence that the sender preserved those coordinates.
    static func matchesProtocolRaster(_ actual: CGSize?, width: Int, height: Int) -> Bool {
        guard let actual, width > 0, height > 0 else { return false }
        return actual.width == CGFloat(width) && actual.height == CGFloat(height)
    }

    /// The encoded raster can differ from the displayed picture when CoreMedia
    /// reports a clean aperture or non-square pixels.  Keep this aspect check
    /// separate from protocol-raster identity, whose coordinates are encoded pixels.
    static func matchesCanvasAspect(_ presentationSize: CGSize?, width: Int, height: Int,
                                    relativeTolerance: CGFloat = 0.001) -> Bool {
        guard let presentationSize, width > 0, height > 0,
              presentationSize.width.isFinite, presentationSize.height.isFinite,
              presentationSize.width > 0, presentationSize.height > 0,
              relativeTolerance.isFinite, relativeTolerance >= 0, relativeTolerance <= 0.01 else { return false }
        let actual = presentationSize.width / presentationSize.height
        let expected = CGFloat(width) / CGFloat(height)
        guard actual.isFinite, expected.isFinite, expected > 0 else { return false }
        return abs(actual - expected) <= expected * relativeTolerance
    }

    /// A matching stream does not establish that the current UIKit viewport
    /// has the same shape. During rotation or window resizing keep local insets.
    static func matchesViewportAspect(_ bounds: CGRect, width: Int, height: Int) -> Bool {
        guard bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.size.width > 0, bounds.size.height > 0 else { return false }
        return matchesCanvasAspect(bounds.size, width: width, height: height)
    }

    /// Model bounds must cover the actual full scene, not just have the same
    /// aspect ratio. UIKit may animate the presentation transform separately.
    static func matchesFullWindowDestination(_ viewport: CGRect, window: CGRect, scene: CGRect,
                                             tolerance: CGFloat = 0.5) -> Bool {
        func valid(_ rect: CGRect) -> Bool {
            rect.width > 0 && rect.height > 0 &&
            [rect.minX, rect.minY, rect.maxX, rect.maxY, rect.width, rect.height].allSatisfy(\.isFinite)
        }
        guard valid(viewport), valid(window), valid(scene), tolerance.isFinite,
              tolerance >= 0, tolerance <= 1 else { return false }
        func matches(_ a: CGSize, _ b: CGSize) -> Bool {
            abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
        }
        return matches(viewport.size, window.size) && matches(window.size, scene.size)
    }

    /// A native rotation callback supplies the target root size. The window or
    /// scene may still report the opposite orientation, but the physical side
    /// lengths must be identical. The viewport itself must already be the exact
    /// target, not an intermediate or merely proportional rectangle.
    static func matchesRotatingFullWindowDestination(_ viewport: CGRect, target: CGSize,
                                                      window: CGRect, scene: CGRect) -> Bool {
        let targetRect = CGRect(origin: .zero, size: target)
        guard matchesFullWindowDestination(viewport, window: targetRect, scene: targetRect) else { return false }
        func ordered(_ rect: CGRect) -> CGRect {
            CGRect(origin: rect.origin, size: CGSize(width: max(rect.width, rect.height),
                                                     height: min(rect.width, rect.height)))
        }
        return matchesFullWindowDestination(ordered(targetRect), window: ordered(window), scene: ordered(scene))
    }

    /// Full-canvas layout is only safe after UIKit has settled the destination viewport.
    /// During presentation, dismissal or rotation, keep local safe-area protection even
    /// when an intermediate animation frame happens to have the target aspect ratio.
    static func allowsFullCanvasViewport(_ bounds: CGRect, width: Int, height: Int,
                                         isStable: Bool) -> Bool {
        guard isStable else { return false }
        return matchesViewportAspect(bounds, width: width, height: height)
    }

    /// Separate the planned layout gap from the additional aspect-fit gap.
    /// This is a geometry prediction, not a measurement of decoded pixels.
    static func bottomGapEvidence(viewport: CGRect, surface: CGRect, presentation: CGSize?) -> String {
        func valid(_ rect: CGRect) -> Bool {
            rect.width > 0 && rect.height > 0 &&
                [rect.minX, rect.minY, rect.maxX, rect.maxY, rect.width, rect.height].allSatisfy(\.isFinite)
        }
        func number(_ value: CGFloat) -> String {
            String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
        }
        guard valid(viewport), valid(surface) else { return "layoutBottomGap=unknown aspectFitBottomGap=unknown" }
        let layoutGap = max(0, viewport.maxY - surface.maxY)
        guard let presentation, let picture = aspectFitRect(videoSize: presentation, in: surface), valid(picture) else {
            return "layoutBottomGap=\(number(layoutGap)) aspectFitBottomGap=unknown"
        }
        return "layoutBottomGap=\(number(layoutGap)) aspectFitBottomGap=\(number(max(0, surface.maxY - picture.maxY)))"
    }

    /// Model-layer frame sampled before the next constraint update. Do not confuse
    /// a pending layout pass, a transition, or decoded pixels with settled geometry.
    static func observedBottomEvidence(viewport: CGRect, planned: CGRect, observed: CGRect, stable: Bool) -> String {
        func valid(_ rect: CGRect) -> Bool {
            rect.width > 0 && rect.height > 0 &&
                [rect.minX, rect.minY, rect.maxX, rect.maxY, rect.width, rect.height].allSatisfy(\.isFinite)
        }
        guard stable, valid(viewport), valid(planned), valid(observed) else {
            return "observedBottomGap=unknown frameMatchesPlan=unknown"
        }
        let gap = max(0, viewport.maxY - observed.maxY)
        guard gap.isFinite else { return "observedBottomGap=unknown frameMatchesPlan=unknown" }
        let matches = zip([planned.minX, planned.minY, planned.maxX, planned.maxY],
                          [observed.minX, observed.minY, observed.maxX, observed.maxY]).allSatisfy { abs($0.0 - $0.1) <= 0.5 }
        let number = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double(gap))
        return "observedBottomGap=\(number) frameMatchesPlan=\(matches ? "yes" : "no")"
    }

    /// Rounded diagnostic values only; never use these strings for layout decisions.
    static func evidenceLine(width: Int, height: Int, raster: CGSize?, presentation: CGSize?,
                             viewport: CGRect, stable: Bool, protocolEligible: Bool,
                             measuredInsets: Insets, appliedInsets: Insets, multiRegion: Bool) -> String {
        func number(_ value: CGFloat) -> String {
            guard value.isFinite else { return "invalid" }
            return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
        }
        func size(_ value: CGSize?) -> String {
            guard let value else { return "unknown" }
            return number(value.width) + "x" + number(value.height)
        }
        func edges(_ value: Insets) -> String {
            [value.top, value.left, value.bottom, value.right].map(number).joined(separator: ",")
        }
        let rasterOK = matchesProtocolRaster(raster, width: width, height: height)
        let presentationOK = matchesCanvasAspect(presentation, width: width, height: height)
        let viewportOK = matchesViewportAspect(viewport, width: width, height: height)
        let eligible = protocolEligible && rasterOK && presentationOK && viewportOK && stable
        return "R384 fullscreen geometry requested=\(width)x\(height) raster=\(size(raster)) presentation=\(size(presentation)) viewport=\(size(viewport.size)) stable=\(stable) protocolEligible=\(protocolEligible) rasterOK=\(rasterOK) presentationOK=\(presentationOK) viewportOK=\(viewportOK) fullCanvasEligible=\(eligible) measuredTLBR=\(edges(measuredInsets)) appliedFallbackTLBR=\(edges(appliedInsets)) multiRegion=\(multiRegion)"
    }

    /// Independent, bounded, in-memory history. General connection logs can roll
    /// over before the user leaves fullscreen to copy geometry evidence.
    struct EvidenceHistory {
        private static let capacity = 128
        private var entries: [String] = []
        private var dropped = 0
        private var sessionSequence = 0
        private var recordSequence = 0
        private var activeContext: String?
        var hasActiveSession: Bool { activeContext != nil }

        // A process-local ordinal, not a device or connection identifier.
        mutating func beginSession(configuration: String,
                                   uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            endSession()
            sessionSequence += 1
            activeContext = "session=\(sessionSequence) \(configuration)"
            append("session began", uptime: uptime)
        }

        mutating func endSession(uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            guard activeContext != nil else { return }
            append("session ended", uptime: uptime)
            activeContext = nil
        }

        /// Add monotonic process uptime and a process-local record ordinal so
        /// geometry changes can be ordered against ordinary app logs without
        /// exposing wall-clock time or a device identifier. The injectable
        /// uptime keeps the production formatter deterministic in tests.
        mutating func append(_ evidence: String, uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
            recordSequence += 1
            let safeUptime = uptime.isFinite && uptime >= 0 ? uptime : 0
            let clock = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), safeUptime)
            let record = "record=\(recordSequence) uptime=\(clock)s"
            let context = activeContext.map { "\($0) " } ?? ""
            entries.append("\(record) \(context)\(evidence)")
            if entries.count > Self.capacity {
                entries.removeFirst()
                dropped += 1
            }
        }

        mutating func clear() {
            entries.removeAll()
            dropped = 0
        }

        var report: String? {
            guard !entries.isEmpty else { return nil }
            return (["R388 fullscreen geometry report clock=process-uptime-seconds retained=\(entries.count) dropped=\(dropped)",
                     "Local geometry only; not proof of remote Safe Area compliance."] + entries).joined(separator: "\n")
        }
    }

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
              cutoutThreshold > 0, sideAsymmetryThreshold >= 0,
              bounds.size.width > 0, bounds.size.height > 0,
              bounds.maxX.isFinite, bounds.maxY.isFinite,
              safeAreaInsets.top + safeAreaInsets.bottom < bounds.height,
              safeAreaInsets.left + safeAreaInsets.right < bounds.width else { return nil }

        // Validate the whole measurement even when the visible-video policy
        // intentionally ignores one edge. Clamping invalid insets could turn
        // a transient layout into apparently valid persistent evidence.
        let top = safeAreaInsets.top
        let left = safeAreaInsets.left
        let right = safeAreaInsets.right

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

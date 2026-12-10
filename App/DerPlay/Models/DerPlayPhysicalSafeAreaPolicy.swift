// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct LocalPhoneGeometryEvidence: Codable, Equatable {
    struct ScreenSignature: Codable, Equatable {
        let logicalShortSide: Double
        let logicalLongSide: Double
        let nativeShortSide: Double
        let nativeLongSide: Double
        let scale: Double
        let nativeScale: Double
        let systemVersion: String

        var landscapeCanvasRatio: (width: Int, height: Int)? {
            guard [logicalShortSide, logicalLongSide, nativeShortSide, nativeLongSide, scale, nativeScale]
                .allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }) else { return nil }
            return LocalPhoneGeometryEvidence.ratio(width: logicalLongSide, height: logicalShortSide,
                containerWidth: logicalLongSide, containerHeight: logicalShortSide)
        }
    }
    let signature: ScreenSignature
    let width: Double
    let height: Double
    let containerWidth: Double
    let containerHeight: Double
    struct MeasuredInsets: Codable, Equatable {
        let top: Double
        let left: Double
        let bottom: Double
        let right: Double
    }
    var measuredInsets: MeasuredInsets? = nil
    var measurementDirection: Int? = nil

    /// A present measurement must describe a nonempty physical safe rectangle.
    /// Missing insets are legacy ratio-only evidence, not a measured zero inset.
    private func validMeasuredInsets(_ insets: MeasuredInsets) -> Bool {
        guard [containerWidth, containerHeight].allSatisfy({ $0.isFinite && $0 > 0 }),
              [insets.top, insets.left, insets.bottom, insets.right].allSatisfy({ $0.isFinite && $0 >= 0 }) else { return false }
        return insets.top + insets.bottom < containerHeight && insets.left + insets.right < containerWidth
    }

    // R258: keep canvas and content geometry independent. Both landscape directions
    // use the larger measured side inset because the peer has one static safeArea.
    // UIKit does not identify the precise cutout shape. Do not guess its position.
    func protocolSafeArea(for current: ScreenSignature, rasterWidth: Int, rasterHeight: Int) -> LocalProtocolSafeArea? {
        guard ratio(for: current) != nil, let insets = measuredInsets,
              (320...16384).contains(rasterWidth), (320...16384).contains(rasterHeight),
              rasterWidth > rasterHeight,
              validMeasuredInsets(insets) else { return nil }
        let side = max(insets.left, insets.right)
        guard side * 2 < containerWidth else { return nil }
        let x = Int(ceil(side / containerWidth * Double(rasterWidth)))
        let y = Int(ceil(insets.top / containerHeight * Double(rasterHeight)))
        // R397: measured bottom remains evidence, not an operational inset.
        // The Home Indicator does not reserve CarPlay content space.
        let result = LocalProtocolSafeArea(x: x, y: y, width: rasterWidth - 2 * x, height: rasterHeight - y)
        return result.isValid(canvasWidth: rasterWidth, canvasHeight: rasterHeight) ? result : nil
    }

    /// Native display pixels, never the CarPlay encoder raster. A cached
    /// measurement for the same screen/OS can seed an editable layout, but the
    /// live renderer must still check the actual safe area before mounting.
    struct PhysicalCanvas: Equatable {
        let width: Int, height: Int, x: Int, y: Int, usableWidth: Int, usableHeight: Int
    }
    func physicalCanvas(for current: ScreenSignature) -> PhysicalCanvas? {
        guard ratio(for: current) != nil, let insets = measuredInsets,
              measurementDirection == 3 || measurementDirection == 4,
              validMeasuredInsets(insets),
              let w = Int(exactly: current.nativeLongSide), let h = Int(exactly: current.nativeShortSide),
              (320...16384).contains(w), (320...16384).contains(h), w > h else { return nil }
        // Use the larger measured side on both edges, not the side of a
        // presumed cutout. Include measured top and bottom; round inward.
        let side = max(insets.left, insets.right)
        guard side * 2 < containerWidth else { return nil }
        let x = Int(ceil(side / containerWidth * Double(w)))
        let y = Int(ceil(insets.top / containerHeight * Double(h)))
        let bottom = Int(ceil(insets.bottom / containerHeight * Double(h)))
        guard w - 2 * x > 0, h - y - bottom > 0 else { return nil }
        return .init(width: w, height: h, x: x, y: y, usableWidth: w - 2 * x, usableHeight: h - y - bottom)
    }

    /// Full encoded canvas ratio comes from the screen signature, not the
    /// smaller safe content rectangle measured inside the fullscreen window.
    func canvasRatio(for current: ScreenSignature) -> (width: Int, height: Int)? {
        guard signature == current,
              [current.logicalShortSide, current.logicalLongSide, current.nativeShortSide, current.nativeLongSide,
               current.scale, current.nativeScale].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }),
              current.logicalLongSide > current.logicalShortSide,
              abs(containerWidth - current.logicalLongSide) <= 1,
              abs(containerHeight - current.logicalShortSide) <= 1 else { return nil }
        return current.landscapeCanvasRatio
    }

    func ratio(for current: ScreenSignature) -> (width: Int, height: Int)? {
        guard signature == current,
              [current.logicalShortSide, current.logicalLongSide, current.nativeShortSide, current.nativeLongSide,
               current.scale, current.nativeScale].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }),
              current.logicalLongSide > current.logicalShortSide,
              abs(containerWidth - current.logicalLongSide) <= 1,
              abs(containerHeight - current.logicalShortSide) <= 1 else { return nil }
        if let insets = measuredInsets, !validMeasuredInsets(insets) { return nil }
        return Self.ratio(width: width, height: height, containerWidth: containerWidth, containerHeight: containerHeight)
    }

    static func ratio(width: Double, height: Double, containerWidth: Double, containerHeight: Double) -> (width: Int, height: Int)? {
        guard [width, height, containerWidth, containerHeight].allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }),
              containerWidth > containerHeight, width > height,
              width <= containerWidth, height <= containerHeight else { return nil }
        // Work in logical points, not physical pixels. First retain hundredth-point
        // precision; if coprime terms exceed the existing encoder planner limit,
        // approximate at a bounded scale. Reject unusable geometry rather than trap.
        func reduce(_ w: Int, _ h: Int) -> (width: Int, height: Int)? {
            guard h > 0, w > h else { return nil }
            var a = w, b = h
            while b != 0 { let remainder = a % b; a = b; b = remainder }
            let result = (width: w / a, height: h / a)
            return result.width <= 16_384 && result.height <= 16_384 ? result : nil
        }
        let w = Int((width * 100).rounded()), h = Int((height * 100).rounded())
        guard h > 0, w > h else { return nil }
        if let exact = reduce(w, h) { return exact }
        let factor = min(100.0, 16_384.0 / width)
        return reduce(Int((width * factor).rounded()), Int((height * factor).rounded()))
    }
}

struct LocalProtocolSafeArea: Equatable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    func isValid(canvasWidth: Int, canvasHeight: Int) -> Bool {
        guard canvasWidth > 0, canvasHeight > 0, x >= 0, y >= 0,
              x < canvasWidth, y < canvasHeight, width > 0, height > 0 else { return false }
        return width <= canvasWidth - x && height <= canvasHeight - y
    }

    var fields: [String: Any] {
        ["originXPixels": x, "originYPixels": y, "widthPixels": width, "heightPixels": height,
         "drawUIOutsideSafeArea": true]
    }
}


/// Scope guard for the optional local-only R518 Safe Area declaration. Do not
/// resize the upstream raster, alter its View Area, or apply this to external outputs.
enum DerPlayPhysicalSafeAreaPolicy {
    // R518 persisted a measured landscape sample using the exact screen/OS
    // signature. Keep this bounded, validated cache separate from live geometry.
    static func restoredMeasurement(_ data: Data?, signature: LocalPhoneGeometryEvidence.ScreenSignature) -> LocalPhoneGeometryEvidence? {
        guard let data, data.count <= 4096,
              let sample = try? JSONDecoder().decode(LocalPhoneGeometryEvidence.self, from: data),
              validMeasurement(sample, signature: signature) else { return nil }
        return sample
    }

    static func encodedMeasurement(_ sample: LocalPhoneGeometryEvidence) -> Data? {
        guard validMeasurement(sample, signature: sample.signature),
              let data = try? JSONEncoder().encode(sample), data.count <= 4096 else { return nil }
        return data
    }

    private static func validMeasurement(_ sample: LocalPhoneGeometryEvidence,
                                         signature: LocalPhoneGeometryEvidence.ScreenSignature) -> Bool {
        (sample.measurementDirection == 3 || sample.measurementDirection == 4) &&
            sample.protocolSafeArea(for: signature, rasterWidth: 1280, rasterHeight: 720) != nil
    }

    static func declaration(enabled: Bool, localOnly: Bool, viewAreaIsFull: Bool,
                            evidence: LocalPhoneGeometryEvidence?, signature: LocalPhoneGeometryEvidence.ScreenSignature?,
                            width: Int, height: Int) -> LocalProtocolSafeArea? {
        guard enabled, localOnly, viewAreaIsFull, let evidence, let signature,
              evidence.measurementDirection == 3 || evidence.measurementDirection == 4,
              FullscreenSafeAreaGeometry.matchesCanvasAspect(
                CGSize(width: signature.logicalLongSide, height: signature.logicalShortSide), width: width, height: height),
              let safe = evidence.protocolSafeArea(for: signature, rasterWidth: width, rasterHeight: height),
              safe.width >= 320, safe.height >= 320 else { return nil }
        return safe
    }
}

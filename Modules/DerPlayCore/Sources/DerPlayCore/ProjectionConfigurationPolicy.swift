/// DerPlay-owned product configuration policy. Catalog order is persisted by index;
/// retain the existing choices, geometry budget and byte-based Wi-Fi limits.
public enum ProjectionConfigurationPolicy {
    public struct Resolution {
        public let label: String
        public let width: Int
        public let height: Int
    }
    /// Offered display sizes, landscape. Index order matches the settings control.
    public static let resolutions = [
        Resolution(label: "480P", width: 800, height: 480),
        Resolution(label: "720P", width: 1280, height: 720),
        Resolution(label: "1080P", width: 1920, height: 1080),
        Resolution(label: "2K", width: 2560, height: 1440),
        Resolution(label: "4K", width: 3840, height: 2160)
    ]
    public static let defaultResolutionIndex = 1

    /// User-facing quality tier relative to the most recent valid peer raster.
    /// The standard tier preserves the peer report; low/high move one rung on
    /// the same landscape/portrait short-edge ladder while preserving aspect.
    public enum ResolutionTier: Int, CaseIterable {
        case low = 0
        case standard = 1
        case high = 2
    }

    private static let resolutionShortEdges = [480, 720, 1080, 1440, 2160]

    public static func tieredRaster(width: Int, height: Int, tier: ResolutionTier) -> (width: Int, height: Int)? {
        guard let source = automaticPeerRaster(width: width, height: height) else { return nil }
        // Standard is exact: never quantize a non-standard peer report to the ladder.
        if tier == .standard { return source }
        let shortEdge = min(source.width, source.height)
        let sourceLevel = resolutionShortEdges.indices.min { lhs, rhs in
            let leftDistance = abs(resolutionShortEdges[lhs] - shortEdge)
            let rightDistance = abs(resolutionShortEdges[rhs] - shortEdge)
            return leftDistance == rightDistance ? resolutionShortEdges[lhs] > resolutionShortEdges[rhs]
                                                 : leftDistance < rightDistance
        } ?? 1
        let targetLevel = min(resolutionShortEdges.count - 1,
                              max(0, sourceLevel + tier.rawValue - ResolutionTier.standard.rawValue))
        let targetShortEdge = resolutionShortEdges[targetLevel]
        let scale = Double(targetShortEdge) / Double(shortEdge)
        var outWidth = max(2, Int((Double(source.width) * scale / 2).rounded()) * 2)
        var outHeight = max(2, Int((Double(source.height) * scale / 2).rounded()) * 2)

        // Keep the established native envelope, including 4K portrait/landscape.
        let maxEdge = 3840.0
        let maxArea = Double(3840 * 2160)
        let fit = min(1.0,
                      maxEdge / Double(max(outWidth, outHeight)),
                      (maxArea / Double(outWidth * outHeight)).squareRoot())
        if fit < 1 {
            outWidth = max(2, Int((Double(outWidth) * fit / 2).rounded()) * 2)
            outHeight = max(2, Int((Double(outHeight) * fit / 2).rounded()) * 2)
        }
        guard supportsRequestedRaster(width: outWidth, height: outHeight) else { return nil }
        return (outWidth, outHeight)
    }

    /// With no peer report, retain the historical 720P fallback as the standard
    /// baseline and move one tier down/up. It is only a startup fallback.
    public static func fallbackRaster(tier: ResolutionTier) -> (width: Int, height: Int) {
        let index = min(resolutions.count - 1,
                        max(0, defaultResolutionIndex + tier.rawValue - ResolutionTier.standard.rawValue))
        let item = resolutions[index]
        return (item.width, item.height)
    }

    public struct AspectRatio {
        public let width: Int
        public let height: Int
        public init(width: Int, height: Int) { self.width = width; self.height = height }
        public var title: String { "\(width):\(height)" }
    }
    public static let aspectRatios = [
        AspectRatio(width: 16, height: 9), .init(width: 16, height: 10),
        .init(width: 4, height: 3), .init(width: 3, height: 2), .init(width: 1, height: 1),
        .init(width: 21, height: 9), .init(width: 32, height: 9),
        .init(width: 3, height: 1), .init(width: 4, height: 1),
        .init(width: 3, height: 4), .init(width: 9, height: 16), .init(width: 9, height: 19),
        .init(width: 9, height: 20), .init(width: 1, height: 3), .init(width: 1, height: 4)
    ]

    /// Treat the resolution tier as a pixel budget. Align both edges for video encoding.
    public static func fixedDisplaySize(area: Int, ratio: AspectRatio, maxWidth: Int, maxHeight: Int) -> (Int, Int) {
        let aspect = min(max(Double(ratio.width) / Double(ratio.height), 320 / Double(maxHeight)),
                         Double(maxWidth) / 320)
        let height = max(320, 320 / aspect, min(Double(maxHeight), Double(maxWidth) / aspect,
                                               (Double(area) / aspect).squareRoot()))
        return (min(maxWidth, max(320, Int(height * aspect / 2) * 2)),
                min(maxHeight, max(320, Int(height / 2) * 2)))
    }

    public static func supportsDisplay(width: Int, height: Int, fps: Int, physicalWidthMM: Int, usesRawFPS: Bool = false) -> Bool {
        (320...3840).contains(width) && (320...3840).contains(height) &&
        width % 2 == 0 && height % 2 == 0 && width * height <= 3840 * 2160 &&
        supportsSelectedFPS(fps, usesRawFPS: usesRawFPS) && (100...400).contains(physicalWidthMM)
    }

    /// Reported dimensions are evidence, not the selected manual tier. Keep the
    /// existing native safety envelope and only align 4:2:0 raster edges to even.
    /// A report outside the envelope is not a demonstrated native encoder mode.
    public static func alignedReportedRaster(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard supportsRequestedRaster(width: width, height: height) else { return nil }
        let w = width & ~1, h = height & ~1
        guard supportsDisplay(width: w, height: h, fps: 30, physicalWidthMM: 200) else { return nil }
        return (w, h)
    }

    /// Peer raster is not a manual preset. Retain the existing allocation-area
    /// budget pending native hardware validation, but do not impose a 320-pixel
    /// minimum or landscape edge cap on the positive even raster.
    public static func automaticPeerRaster(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard supportsRequestedRaster(width: width, height: height) else { return nil }
        let w = width & ~1, h = height & ~1
        guard w > 0, h > 0, w * h <= 3840 * 2160 else { return nil }
        return (w, h)
    }

    /// INIT supplies a requested raster, not physical orientation. Only an explicit
    /// user setting may select the opposite native canvas. Keep the raw report intact.
    public enum CarLifeCanvasDirection: Int { case report = 0, landscape, portrait }
    public static func carLifePeerRaster(width: Int, height: Int, direction: CarLifeCanvasDirection) -> (width: Int, height: Int)? {
        guard let raster = automaticPeerRaster(width: width, height: height) else { return nil }
        switch direction {
        case .report: return raster
        case .landscape: return (max(raster.width, raster.height), min(raster.width, raster.height))
        case .portrait: return (min(raster.width, raster.height), max(raster.width, raster.height))
        }
    }

    /// Legacy preset fallback: retain the established 30...60 UI-step policy
    /// for unverified rates outside the native automatic envelope.
    public static func compatibleReportedFPS(_ fps: Int?, fallback: Int = 30) -> Int {
        guard let fps, fps > 0 else { return fallback }
        return min(60, max(30, fps / 5 * 5))
    }

    // Positive reports inside the existing upper envelope are requested
    // maxima, not manual presets. In particular 24/25 must not become 30.
    // Above 60 remains an unverified native/peer mode; retain the fallback.
    public static func preferredReportedFPS(_ fps: Int?, fallback: Int = 30) -> Int {
        if let fps, supportsRawFPS(fps) { return fps }
        return compatibleReportedFPS(fps, fallback: fallback)
    }

    public static func supportsRawFPS(_ fps: Int) -> Bool { (1...60).contains(fps) }

    private static func supportsSelectedFPS(_ fps: Int, usesRawFPS: Bool) -> Bool {
        usesRawFPS ? supportsRawFPS(fps) : (30...60).contains(fps) && fps % 5 == 0
    }

    /// The native HID descriptor represents each axis maximum in two bytes.
    public static func supportsRequestedRaster(width: Int, height: Int) -> Bool {
        UInt16(exactly: width) != nil && UInt16(exactly: height) != nil && width > 0 && height > 0
    }

    public static func supportsRequestedDisplay(width: Int, height: Int, fps: Int, physicalWidthMM: Int, usesRawFPS: Bool = false) -> Bool {
        supportsRequestedRaster(width: width, height: height) &&
        supportsSelectedFPS(fps, usesRawFPS: usesRawFPS) && (100...400).contains(physicalWidthMM)
    }

    /// A bounded, opt-in PXC experiment, not a general CarPlay capability claim.
    /// 4032×752 is the 16-pixel aligned candidate for a 4032×756 output.
    public static func supportsExperimentalAutomotiveDisplay(width: Int, height: Int, fps: Int, physicalWidthMM: Int) -> Bool {
        width == 4032 && height == 752 && fps == 30 && (100...400).contains(physicalWidthMM)
    }

    public enum WiFiIssue: Equatable { case missingName, nameTooLong, invalidPassword }
    public static func wifiIssue(ssid: String, password: String) -> WiFiIssue? {
        guard !ssid.isEmpty else { return .missingName }
        guard ssid.utf8.count <= 32 else { return .nameTooLong }
        guard password.isEmpty || (8...63).contains(password.utf8.count) else { return .invalidPassword }
        return nil
    }
}

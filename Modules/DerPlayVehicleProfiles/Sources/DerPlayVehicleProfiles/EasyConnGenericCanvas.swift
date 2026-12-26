import Foundation

/// OpenCfMoto DashMemory-style canvas learning for the CarPlay source raster.
/// The first PXC session learns the negotiated canvas per Wi-Fi SSID.
public enum EasyConnGenericCanvasMemory {
    private static let prefix = "derplay.easyConn.learnedCanvas."

    private static func key(_ ssid: String?) -> String {
        let value = (ssid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + (value.isEmpty ? "default" : value)
    }

    public static func save(width: Int, height: Int, ssid: String?, defaults: UserDefaults = .standard, rawRequest: Bool = false) {
        guard valid(width: width, height: height, rawRequest: rawRequest) else { return }
        let base = key(ssid) + (rawRequest ? ".rawRequest" : "")
        defaults.set(width, forKey: base + ".width")
        defaults.set(height, forKey: base + ".height")
    }

    public static func learned(ssid: String?, defaults: UserDefaults = .standard, rawRequest: Bool = false) -> (width: Int, height: Int)? {
        let base = key(ssid) + (rawRequest ? ".rawRequest" : "")
        let width = defaults.integer(forKey: base + ".width")
        let height = defaults.integer(forKey: base + ".height")
        guard valid(width: width, height: height, rawRequest: rawRequest) else { return nil }
        return (width, height)
    }

    /// Keep the effective canvas of the same raw request in the existing record.
    /// Never substitute a dedicated/legacy canvas for a generic request.
    public static func saveEffectiveRaster(width: Int, height: Int, requestedWidth: Int, requestedHeight: Int,
                                           ssid: String?, defaults: UserDefaults = .standard) {
        let base = key(ssid) + ".rawRequest.effective"
        guard valid(width: requestedWidth, height: requestedHeight, rawRequest: true) else { return }
        // Store even an unusable response as evidence; a matching invalid
        // negotiated raster must not be replaced by a guessed aligned request.
        defaults.set([requestedWidth, requestedHeight, width, height], forKey: base)
    }

    public static func effectiveRaster(ssid: String?, requestedWidth: Int, requestedHeight: Int,
                                       defaults: UserDefaults = .standard) -> (width: Int, height: Int)? {
        let base = key(ssid) + ".rawRequest.effective"
        if let values = defaults.array(forKey: base) as? [Int], values.count == 4,
           values[0] == requestedWidth, values[1] == requestedHeight {
            guard valid(width: values[2], height: values[3], rawRequest: false) else { return nil }
            return (values[2], values[3])
        }
        // Migration of a raw-only record: use the existing PXC alignment, not
        // an invented new peer response. No extra fit/scaling of a valid raster.
        guard valid(width: requestedWidth, height: requestedHeight, rawRequest: true) else { return nil }
        let w = requestedWidth & ~15, h = requestedHeight & ~15
        guard valid(width: w, height: h, rawRequest: false) else { return nil }
        return (w, h)
    }

    /// Proposed capture reply for generic sessions: prefer valid raw even raster.
    /// Raw request is evidence, not proof that the receiver decodes the proposed raster.
    public static func captureRaster(requestedWidth: Int, requestedHeight: Int) -> (width: Int, height: Int)? {
        guard valid(width: requestedWidth, height: requestedHeight, rawRequest: true) else { return nil }
        if valid(width: requestedWidth, height: requestedHeight, rawRequest: false) {
            return (requestedWidth, requestedHeight)
        }
        let w = requestedWidth & ~15, h = requestedHeight & ~15
        guard valid(width: w, height: h, rawRequest: false) else { return nil }
        return (w, h)
    }

    public static func saveRequestedFPS(_ fps: Int?, ssid: String?, defaults: UserDefaults = .standard) {
        defaults.set(fps ?? 0, forKey: key(ssid) + ".rawRequest.fps")
    }

    public static func requestedFPS(ssid: String?, defaults: UserDefaults = .standard) -> Int? {
        let fps = defaults.integer(forKey: key(ssid) + ".rawRequest.fps")
        return fps > 0 ? fps : nil
    }

    private static func valid(width: Int, height: Int, rawRequest: Bool) -> Bool {
        if rawRequest { return width > 0 && height > 0 && UInt16(exactly: width) != nil && UInt16(exactly: height) != nil }
        return width >= 320 && height >= 320 && width <= 4096 && height <= 4096
            && width % 2 == 0 && height % 2 == 0 && width * height <= 3840 * 2160
    }
}

/// Stable source-canvas choices for generic instruments. Negotiated output remains separate.
public enum EasyConnGenericCanvas: Int, CaseIterable, Sendable {
    case landscape = 0, wide = 1, standard = 2, hd = 3, portrait = 4, tall = 5, autoMatch = 6

    public var dimensions: (width: Int, height: Int) {
        switch self {
        case .landscape, .autoMatch: return (800, 480)
        case .wide: return (800, 384)
        case .standard: return (1024, 600)
        case .hd: return (1280, 720)
        case .portrait: return (480, 720)
        case .tall: return (600, 1024)
        }
    }

    public func resolvedDimensions(ssid: String?, defaults: UserDefaults = .standard) -> (width: Int, height: Int) {
        if self == .autoMatch, let learned = EasyConnGenericCanvasMemory.learned(ssid: ssid, defaults: defaults) {
            return learned
        }
        return dimensions
    }

    public var title: String { self == .autoMatch ? "自动匹配上次仪表画布" : "\(dimensions.width)×\(dimensions.height)" }
}

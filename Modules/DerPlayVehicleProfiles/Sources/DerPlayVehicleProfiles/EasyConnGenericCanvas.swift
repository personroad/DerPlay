import Foundation

/// OpenCfMoto DashMemory-style canvas learning for the CarPlay source raster.
/// The first PXC session learns the negotiated canvas per Wi-Fi SSID.
public enum EasyConnGenericCanvasMemory {
    private static let prefix = "derplay.easyConn.learnedCanvas."

    private static func key(_ ssid: String?) -> String {
        let value = (ssid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix + (value.isEmpty ? "default" : value)
    }

    public static func save(width: Int, height: Int, ssid: String?, defaults: UserDefaults = .standard) {
        guard valid(width: width, height: height) else { return }
        let base = key(ssid)
        defaults.set(width, forKey: base + ".width")
        defaults.set(height, forKey: base + ".height")
    }

    public static func learned(ssid: String?, defaults: UserDefaults = .standard) -> (width: Int, height: Int)? {
        let base = key(ssid)
        let width = defaults.integer(forKey: base + ".width")
        let height = defaults.integer(forKey: base + ".height")
        guard valid(width: width, height: height) else { return nil }
        return (width, height)
    }

    private static func valid(width: Int, height: Int) -> Bool {
        width >= 320 && height >= 320 && width <= 4096 && height <= 4096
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

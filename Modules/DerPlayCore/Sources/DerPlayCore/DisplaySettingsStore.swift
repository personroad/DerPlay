import Foundation

/// Live, uncached access to the historical display preference keys. The host
/// owns localized menu labels and the concrete browser/codec enums.
public struct DisplaySettingsStore {
    public struct Selection: Equatable {
        public let resolutionIndex: Int
        public let aspectRatioIndex: Int
        public let sizeModeIndex: Int
        public let frameRateIndex: Int
        public let codecIndex: Int
        public let browserPerformance: String
        public let autoRestart: Bool
        public let showTouches: Bool
        public let carButton: Bool
    }
    private let defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func applyBrowserDefaultIfNeeded() {
        guard !defaults.bool(forKey: "didApplyBrowserDefaultV3") else { return }
        defaults.set(true, forKey: "videoOutputEnabled")
        // The shared display policy defaults to automatic FPS. Do not
        // overwrite a saved preference (including one restored from a profile).
        defaults.set(true, forKey: "didApplyBrowserDefaultV3")
    }

    public func load() -> Selection {
        // Retired icon-size preference must never affect native display declarations.
        defaults.removeObject(forKey: "widthPhysicalMM")
        let policy = ProjectionConfigurationPolicy.self
        return Selection(
            resolutionIndex: min(2, max(0,
                defaults.object(forKey: "displayResolutionTier") as? Int ?? Int(ProjectionConfigurationPolicy.ResolutionTier.standard.rawValue))),
            aspectRatioIndex: policy.aspectRatios.firstIndex { $0.title == defaults.string(forKey: "displayAspectRatio") }.map { $0 + 1 } ?? 0,
            sizeModeIndex: defaults.object(forKey: "displaySizeMode") as? Int ?? 0,
            frameRateIndex: [0: 0, 30: 1, 60: 2][defaults.object(forKey: "displayMaxFPS") as? Int ?? 0] ?? 0,
            codecIndex: ["auto": 0, "h264": 1, "h265": 2][defaults.string(forKey: "videoCodec") ?? "auto"] ?? 0,
            browserPerformance: defaults.string(forKey: "browserPerformance") ?? "",
            autoRestart: defaults.object(forKey: "autoRestart") as? Bool ?? false,
            showTouches: defaults.bool(forKey: "showTouches"),
            carButton: defaults.object(forKey: "carButton") as? Bool ?? true)
    }

    public func save(resolutionIndex: Int, aspectRatioTitle: String, sizeModeIndex: Int,
                     frameRateIndex: Int, codecIndex: Int, browserPerformance: String,
                     autoRestart: Bool, showTouches: Bool, carButton: Bool) {
        defaults.set(min(2, max(0, resolutionIndex)), forKey: "displayResolutionTier")
        defaults.set(aspectRatioTitle, forKey: "displayAspectRatio")
        defaults.set([0, 30, 60][max(0, frameRateIndex)], forKey: "displayMaxFPS")
        defaults.set(["auto", "h264", "h265"][max(0, codecIndex)], forKey: "videoCodec")
        defaults.set(sizeModeIndex, forKey: "displaySizeMode")
        defaults.removeObject(forKey: "widthPhysicalMM")
        defaults.set(browserPerformance, forKey: "browserPerformance")
        defaults.set(autoRestart, forKey: "autoRestart")
        defaults.set(showTouches, forKey: "showTouches")
        defaults.set(carButton, forKey: "carButton")
    }
}

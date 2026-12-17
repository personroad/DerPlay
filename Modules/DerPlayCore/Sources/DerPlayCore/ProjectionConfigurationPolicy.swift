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

    public static func supportsDisplay(width: Int, height: Int, fps: Int, physicalWidthMM: Int) -> Bool {
        (320...3840).contains(width) && (320...3840).contains(height) &&
        width % 2 == 0 && height % 2 == 0 && width * height <= 3840 * 2160 &&
        (30...60).contains(fps) && fps % 5 == 0 && (100...400).contains(physicalWidthMM)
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

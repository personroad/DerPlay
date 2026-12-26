import Foundation

/// Existing named PXC / MotoPlay settings derived from the historical CarWithin
/// integration. This is configuration only; no receiver, transport or encoder.
/// Generic EasyConn settings are selected by the DerPlay-owned catalogue.
extension MotorcycleProfile {
    /// Initial CarPlay canvas. The dashboard negotiates the wire dimensions separately.
    var motoplayInitialCanvas: (width: Int, height: Int)? {
        switch self {
        case .cfmoto450MT: return (800, 384)
        case .cfmoto450NK, .cfmoto675NK: return (800, 400)
        case .cfmoto800NKAdvanced: return (720, 712)
        default: return nil
        }
    }

    func motoplaySettingsKey(ssid: String) -> String? {
        guard motoplayInitialCanvas != nil else { return nil }
        return rawValue + "." + ssid
    }

    func motoplaySourceCanvas(ssid: String, defaults: UserDefaults = .standard) -> (width: Int, height: Int)? {
        guard let initial = motoplayInitialCanvas, let key = motoplaySettingsKey(ssid: ssid),
              !ssid.isEmpty, let size = defaults.array(forKey: "motoplayCanvas." + key) as? [Int],
              size.count == 2, Self.isValidMotoplayCanvas(width: size[0], height: size[1]) else {
            return motoplayInitialCanvas
        }
        // Avoid replacing a safe fallback with a nearly identical macroblock-aligned size.
        if size[0] == initial.width && abs(size[1] - initial.height) < 16 { return initial }
        return (size[0], size[1])
    }

    func rememberMotoplayCanvas(width: Int, height: Int, ssid: String, defaults: UserDefaults = .standard) {
        guard !ssid.isEmpty, let key = motoplaySettingsKey(ssid: ssid),
              Self.isValidMotoplayCanvas(width: width, height: height) else { return }
        defaults.set([width, height], forKey: "motoplayCanvas." + key)
    }

    private static func isValidMotoplayCanvas(width: Int, height: Int) -> Bool {
        (320...1920).contains(width) && (320...1920).contains(height) && width.isMultiple(of: 2) && height.isMultiple(of: 2)
    }

    var carWithinNamedPxcProfile: CfmotoProfile {
        if motoplayInitialCanvas != nil {
            return .init(width: width, height: height, fps: 30, bitrate: 6_000_000,
                         label: title, discoversEasyConn: true, pxcVariant: .easyConnLegacy,
                         usesAdvancedEasyConnProfile: self == .cfmoto800NKAdvanced)
        }
        if self == .zontes150D {
            return .init(width: width, height: height, fps: 30, bitrate: 3_500_000, label: title,
                         discoversEasyConn: true, pxcVariant: .zontes150D,
                         packageOverride: "net.easyconn.carman.easyride")
        }
        if self == .benelli552X2024 {
            let reference = Self.benelliTRK.pxcProfile
            return .init(width: width, height: height, fps: reference.fps,
                         bitrate: reference.bitrate, label: title,
                         discoversEasyConn: reference.discoversEasyConn, pxcVariant: reference.pxcVariant)
        }
        if [.benelli552X2024Test2, .benelli552X2025, .benelli552X2026].contains(self) {
            // The legacy engine fixes encoding at 30 FPS / 6 Mbps and negotiates the canvas.
            return .init(width: width, height: height, fps: 30, bitrate: 6_000_000,
                         label: title, discoversEasyConn: true, pxcVariant: .easyConnLegacy,
                         overridesLegacyCaptureSize: self == .benelli552X2025)
        }
        if self == .cfmoto800MTX {
            return .init(width: width, height: height, fps: 30, bitrate: 3_500_000,
                         label: title, discoversEasyConn: true, pxcVariant: .cfmoto800MTX)
        }
        if self == .wuyangNWG150 {
            return .init(width: width, height: height, fps: 30, bitrate: 4_000_000,
                         label: title, discoversEasyConn: true, pxcVariant: .ns150la,
                         acknowledgesChannelAuth: true, acknowledgesInstrumentLog: true,
                         requiresFreshVideoAfterCodecFailure: true)
        }
        if self == .ufr150vvl {
            return .init(width: 800, height: 384, fps: 30, bitrate: 4_194_304,
                         label: title, discoversEasyConn: true, pxcVariant: .ufr150vvl,
                         packageOverride: "com.steelmate.hjcnmoto")
        }
        if self == .voge250RR {
            return .init(width: width, height: height, fps: 30, bitrate: 4_500_000,
                         label: title, discoversEasyConn: true, pxcVariant: .voge250RR)
        }
        if self == .zongshenRT150E {
            return .init(width: 480, height: 720, fps: 24, bitrate: 4_194_304,
                         label: title, discoversEasyConn: true, pxcVariant: .ns125la,
                         packageOverride: "net.easyconn.carman.easyride")
        }
        if self == .sundiroNS125LA {
            // 实车：800×480，wantFps=0，按 24 FPS 编；bitRate 请求 4 194 304。
            return .init(width: 800, height: 480, fps: 24, bitrate: 4_194_304,
                         label: title, discoversEasyConn: true, pxcVariant: .ns125la)
        }
        switch self {
        case .kove800XEasyConn:
            return .init(width: width, height: height, fps: 25, bitrate: 3_500_000,
                         label: title, discoversEasyConn: true, pxcVariant: .yilianTravel)
        case .storr500:
            return .init(width: width, height: height, fps: 30, bitrate: 4_500_000,
                         label: title, discoversEasyConn: true, pxcVariant: .storr500)
        case .qjSaisai600RS, .vogeDS625X:
            return .init(width: width, height: height, fps: 25, bitrate: 3_500_000,
                         label: title, discoversEasyConn: true, pxcVariant: .qj600RS)
        case .cfmoto500SR:
            return .init(width: width, height: height, fps: 25, bitrate: 2_500_000,
                         label: title, discoversEasyConn: true, pxcVariant: .standardHeartbeat)
        default: break
        }
        let variant: PxcConnection.Variant
        let bitrate: Int
        let acknowledgesChannelAuth: Bool
        switch self {
        case .ns150la:
            variant = .ns150la; bitrate = 4_000_000
            acknowledgesChannelAuth = false
        case .zontes368G:
            variant = .standardHeartbeat; bitrate = 3_500_000
            acknowledgesChannelAuth = false
        case .ns150gx25, .wuyangNWF150:
            variant = .ns150gx25; bitrate = 4_000_000
            acknowledgesChannelAuth = true
        case .nwt150Pro2025:
            variant = .nwt150Pro2025; bitrate = 3_500_000
            acknowledgesChannelAuth = false
        default:
            variant = .standard; bitrate = 3_500_000
            acknowledgesChannelAuth = false
        }
        return .init(width: width, height: height, fps: 30, bitrate: bitrate,
                     label: title, discoversEasyConn: true, pxcVariant: variant,
                     acknowledgesChannelAuth: acknowledgesChannelAuth)
    }
}

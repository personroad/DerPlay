import Foundation
import Darwin
import Security
import DerPlayCore

/// Host-only policy: the selected target is not proof of a connected sink.
/// Existing instrument exceptions are retained only for an external target.
struct ProjectionAudioAdmission {
    // A listening browser port is only a requested sink, not a connected viewer.
    static func externalRequested(mode: Int, browserOutput: Bool, hasOutputPort: Bool) -> Bool {
        switch mode {
        case 0: return true // receive from another device
        case 1: return !browserOutput || hasOutputPort
        default: return false // outgoing iPad mode has separate negotiation
        }
    }

    // Resolve the actual selected sink, not merely the output protocol. Browser
    // playback requires its implemented WebSocket sink; phone playback uses the
    // native AVAudioEngine/system-selected route and is valid for every external
    // projection mode. Remote sources remain independent of local-output policy.
    static func hasAudioSink(mode: Int, browserOutput: Bool, hasOutputPort: Bool,
                             output: ProjectionSoundOutput, required: Bool) -> Bool {
        if mode == 0 { return true }
        guard mode == 1 else { return false }
        if required { return true }
        switch output {
        case .phone:
            return true
        case .browser:
            return browserOutput && hasOutputPort
        case .carWithin:
            return false
        }
    }

    static func enabled(global: Bool, device: Bool?, externalRequested: Bool,
                        required: Bool, supported: Bool) -> Bool {
        externalRequested && supported && (required || (global && (device ?? true)))
    }

    // The global switch stores a preference for every target, not the forced
    // effective state of the currently selected instrument.
    static func preferenceSwitch(global: Bool, device: Bool?, deviceScoped: Bool,
                                 hasDevice: Bool, required: Bool, editable: Bool) -> (on: Bool, enabled: Bool) {
        if !deviceScoped { return (global, editable) }
        return (required || (device ?? true), editable && hasDevice && !required)
    }

    static func deviceID(presetID: String?, bluetoothID: UUID?, ninebotID: UUID? = nil) -> String? {
        if let presetID, !presetID.isEmpty { return "preset:" + presetID }
        if let bluetoothID { return "ble:" + bluetoothID.uuidString.lowercased() }
        if let ninebotID { return "ninebot:" + ninebotID.uuidString.lowercased() }
        return nil
    }

    static func devicePreference(_ id: String?, defaults: UserDefaults) -> Bool? {
        guard let id else { return nil }
        return defaults.dictionary(forKey: "projectionAudioDevicePreferences.v1")?[id] as? Bool
    }

    static func saveDevicePreference(_ enabled: Bool, id: String, defaults: UserDefaults) {
        var values = defaults.dictionary(forKey: "projectionAudioDevicePreferences.v1") ?? [:]
        values[id] = enabled
        defaults.set(values, forKey: "projectionAudioDevicePreferences.v1")
    }
}

/// One immutable declaration per source run. A connected audio-capable browser
/// is sufficient for negotiation; actual playback subscription is a later gate.
struct BrowserAudioNegotiation {
    private(set) var declared: Bool?
    mutating func resolve(ready: Bool, timedOut: Bool) -> Bool? {
        guard declared == nil, ready || timedOut else { return nil }
        declared = ready
        return ready
    }
    func needsRenegotiation(ready: Bool) -> Bool {
        declared.map { $0 != ready } ?? false
    }
}

/// Audio capability changes require a fresh CarPlay source session because the
/// negotiated /info and SETUP framing is immutable for a live session. Keep
/// these restarts independent from the two performance-degradation restarts:
/// a resolution/FPS adjustment must not consume the ability to add or withdraw
/// the audio capability. The budget is bounded per manual projection run.
struct BrowserAudioRestartBudget {
    enum Decision: Equatable { case exhausted, deferred, restart }
    static let maximumRestarts = 4

    private(set) var restartCount = 0
    private var pendingReason: String?

    mutating func request(reason: String, foreground: Bool) -> Decision {
        guard restartCount < Self.maximumRestarts else {
            pendingReason = nil
            return .exhausted
        }
        guard foreground else {
            pendingReason = reason
            return .deferred
        }
        pendingReason = nil
        return .restart
    }

    mutating func admitRestart() -> Bool {
        guard restartCount < Self.maximumRestarts else { return false }
        restartCount += 1
        pendingReason = nil
        return true
    }

    mutating func takePendingReason() -> String? {
        guard restartCount < Self.maximumRestarts else {
            pendingReason = nil
            return nil
        }
        let reason = pendingReason
        pendingReason = nil
        return reason
    }

    mutating func reset() {
        restartCount = 0
        pendingReason = nil
    }
}

struct ReceiverConfiguration {
    var name = "CarWithin"
    static let discoveryType = "_tds-carkit._tcp."
    var address: String
    var ssid: String
    var password: String
    var port: UInt16 = 7000
    var width = 1280
    var height = 720
    var maxFPS = 60
    var videoCodec: VideoCodec = .h264
    var wifiChannel: UInt8 = 36
    var audioEnabled = true
    var browserAudio = false
    // Local-source external sinks require pre-negotiation readiness where implemented.
    var requiresBrowserAudioReadiness = false
    var requiresCarLifeAudioReadiness = false
    var requiresEasyConnAudioReadiness = false
    /// The browser may advertise/receive audio only when the session declares
    /// CarPlay audio capability and a browser output exists. Keep the requested preference
    /// separate from effective admission at the host boundary.
    var effectiveBrowserAudio: Bool { audioEnabled && browserAudio && videoOutputPort != nil }
    var externalMapEnabled = false
    var tracksLocalOpeningPicture = false
    var airPlayStreamID: UUID?
    var rightHandDrive = false
    // Optional R518 Dock preference; automatic preserves upstream declaration.
    var dockPosition: DerPlayDockPosition = .automatic
    // Optional, measured R518 local iPhone geometry. Nil preserves Build25.
    var localProtocolSafeArea: LocalProtocolSafeArea? = nil
    // Explicit R518 protocol parameters; separate from measured local geometry.
    var protocolAreaOverride: DisplayViewArea.ProtocolOverride? = nil
    var videoOutputPort: UInt16?
    /// HTTPS (WebCodecs) port; nil disables it. Defaults to the HTTP port + 1.
    var secureVideoOutputPort: UInt16?
    let deviceID: String
    /// Experimental CarLife output to a head unit; needs H.264 at or below 1920×1080.
    var carLifeEnabled = false
    /// Head unit IPv4 for CarLife discovery; nil sweeps the local network.
    var carLifeAddress: String?
    var zeehoAddress: String?
    var zeehoAutomaticAddress = false
    var zeehoQianjiang = false
    var zeehoHandlebarInput = false
    var zeehoProfile: TailingDisplayProfile = .zeeho62
    var zeehoFrameRate: ZeehoFrameRate = .fps25
    var zeehoVideoMode: ZeehoVideoMode = .transcode
    /// 新一代 6.2 寸（AE4i Pro+）可单独调的码率与 H.264 档位。
    var zeehoBitrate: ZeehoBitrate = .auto
    var zeehoEncodeProfile: ZeehoEncodeProfile = .baseline
    /// 春风仪表（MotoPlay / PXC）：手机监听 10920/10921/10922，向仪表 10930 探测。
    /// 留空表示自动取本机所在网段的网关（仪表热点一般是 .1）。
    var cfmotoAddress: String?
    var cfmotoProfile: CfmotoProfile?
    var motorcycleProfile: MotorcycleProfile?
    var genericEasyConnMaxFPS = 30
    var motorcycleAddress: String?
    var eryaVideoPort: UInt16 = 11111
    var eryaControlPort: UInt16 = 11113
    var motorcycleBluetoothID: UUID?
    /// ZXMOTO（EYLink / EryaNet）：手机加入仪表热点（`iteAP` 或 `ZXMOTO-…`）后直连 192.168.43.1，
    /// 镜像走 TCP 11111（BSD socket 直连，连接失败会在日志打印 errno），控制 TCP 11113。
    /// 留空时自动取手机 IP 网段的 .1（如 192.168.21.1 / 192.168.43.1）。
    var eylinkAddress: String?
    var eylinkProfile: EylinkProfile?
    var declaredProtocolOutput: VehiclePreset?
    var ninebotAddress: String?
    var ninebotMode: NinebotOutput.Mode = .fiveInch
    var tailingAddress: String?
    var tailingSevenAddress: String?
    var zxmotoAddress: String?
    var zxmotoPort: UInt16 = 11111
    var tailingPhoneInfo: TailingPhoneInfo?
    var carLinkHeadUnitAddress: String?

    static func validCarLinkAddress(_ address: String) -> Bool {
        var parsed = in_addr()
        guard inet_pton(AF_INET, address, &parsed) == 1 else { return false }
        let value = UInt32(bigEndian: parsed.s_addr)
        let firstOctet = value >> 24
        return firstOctet != 0 && firstOctet != 127 && firstOctet < 224
    }
    var carLinkRelayAddress: String?
    static let carLinkRelayPort: UInt16 = 24890
    /// Physical width declared to the iPhone; larger values fit more (smaller) icons per page.
    var widthPhysicalMM = ProjectionDisplayCompatibility.defaultWidthPhysicalMM
    /// Where CarPlay draws inside the width×height frame; the rest stays black.
    var viewArea = DisplayViewArea.full
    var browserPerformance: BrowserPerformance = .auto
    var showTouches = false
    /// Square PNG (≤ 192 px) for the car button on the CarPlay home screen; nil hides it.
    var oemIconPNG: Data?
    var oemIconLabel = "CarWithin"

    /// Choices for "CarPlay 图标大小", as declared screen widths (OpenXPlay offers the same four).
    static let iconSizes: [(title: String, widthMM: Int)] = [(CWL("大"), 125), (CWL("默认"), 200), (CWL("较小"), 250), (CWL("最小"), 300)]

    /// CarPlay day/night appearance. Raw values are persisted.
    enum Appearance: Int, CaseIterable {
        case system = 0, light = 1, dark = 2
        var title: String { [CWL("跟随系统"), CWL("白天"), CWL("夜间")][rawValue] }
    }

    // Compatibility names keep existing UI and persisted choice indices stable.
    typealias Resolution = ProjectionConfigurationPolicy.Resolution
    typealias AspectRatio = ProjectionConfigurationPolicy.AspectRatio
    static let resolutions = ProjectionConfigurationPolicy.resolutions
    static let defaultResolutionIndex = ProjectionConfigurationPolicy.defaultResolutionIndex
    static let aspectRatios = ProjectionConfigurationPolicy.aspectRatios

    static func fixedDisplaySize(area: Int, ratio: AspectRatio, maxWidth: Int, maxHeight: Int) -> (Int, Int) {
        ProjectionConfigurationPolicy.fixedDisplaySize(area: area, ratio: ratio, maxWidth: maxWidth, maxHeight: maxHeight)
    }

    static func wifiIPv4Address() -> String? {
        localIPv4Addresses(interface: "en0").first
    }

    static func automotiveNetworkAddress(target: String? = nil) -> String? {
        var candidates = [wifiIPv4Address()].compactMap { $0 }
        #if os(iOS) && !targetEnvironment(macCatalyst)
        var first: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&first) == 0 {
            defer { freeifaddrs(first) }
            var cursor = first
            while let entry = cursor {
                cursor = entry.pointee.ifa_next
                guard String(cString: entry.pointee.ifa_name).hasPrefix("bridge"),
                      entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                      let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    if validCarLinkAddress(ip), !ip.hasPrefix("169.254.") { candidates.append(ip) }
                }
            }
        }
        #endif
        if let target, !target.isEmpty {
            return candidates.first { $0 != target && TailingDiscovery.isOnSameSubnet(localIP: $0, peerIP: target) }
        }
        return candidates.first
    }

    static func localIPv4Addresses(interface: String? = nil) -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result: [String] = []
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            guard interface == nil || interface == name,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(cString: host)
                if interface != nil && (value.hasPrefix("169.254.") || value.hasPrefix("0.")) { continue }
                if name == "en0" { result.insert(value, at: 0) }
                else { result.append(value) }
            }
        }
        return result
    }

    static func persistentDeviceID() -> String {
        if let existing = UserDefaults.standard.string(forKey: "receiverDeviceID") { return existing }
        var random = [UInt8](repeating: 0, count: 6)
        _ = SecRandomCopyBytes(kSecRandomDefault, random.count, &random)
        random[0] = (random[0] | 2) & 0xfe
        let value = random.map { String(format: "%02X", $0) }.joined(separator: ":")
        UserDefaults.standard.set(value, forKey: "receiverDeviceID")
        return value
    }

    func validate(requiresLocalAddress: Bool = true, requiresWiFiCredentials: Bool = true) throws {
        var parsed = in_addr()
        guard inet_pton(AF_INET, address, &parsed) == 1 else {
            throw ConfigurationError(CWL("请选择有效的 IPv4 地址。"))
        }
        if requiresLocalAddress && !Self.localIPv4Addresses().contains(address) {
            throw ConfigurationError(CWL("请选择属于本机当前网络连接的 IP 地址。"))
        }
        // Fixed presets or a size that follows the head unit: even, within 320…3840 per side and
        // at most 4K in area; the requested CarPlay frame rate is 30–60 in steps of 5.
        let standardDisplay = ProjectionConfigurationPolicy.supportsDisplay(width: width, height: height,
                fps: maxFPS, physicalWidthMM: widthPhysicalMM)
        let experimentalAutomotiveDisplay = motorcycleProfile?.isAutomotiveEasyConn == true && videoCodec == .h264 &&
            ProjectionConfigurationPolicy.supportsExperimentalAutomotiveDisplay(width: width, height: height,
                fps: maxFPS, physicalWidthMM: widthPhysicalMM)
        guard standardDisplay || experimentalAutomotiveDisplay else {
            throw ConfigurationError(CWL("请选择受支持的分辨率和帧率。"))
        }
        if let carLifeAddress {
            var parsedCarLife = in_addr()
            guard inet_pton(AF_INET, carLifeAddress, &parsedCarLife) == 1 else {
                throw ConfigurationError(CWL("CarLife 车机 IP 地址无效，请填写 IPv4 地址或留空。"))
            }
        }
        if let zeehoAddress, !zeehoAutomaticAddress {
            var target = in_addr()
            guard inet_pton(AF_INET, zeehoAddress, &target) == 1, zeehoAddress != address,
                  !zeehoAddress.hasPrefix("127."), !zeehoAddress.hasPrefix("0."),
                  !zeehoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000 else {
                throw ConfigurationError(CWL("请输入有效的极核仪表 IPv4 地址，与本机 IP 不同。"))
            }
        }
        if let cfmotoAddress, !cfmotoAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, cfmotoAddress, &target) == 1, cfmotoAddress != address,
                  !cfmotoAddress.hasPrefix("127."), !cfmotoAddress.hasPrefix("0."),
                  !cfmotoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !cfmotoAddress.hasSuffix(".0"), !cfmotoAddress.hasSuffix(".255") else {
                throw ConfigurationError("请输入春风仪表真实的 IPv4 地址（不能用网段地址 .0 或广播地址 .255），留空则自动取网关 .1。")
            }
        }
        if let profile = motorcycleProfile {
            if profile.usesEryaPorts && (eryaVideoPort == 0 || eryaControlPort == 0 || eryaVideoPort == eryaControlPort) {
                throw ConfigurationError(CWL("请输入 1–65535 范围内的不同画面和控制端口。"))
            }
            if let ip = motorcycleAddress, !ip.isEmpty {
                var target = in_addr()
                guard inet_pton(AF_INET, ip, &target) == 1, ip != address,
                      !ip.hasPrefix("127."), !ip.hasPrefix("0."), !ip.hasPrefix("169.254."),
                      UInt32(bigEndian: target.s_addr) < 0xe0000000,
                      !ip.hasSuffix(".0"), !ip.hasSuffix(".255") else { throw ConfigurationError(CWL("请输入有效的仪表 IPv4 地址。")) }
                if profile.isExperimentalEasyConn && !TailingDiscovery.isOnSameSubnet(localIP: address, peerIP: ip) {
                    throw ConfigurationError("亿连实验档仅支持当前 Wi-Fi 同网段仪表。")
                }
            }
            if profile.transport == .thinkerRide && motorcycleBluetoothID == nil { throw ConfigurationError(CWL("请先扫描并选择仪表蓝牙。")) }
        }
        if let eylinkAddress, !eylinkAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, eylinkAddress, &target) == 1, eylinkAddress != address,
                  !eylinkAddress.hasPrefix("127."), !eylinkAddress.hasPrefix("0."),
                  !eylinkAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !eylinkAddress.hasSuffix(".0"), !eylinkAddress.hasSuffix(".255") else {
                throw ConfigurationError(CWL("请输入 ZXMOTO 仪表真实的 IPv4 地址（不能用 .0/.255），默认 192.168.43.1。"))
            }
        }
        if let ninebotAddress {
            var target = in_addr()
            guard inet_pton(AF_INET, ninebotAddress, &target) == 1, ninebotAddress != address,
                  !ninebotAddress.hasPrefix("127."), !ninebotAddress.hasPrefix("0."),
                  !ninebotAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000 else {
                throw ConfigurationError(CWL("请输入有效的九号仪表 IPv4 地址，与本机 IP 不同。"))
            }
        }
        if let tailingAddress = tailingAddress ?? tailingSevenAddress {
            var target = in_addr()
            guard inet_pton(AF_INET, tailingAddress, &target) == 1, tailingAddress != address,
                  !tailingAddress.hasPrefix("127."), !tailingAddress.hasPrefix("0."),
                  UInt32(bigEndian: target.s_addr) < 0xe0000000 else {
                throw ConfigurationError(CWL("请输入有效的台铃仪表 IPv4 地址，与本机 IP 不同。"))
            }
        }
        if let zxmotoAddress, !zxmotoAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, zxmotoAddress, &target) == 1, zxmotoAddress != address,
                  !zxmotoAddress.hasPrefix("127."), !zxmotoAddress.hasPrefix("0."),
                  !zxmotoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !zxmotoAddress.hasSuffix(".0"), !zxmotoAddress.hasSuffix(".255"),
                  zxmotoPort > 0 else {
                throw ConfigurationError(CWL("请输入 ZxMoto 仪表真实的 IPv4 地址和端口。"))
            }
        }
        if let declaredProtocolOutput, declaredProtocolOutput.address == address {
            throw ConfigurationError(CWL("仪表地址不能与本机地址相同。"))
        }
        if let carLinkHeadUnitAddress, !Self.validCarLinkAddress(carLinkHeadUnitAddress) || carLinkHeadUnitAddress == address {
            throw ConfigurationError(CWL("请输入 CarLink 车机的 IPv4 地址。"))
        }
        if let carLinkRelayAddress {
            var address = in_addr()
            guard inet_pton(AF_INET, carLinkRelayAddress, &address) == 1 else {
                throw ConfigurationError(CWL("请输入 CarLink 中继的 IPv4 地址。"))
            }
        }
        guard requiresWiFiCredentials else { return }
        switch ProjectionConfigurationPolicy.wifiIssue(ssid: ssid, password: password) {
        case .missingName: throw ConfigurationError(CWL("启动前请输入 Wi-Fi 名称。"))
        case .nameTooLong: throw ConfigurationError(CWL("Wi-Fi 名称不能超过 32 个 UTF-8 字节。"))
        case .invalidPassword: throw ConfigurationError(CWL("请输入 8–63 字节的 Wi-Fi 密码，开放网络则留空。"))
        case nil: break
        }
    }
}

struct ConfigurationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

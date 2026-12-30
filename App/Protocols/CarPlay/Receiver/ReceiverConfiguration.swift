import Foundation
import Darwin
import Security
import DerPlayCore
import DerPlayIntegrationContracts

struct ReceiverConfiguration {
    var name = "DerPlay"
    static let discoveryType = "_derplay._tcp."
    var address: String
    var ssid: String
    var password: String
    var port: UInt16 = 7000
    var width = 1280
    var height = 720
    var usesRequestedFullAreas = false
    var usesReportedRaster = false
    var rawFPS: Int? = nil
    var maxFPS = 60
    var videoCodec: VideoCodec = .h264
    var wifiChannel: UInt8 = 36
    var audioEnabled = true
    // Host-only, current-run query. Nil leaves unrelated protocols unchanged.
    var nativeAccessoryInputUnavailable: (() -> Bool?)? = nil
    var browserAudio = false
    /// The browser may advertise/receive audio only when the session declares
    /// CarPlay audio capability and a browser output exists. The browser flag identifies the transport, not a user preference.
    var effectiveBrowserAudio: Bool {
        audioEnabled && browserAudio && videoOutputPort != nil && !carLifeEnabled &&
            motorcycleProfile?.isExperimentalEasyConn != true && !usesCarLinkAAC
    }
    var usesCarLinkAAC: Bool {
        #if CARLINK_DIRECT
        carLinkHeadUnitAddress != nil || carLinkRelayAddress != nil
        #else
        carLinkRelayAddress != nil
        #endif
    }
    var externalMapEnabled = false
    // UI-05: explicit experimental request to delegate native corners. Default
    // preserves existing output. Evaluate on the FINAL configured raster.
    var nativeRectangularOutputRequested = false
    var allowsNativeCornerMasks: Bool {
        nativeRectangularOutputRequested && viewArea.isFull && protocolAreaOverride == nil
            && localProtocolSafeArea == nil && !externalMapEnabled
    }
    var tracksLocalOpeningPicture = false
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
    /// CarLife output uses H.264. Automatic compatible raster is separate from the preset budget.
    var carLifeEnabled = false
    // Only same-device CarLife automatic negotiation uses the authenticated INIT preflight.
    var carLifePreflightEnabled = false
    // Same-device ordinary CarLife / generic EasyConn, independent of video direction.
    var nativeInputPreflightEnabled = false
    // Same-device EasyConn auto-match for either the generic profile or the
    // automotive PXC profile waits for the acknowledged capture canvas before
    // the first native /info. The two UI profiles remain distinct; this is their
    // shared negotiated-canvas application point.
    var easyConnCanvasPreflightEnabled = false
    var carLifeAutomaticRaster = false
    var carLifeResolutionTier: ProjectionConfigurationPolicy.ResolutionTier = .standard
    var easyConnResolutionTier: ProjectionConfigurationPolicy.ResolutionTier = .standard
    var carLifeAutomaticFPS = false
    var carLifeCanvasDirection: ProjectionConfigurationPolicy.CarLifeCanvasDirection = .report

    func applyingCarLifeRequest(_ request: ProjectionVideoFormat) -> ReceiverConfiguration {
        var result = self
        guard carLifeEnabled, carLifePreflightEnabled else { return result }
        if carLifeAutomaticRaster, let peerRaster = ProjectionConfigurationPolicy.carLifePeerRaster(
            width: request.width, height: request.height, direction: carLifeCanvasDirection),
           let raster = ProjectionConfigurationPolicy.tieredRaster(width: peerRaster.width, height: peerRaster.height,
                tier: carLifeResolutionTier) {
            result.width = raster.width; result.height = raster.height
            result.usesRequestedFullAreas = true
            result.viewArea = .full; result.protocolAreaOverride = nil; result.localProtocolSafeArea = nil
        }
        if carLifeAutomaticFPS, request.fps > 0 {
            result.maxFPS = ProjectionConfigurationPolicy.preferredReportedFPS(request.fps)
            result.rawFPS = ProjectionConfigurationPolicy.supportsRawFPS(request.fps) ? request.fps : nil
        }
        return result
    }

    /// Apply only an acknowledged EasyConn capture canvas. Generic EasyConn and
    /// automotive PXC use separate profile/configuration paths but share this
    /// final canvas-tier policy. Explicit user-selected canvases are never replaced.
    func applyingEasyConnNegotiatedCanvas(_ request: ProjectionVideoFormat) -> ReceiverConfiguration {
        var result = self
        guard easyConnCanvasPreflightEnabled,
              let peerRaster = ProjectionConfigurationPolicy.automaticPeerRaster(width: request.width, height: request.height),
              peerRaster.width == request.width, peerRaster.height == request.height,
              let raster = ProjectionConfigurationPolicy.tieredRaster(width: peerRaster.width, height: peerRaster.height,
                tier: easyConnResolutionTier) else { return result }
        result.width = raster.width; result.height = raster.height
        result.usesRequestedFullAreas = true
        result.viewArea = .full; result.protocolAreaOverride = nil; result.localProtocolSafeArea = nil
        let limit = max(1, min(60, genericEasyConnMaxFPS))
        result.maxFPS = min(limit, ProjectionConfigurationPolicy.preferredReportedFPS(request.fps > 0 ? request.fps : nil, fallback: limit))
        result.rawFPS = ProjectionConfigurationPolicy.supportsRawFPS(request.fps) ? request.fps : nil
        return result
    }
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
    /// 春风车机（MotoPlay / PXC）：手机监听 10920/10921/10922，向车机 10930 探测。
    /// 留空表示自动取本机所在网段的网关（车机热点一般是 .1）。
    var cfmotoAddress: String?
    var cfmotoProfile: CfmotoProfile?
    var motorcycleProfile: MotorcycleProfile?
    var genericEasyConnMaxFPS = 30
    var genericEasyConnAutomaticFPS = false
    /// Fixed music transport parameters selected by the user, not peer capability reports.
    /// Only standard CarLife and the two generic EasyConn audio entries use this policy.
    var fixedProtocolMusicSampleRates: [Int]? {
        guard !usesCarLinkAAC else { return nil }
        if carLifeEnabled && motorcycleProfile == nil { return [44100, 48000] }
        if usesGenericEasyConnAudio { return [44100, 48000] }
        return nil
    }
    var usesGenericEasyConnAudio: Bool {
        !usesCarLinkAAC && !carLifeEnabled && motorcycleProfile?.usesGenericEasyConnMedia == true
    }
    var motorcycleAddress: String?
    // Only a current browser stereo report may narrow the native music declaration.
    // Unknown or unrepresentable values leave the compatibility profile untouched.
    var browserMusicSampleRate: Int?
    var nativeMusicSampleRates: [Int]? {
        guard audioEnabled, !usesCarLinkAAC else { return nil }
        if let fixed = fixedProtocolMusicSampleRates { return fixed }
        guard effectiveBrowserAudio, motorcycleProfile == nil,
              let rate = browserMusicSampleRate, [44100, 48000].contains(rate) else { return nil }
        return [rate]
    }
    // Existing browser report, scoped to the selected viewer at startup.
    var browserMusicChannels: Int?
    var browserMaximumChannels: Int?
    var browserAAC48: Bool?
    var nativeMusicChannels: Int? {
        guard audioEnabled, !usesCarLinkAAC, effectiveBrowserAudio,
              !carLifeEnabled, motorcycleProfile == nil else { return nil }
        if let channels = browserMusicChannels {
            guard (1...2).contains(channels),
                  browserMaximumChannels.map({ $0 >= channels }) ?? true else { return nil }
            return channels
        }
        return browserMaximumChannels == 1 ? 1 : nil
    }
    // This is the native receiver's decoder capability, not the external wire codec.
    // All three generic outputs can receive native AAC and use the existing PCM
    // fallback when the external endpoint cannot accept compressed audio. In
    // particular, an unknown downstream capability must not remove Type 102.
    // PCM still uses the existing music-rate mapping, and CarLink's
    // independent 48 kHz passthrough profile takes precedence.
    func nativeMusicAACMask(rates: [Int]?, channels: Int?) -> Int? {
        guard audioEnabled, !usesCarLinkAAC else { return nil }
        if usesGenericEasyConnAudio || (carLifeEnabled && motorcycleProfile == nil) ||
            (effectiveBrowserAudio && !carLifeEnabled && motorcycleProfile == nil) {
            return 0xc00000
        }
        return nil
    }
    var eryaVideoPort: UInt16 = 11111
    var eryaControlPort: UInt16 = 11113
    var motorcycleBluetoothID: UUID?
    /// ZXMOTO（EYLink / EryaNet）：手机加入车机热点（`iteAP` 或 `ZXMOTO-…`）后直连 192.168.43.1，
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
    var oemIconLabel = "DerPlay"

    /// Choices for "CarPlay 图标大小", as declared screen widths (OpenXPlay offers the same four).
    static let iconSizes: [(title: String, widthMM: Int)] = [(CWL("大"), 125), (CWL("默认"), 200), (CWL("较小"), 250), (CWL("最小"), 300)]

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
        // Select the applicable raster policy, not both the reported and preset limits.
        let acceptedDisplay: Bool
        if usesRequestedFullAreas && (carLifeEnabled || motorcycleProfile?.usesGenericEasyConnMedia == true) ||
            usesReportedRaster && videoOutputPort != nil && !carLifeEnabled && motorcycleProfile == nil && !usesCarLinkAAC {
            acceptedDisplay = ProjectionConfigurationPolicy.supportsRequestedDisplay(width: width, height: height,
                fps: maxFPS, physicalWidthMM: widthPhysicalMM, usesRawFPS: rawFPS == maxFPS && !usesCarLinkAAC)
        } else if motorcycleProfile?.isAutomotiveEasyConn == true && videoCodec == .h264 &&
            ProjectionConfigurationPolicy.supportsExperimentalAutomotiveDisplay(width: width, height: height,
                fps: maxFPS, physicalWidthMM: widthPhysicalMM) {
            acceptedDisplay = true
        } else {
            acceptedDisplay = ProjectionConfigurationPolicy.supportsDisplay(width: width, height: height,
                fps: maxFPS, physicalWidthMM: widthPhysicalMM, usesRawFPS: rawFPS == maxFPS && (motorcycleProfile == nil || motorcycleProfile?.usesGenericEasyConnMedia == true) && !usesCarLinkAAC)
        }
        guard acceptedDisplay else {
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
                throw ConfigurationError(CWL("请输入有效的极核车机 IPv4 地址，与本机 IP 不同。"))
            }
        }
        if let cfmotoAddress, !cfmotoAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, cfmotoAddress, &target) == 1, cfmotoAddress != address,
                  !cfmotoAddress.hasPrefix("127."), !cfmotoAddress.hasPrefix("0."),
                  !cfmotoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !cfmotoAddress.hasSuffix(".0"), !cfmotoAddress.hasSuffix(".255") else {
                throw ConfigurationError("请输入春风车机真实的 IPv4 地址（不能用网段地址 .0 或广播地址 .255），留空则自动取网关 .1。")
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
                      !ip.hasSuffix(".0"), !ip.hasSuffix(".255") else { throw ConfigurationError(CWL("请输入有效的车机 IPv4 地址。")) }
                if profile.isExperimentalEasyConn && !TailingDiscovery.isOnSameSubnet(localIP: address, peerIP: ip) {
                    throw ConfigurationError("亿连实验档仅支持当前 Wi-Fi 同网段车机。")
                }
            }
            if profile.transport == .thinkerRide && motorcycleBluetoothID == nil { throw ConfigurationError(CWL("请先扫描并选择车机蓝牙。")) }
        }
        if let eylinkAddress, !eylinkAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, eylinkAddress, &target) == 1, eylinkAddress != address,
                  !eylinkAddress.hasPrefix("127."), !eylinkAddress.hasPrefix("0."),
                  !eylinkAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !eylinkAddress.hasSuffix(".0"), !eylinkAddress.hasSuffix(".255") else {
                throw ConfigurationError(CWL("请输入 ZXMOTO 车机真实的 IPv4 地址（不能用 .0/.255），默认 192.168.43.1。"))
            }
        }
        if let ninebotAddress {
            var target = in_addr()
            guard inet_pton(AF_INET, ninebotAddress, &target) == 1, ninebotAddress != address,
                  !ninebotAddress.hasPrefix("127."), !ninebotAddress.hasPrefix("0."),
                  !ninebotAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000 else {
                throw ConfigurationError(CWL("请输入有效的九号车机 IPv4 地址，与本机 IP 不同。"))
            }
        }
        if let tailingAddress = tailingAddress ?? tailingSevenAddress {
            var target = in_addr()
            guard inet_pton(AF_INET, tailingAddress, &target) == 1, tailingAddress != address,
                  !tailingAddress.hasPrefix("127."), !tailingAddress.hasPrefix("0."),
                  UInt32(bigEndian: target.s_addr) < 0xe0000000 else {
                throw ConfigurationError(CWL("请输入有效的台铃车机 IPv4 地址，与本机 IP 不同。"))
            }
        }
        if let zxmotoAddress, !zxmotoAddress.isEmpty {
            var target = in_addr()
            guard inet_pton(AF_INET, zxmotoAddress, &target) == 1, zxmotoAddress != address,
                  !zxmotoAddress.hasPrefix("127."), !zxmotoAddress.hasPrefix("0."),
                  !zxmotoAddress.hasPrefix("169.254."), UInt32(bigEndian: target.s_addr) < 0xe0000000,
                  !zxmotoAddress.hasSuffix(".0"), !zxmotoAddress.hasSuffix(".255"),
                  zxmotoPort > 0 else {
                throw ConfigurationError(CWL("请输入 ZxMoto 车机真实的 IPv4 地址和端口。"))
            }
        }
        if let declaredProtocolOutput, declaredProtocolOutput.address == address {
            throw ConfigurationError(CWL("车机地址不能与本机地址相同。"))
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

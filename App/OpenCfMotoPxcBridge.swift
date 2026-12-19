import Foundation
#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif
#if canImport(DerPlayVehicleProfiles)
import DerPlayVehicleProfiles
#endif
#if canImport(OpenCfMotoCore)
import OpenCfMotoCore

/// Runs the OpenCfMoto session engine found in the 1.0.86 source lineage.
/// The existing output/encoder calls remain synchronous; socket handlers and pull queues are the real engine.
final class OpenCfMotoPxcBridge: VideoFrameSource, ProjectionGeometryPort, @unchecked Sendable {
    /// Match OpenCfMoto's per-process identity lifetime across reconnects.
    private static let processPhoneUUID = UUID().uuidString.lowercased()
    /// OpenCfMoto caches its in-memory RSA identity for the process; do the same here.
    private static let processSigner: Result<any HuidSigner, Error> = {
        #if canImport(Security)
        do { return .success(try SecKeyHuidSigner()) }
        catch { return .failure(error) }
        #else
        return .success(PureSwiftHuidSigner.generate())
        #endif
    }()

    private let condition = NSCondition()
    private let frames = FrameQueue(capacity: 6)
    private let localIP: String
    private let targetIP: String
    private let ssid: String?
    private let phone: TailingPhoneInfo
    private let automaticProfile: Bool
    private let usesAdvancedEasyConnProfile: Bool
    private let remembersGenericCanvas: Bool
    private let legacyCaptureCanvas: ProjectionCanvas?
    private let linkOptions: LinkOptions
    private let allowLoopbackForTesting: Bool
    private let onSteering: ((PxcSteeringAction) -> Void)?
    private let onTouches: (([EasyConnNormalizedTouch], VideoCanvas) -> Void)?
    private let log: (String) -> Void
    private var touchState = EasyConnTouchState()
    private var link: EasyConnLink?
    private var eventTask: Task<Void, Never>?
    private var subscription: UUID?
    private var closed = false
    private var failure: Error?
    private var canvas: VideoCanvas?
    private var started = false
    private var requests = 0
    private var sent = 0
    private var stateText = "未启动"

    init(localIP: String, targetIP: String, ssid: String? = nil, phone: TailingPhoneInfo, automaticProfile: Bool = false,
         legacyCaptureCanvas: ProjectionCanvas? = nil,
         usesAdvancedEasyConnProfile: Bool = false, remembersGenericCanvas: Bool = true,
         linkOptions: LinkOptions = LinkOptions(), allowLoopbackForTesting: Bool = false,
         onTouches: (([EasyConnNormalizedTouch], VideoCanvas) -> Void)? = nil,
         onSteering: ((PxcSteeringAction) -> Void)? = nil,
         log: @escaping (String) -> Void) {
        self.localIP = localIP; self.targetIP = targetIP; self.ssid = ssid
        self.phone = phone; self.automaticProfile = automaticProfile
        self.legacyCaptureCanvas = automaticProfile ? nil : legacyCaptureCanvas
        self.usesAdvancedEasyConnProfile = usesAdvancedEasyConnProfile
        self.remembersGenericCanvas = remembersGenericCanvas
        self.linkOptions = linkOptions; self.allowLoopbackForTesting = allowLoopbackForTesting
        self.onTouches = onTouches; self.onSteering = onSteering; self.log = log
    }

    var mediaSize: ProjectionVideoFormat {
        condition.lock(); defer { condition.unlock() }
        let size = canvas ?? .defaultLandscape
        return .init(width: size.width, height: size.height, fps: max(1, min(60, size.requestedFps ?? 30)))
    }

    var negotiatedVideoFormat: ProjectionVideoFormat? {
        condition.lock(); defer { condition.unlock() }
        guard !closed, let canvas else { return nil }
        return .init(width: canvas.width, height: canvas.height, fps: max(1, min(60, canvas.requestedFps ?? 30)))
    }
    var negotiatedCanvas: ProjectionCanvas? { negotiatedVideoFormat?.canvas }

    var hasWrittenVideo: Bool {
        condition.lock(); defer { condition.unlock() }
        return !closed && sent > 0
    }

    static func profileOverride(automatic: Bool, advanced: Bool) -> BikeProfileID? {
        automatic ? nil : (advanced ? .nkAdvanced : .legacy)
    }

    var diagnosticState: String {
        condition.lock(); defer { condition.unlock() }
        return "OpenCfMoto PXC：状态=\(stateText)，画布=\(canvas.map { "\($0.width)×\($0.height)" } ?? "未收到")，开流=\(started)，待处理拉帧=\(requests)，提交队列=\(frames.pendingCount)，已写入TCP=\(sent)，关键帧门=\(frames.isGateClosed)，关闭=\(closed)"
    }

    /// Upstream legacy size override: keep peer-request metadata and FPS while
    /// using the same encoded dimensions in REQ16/RLY17 and the frame source.
    /// Nil leaves all vendor defaults and caller-supplied options untouched.
    static func configureLegacyCapture(_ configured: ProjectionCanvas?, options: inout LinkOptions) -> VideoCanvas? {
        guard let configured else { return nil }
        options.captureCanvas = { requested in
            var canvas = requested
            canvas.width = configured.width
            canvas.height = configured.height
            return canvas
        }
        return VideoCanvas(width: configured.width, height: configured.height)
    }

    func start() throws {
        let policy = EasyConnPeerPolicy(localIP: localIP, expectedHost: targetIP,
                                        allowLoopbackForTesting: allowLoopbackForTesting)
        guard targetIP.isEmpty || policy.allows(targetIP) else {
            throw TailingError.protocolFailure("指定仪表地址不在当前 Wi-Fi 子网")
        }
        let signer: any HuidSigner
        switch Self.processSigner {
        case .success(let cached): signer = cached
        case .failure(let error): throw TailingError.protocolFailure("OpenCfMoto RSA identity unavailable: \(error)")
        }
        let interfaces = InterfaceAddresses.current().filter { $0.ipv4 == localIP && $0.isUp && !$0.isLoopback }
        var options = linkOptions
        let address = localIP
        options.interfaceProvider = {
            let current = InterfaceAddresses.current().filter { $0.ipv4 == address && $0.isUp && !$0.isLoopback }
            return current.isEmpty
                ? [InterfaceAddress(name: "configured-wifi", ipv4: address, netmask: "255.255.255.0")]
                : current
        }
        options.wifiInterfaceName = interfaces.first?.name
        // Keep OpenCfMoto's upstream discovery, retry, reconnect, encoder-default and nearby-port
        // timings. CarWithin remains the actual encoder owner and applies its selected CfmotoProfile.
        // In particular, do not forceNonTouch: the engine's native touch path is bridged below.
        let initialCanvas = Self.configureLegacyCapture(legacyCaptureCanvas, options: &options)
        let config = LinkConfiguration(profileOverride: Self.profileOverride(automatic: automaticProfile, advanced: usesAdvancedEasyConnProfile), learnedCanvas: initialCanvas,
            phone: PhoneIdentity(phoneUUID: Self.processPhoneUUID, phoneBrand: "Apple", phoneModel: phone.model),
            localHost: localIP, dashHost: targetIP.isEmpty ? nil : targetIP,
            maxReconnectAttempts: 20, framePullTimeout: 3)
        let network = LocalSubnetNetworkProvider(localIP: localIP, policy: policy,
                                                 allowLoopbackForTesting: allowLoopbackForTesting)
        #if canImport(Network)
        let discovery: DashDiscovery? = OpenCfMotoDashDiscovery(localIP: localIP, expectedHost: targetIP)
        let gateway = OpenCfMotoWiFiRoute.currentGateway()
        #else
        let discovery: DashDiscovery? = nil
        let gateway: String? = nil
        #endif
        let engine = EasyConnLink(configuration: config, network: network, frameSource: self,
                                  signer: signer, discovery: discovery, gateway: gateway, options: options)
        let sub = OpenCfMotoCore.Log.shared.subscribe { [weak self] line in
            self?.log("[OpenCfMoto] " + LogRedactor.redact(line.formatted()))
        }
        condition.lock()
        guard !closed else { condition.unlock(); OpenCfMotoCore.Log.shared.unsubscribe(sub); throw TailingError.closed }
        subscription = sub; link = engine
        eventTask = Task { [weak self] in
            for await event in engine.events {
                guard !Task.isCancelled else { break }
                self?.handle(event)
            }
        }
        log("[OpenCfMoto] 启动：本机=\(localIP)，网关=\(gateway ?? "子网推导")，仪表=\(targetIP.isEmpty ? "自动发现" : targetIP)，Bonjour + 网关探测 + 同网段备用端口扫描，profile=\(Self.profileOverride(automatic: automaticProfile, advanced: usesAdvancedEasyConnProfile)?.rawValue ?? "auto")")
        engine.start()
        let deadline = Date().addingTimeInterval(45)
        while !closed && failure == nil && (canvas == nil || !started) {
            if !condition.wait(until: deadline) {
                let detail = stateText
                condition.unlock()
                close()
                throw TailingError.timeout("OpenCfMoto 等待画布/开流，最后阶段：\(detail)")
            }
        }
        defer { condition.unlock() }
        try checkLocked()
    }

    private func handle(_ event: LinkEvent) {
        condition.lock()
        guard !closed else { condition.unlock(); return }
        var message: String?
        var learnedCanvas: VideoCanvas?
        var touchUpdate: ([EasyConnNormalizedTouch], VideoCanvas)?
        switch event {
        case .state(let state):
            stateText = state.description
            message = "[EasyConn 阶段] \(state.description)"
            if case .failed(let error) = state {
                // OpenCfMoto deliberately re-arms dashNotFound/lostLink/local-network failures
                // from its watchdog. Do not turn those recoverable states into a bridge-terminal
                // error; only fail immediately for conditions the engine cannot re-arm.
                switch error {
                case .dashNotFound, .lostLink, .localNetworkDenied, .localNetworkBlocked:
                    if linkOptions.timings.errorRearmInterval == nil {
                        failure = TailingError.protocolFailure(error.description)
                    }
                case .portInUse, .noWifiAddress:
                    failure = TailingError.protocolFailure(error.description)
                case .other(_) where !error.isTransientNetwork:
                    failure = TailingError.protocolFailure(error.description)
                case .other(_):
                    log("[OpenCfMoto] 临时网络错误，保留亿连会话并等待自动重连：\(error.description)")
                }
                touchState.reset()
                if let canvas { touchUpdate = ([], canvas) }
            }
        case .canvas(let value):
            canvas = value
            learnedCanvas = value
        case .mediaStarted: started = true
        case .touch(let touch):
            guard let canvas, let points = touchState.update(touch, canvas: canvas) else {
                condition.unlock()
                return
            }
            touchUpdate = (points, canvas)
        case .steering(let action):
            condition.unlock()
            onSteering?(action)
            return
        case .stats(let stats):
            sent = stats.framesSent
            message = "[OpenCfMoto PXC 发送统计] 已写入TCP=\(stats.framesSent)帧 / \(stats.bytesSent)字节，关键帧=\(stats.keyframesSent)，空拉帧=\(stats.missedPulls)；TCP写入不等于仪表已显示"
        case .dashIdentified(let info):
            message = "[OpenCfMoto PXC 仪表] \(info.huName)，channel=\(info.channel)，profile=\(info.profile.rawValue)"
        }
        condition.broadcast(); condition.unlock()
        if let learnedCanvas, remembersGenericCanvas {
            EasyConnGenericCanvasMemory.save(width: learnedCanvas.width, height: learnedCanvas.height, ssid: ssid)
            log("[OpenCfMoto PXC 画布记忆] 已记住 \(learnedCanvas.width)×\(learnedCanvas.height)（Wi-Fi=\((ssid ?? "").isEmpty ? "默认" : "当前 SSID")）；下次启动将自动匹配 CarPlay 画布")
        }
        if let touchUpdate { onTouches?(touchUpdate.0, touchUpdate.1) }
        if let message { log(message) }
    }

    func prepare(canvas next: VideoCanvas, parameters: EncoderParameters) {
        condition.lock()
        // PXC may negotiate portrait phone canvases as well as landscape dashboards.
        // Keep the shared per-edge + total-pixel safety budget, but do not apply the
        // landscape 2160-pixel height cap to portrait sessions (e.g. 1072×2336).
        if automaticProfile && !AutomotiveEasyConnAdapter.allowsOutput(width: next.width, height: next.height) {
            failure = TailingError.protocolFailure("亿连仪表协商画布尺寸超出安全范围（单边 240–4096，总像素不超过 3840×2160）")
            condition.broadcast(); condition.unlock(); return
        }
        if let previous = canvas, previous.width != next.width || previous.height != next.height {
            failure = TailingError.protocolFailure("仪表会话内修改画布，请重新开启输出")
        }
        canvas = next
        condition.broadcast(); condition.unlock()
    }
    func resynchronize() {
        frames.resynchronize()
        condition.lock(); requests = 0; condition.broadcast(); condition.unlock()
    }
    private func clearTimedOutPull() {
        condition.lock()
        requests = max(0, requests - 1)
        condition.broadcast()
        condition.unlock()
    }

    func nextFrame(timeout: TimeInterval) async -> EncodedFrame? {
        notePull()
        let frame = await frames.next(timeout: timeout)
        if frame == nil { clearTimedOutPull() }
        return frame
    }
    private func notePull() {
        condition.lock(); requests += 1; condition.broadcast(); condition.unlock()
    }
    func mediaStopped() {
        condition.lock()
        started = false; requests = 0
        touchState.reset()
        let touchCanvas = canvas
        condition.broadcast(); condition.unlock()
        if let touchCanvas { onTouches?([], touchCanvas) }
        frames.resynchronize()
    }
    func waitForH264Request() throws {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(10)
        while requests == 0 && !closed && failure == nil {
            if !condition.wait(until: deadline) { throw TailingError.timeout("OpenCfMoto PXC 未收到仪表114拉帧请求，阶段：\(stateText)") }
        }
        try checkLocked()
        requests -= 1
    }
    func sendH264(_ data: Data, keyframe: Bool) throws {
        try checkHealth()
        guard data.count > 4, data.count <= 8 * 1024 * 1024, data.prefix(4) == Data([0,0,0,1]) else {
            throw TailingError.protocolFailure("EasyConn H.264 Annex B 无效")
        }
        frames.push(EncodedFrame(accessUnit: data, isKeyframe: keyframe))
    }
    func offerWiFiAudio(_ pcm: Data?, sampleRate: Int, channels: Int, source: UUID, navigation: Bool = false, isCurrent: @escaping @Sendable () -> Bool) {
        condition.lock()
        let current = closed ? nil : link
        condition.unlock()
        current?.offerWiFiAudio(pcm, sampleRate: sampleRate, channels: channels, source: source, navigation: navigation, isCurrent: isCurrent)
    }

    func checkHealth() throws {
        condition.lock(); defer { condition.unlock() }; try checkLocked()
    }
    private func checkLocked() throws {
        if let failure { throw failure }
        if closed { throw TailingError.closed }
    }
    func close() {
        condition.lock()
        guard !closed else { condition.unlock(); return }
        closed = true
        let engine = link; link = nil
        let task = eventTask; eventTask = nil
        let sub = subscription; subscription = nil
        touchState.reset()
        let touchCanvas = canvas
        condition.broadcast(); condition.unlock()
        if let touchCanvas { onTouches?([], touchCanvas) }
        engine?.stop(); task?.cancel(); frames.close()
        if let sub { OpenCfMotoCore.Log.shared.unsubscribe(sub) }
        log("[EasyConn 恢复] 本轮连接已关闭，10920/10921/10922 监听已释放")
    }

    /// OpenCfMoto's discovery ladder may choose Bonjour, a subnet gateway or a nearby open port.
    /// Keep every outbound attempt pinned to this Wi-Fi subnet (or the explicit host) while letting
    /// the engine choose the actual candidate host and port.
    private final class LocalSubnetNetworkProvider: NetworkProvider, @unchecked Sendable {
        private let provider: POSIXNetworkProvider
        private let policy: EasyConnPeerPolicy

        init(localIP: String, policy: EasyConnPeerPolicy, allowLoopbackForTesting: Bool) {
            self.policy = policy
            let actualInterfaces = InterfaceAddresses.current().filter {
                $0.ipv4 == localIP && $0.isUp && !$0.isLoopback
            }
            provider = POSIXNetworkProvider(options: .init(bindHost: localIP,
                bindToInterface: !actualInterfaces.isEmpty && !allowLoopbackForTesting,
                interfaceProvider: { actualInterfaces }))
        }

        func listen(port: UInt16) async throws -> any StreamListener {
            try await provider.listen(port: port)
        }

        func connect(host: String, port: UInt16, timeout: TimeInterval) async throws -> any ByteStream {
            guard policy.allows(host) else {
                throw TransportError.failed("拒绝连接非当前 Wi-Fi 子网目标：\(host):\(port)")
            }
            return try await provider.connect(host: host, port: port, timeout: timeout)
        }
    }

}
#endif

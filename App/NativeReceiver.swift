import Foundation
import Network
import CoreGraphics

// Receiver-queue-owned reservations. Counts include callbacks waiting for the
// main queue and remain reserved across a receiver restart until acknowledged.
private struct LocalVideoDeliveryBudget {
    static let maximumCount = 12
    static let maximumInputBytes = 16 * 1024 * 1024
    private(set) var count = 0
    private(set) var inputBytes = 0

    func canAdmit(_ bytes: Int) -> Bool {
        bytes >= 0 && count < Self.maximumCount && bytes <= Self.maximumInputBytes - inputBytes
    }
    func canResume(_ bytes: Int, keyframe: Bool) -> Bool {
        keyframe && count < Self.maximumCount / 2 && canAdmit(bytes)
    }
    mutating func reserve(_ bytes: Int) {
        precondition(canAdmit(bytes))
        count += 1; inputBytes += bytes
    }
    mutating func complete(_ bytes: Int) {
        precondition(count > 0 && bytes >= 0 && bytes <= inputBytes)
        count -= 1; inputBytes -= bytes
    }
}

/// All listener/session state is confined to queue. UI callbacks are always main-thread.
final class NativeReceiver {
    private let queue = DispatchQueue(label: "TDSCarKit.receiver")
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var sessions: [UUID: SessionState] = [:]
    /// Access units handed to the main thread but not yet consumed. Over the limit, the local
    /// display skips to the next keyframe instead of dropping arbitrary (dependent) P-frames.
    private var localDeliveryBudget = LocalVideoDeliveryBudget()
    private var localInFlight: Int { localDeliveryBudget.count }
    private var localSkipping = false
    private var localVideoEnabled = true
    private let videoArrivalLock = NSLock()
    private var videoArrivalUptime: TimeInterval?
    /// Last authenticated media frame received, even when local preview decoding is suspended.
    var lastVideoArrivalUptime: TimeInterval? {
        videoArrivalLock.lock(); defer { videoArrivalLock.unlock() }
        return videoArrivalUptime
    }
    private func recordVideoArrival() {
        videoArrivalLock.lock(); videoArrivalUptime = ProcessInfo.processInfo.systemUptime; videoArrivalLock.unlock()
    }

    func setLocalVideoEnabled(_ enabled: Bool) {
        queue.async { [weak self] in
            self?.localVideoEnabled = enabled
            if !enabled { self?.localSkipping = false }
        }
    }
    #if DEBUG
    private var diagnosticStarted = ProcessInfo.processInfo.systemUptime
    private var diagnosticCPU = TailingPerformanceDiagnostics.cpuTime()
    private var diagnosticFrames = 0, diagnosticBytes = 0
    private var diagnosticPreviousArrival: Double?
    private var diagnosticGap = 0.0, diagnosticWork = 0.0, diagnosticMainDelay = 0.0, diagnosticMainWork = 0.0
    private func recordPerformance(arrival: Double, bytes: Int, work: Double) {
        diagnosticFrames += 1; diagnosticBytes += bytes
        if let previous = diagnosticPreviousArrival { diagnosticGap = max(diagnosticGap, arrival - previous) }
        diagnosticPreviousArrival = arrival; diagnosticWork = max(diagnosticWork, work)
        let elapsed = arrival - diagnosticStarted
        guard elapsed >= 5 else { return }
        let cpu = TailingPerformanceDiagnostics.cpuTime()
        log(String(format: CWL("接收性能：输入 %.1f FPS / %.0f KiB/s，最大帧间隔 %.0f ms，转发最大 %.1f ms，本机队列 %d，主线程排队/处理最大 %.1f/%.1f ms，CPU %.0f%%（单核100%%），热状态 %d，低电量模式 %d"),
            Double(diagnosticFrames) / elapsed, Double(diagnosticBytes) / elapsed / 1024,
            diagnosticGap * 1000, diagnosticWork * 1000, localInFlight,
            diagnosticMainDelay * 1000, diagnosticMainWork * 1000,
            (cpu - diagnosticCPU) / elapsed * 100, ProcessInfo.processInfo.thermalState.rawValue,
            ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0))
        diagnosticStarted = arrival; diagnosticCPU = cpu; diagnosticFrames = 0; diagnosticBytes = 0
        diagnosticGap = 0; diagnosticWork = 0; diagnosticMainDelay = 0; diagnosticMainWork = 0
    }
    #endif
    // forceKeyFrame state: throttled sends, resent every second until a keyframe arrives.
    private var keyframeWantedSince: DispatchTime?
    private var keyframeLastSent: DispatchTime?
    private var keyframeAttempts = 0
    private var keyframeReason = ""
    private var touchSlots = TouchSlots(count: CarPlayInfo.touchContacts)
    private var startupTouchBoundary = StartupTouchBoundary()
    private var startupTouchView: CarPlayGeometryWire.Rect?
    // Queue-confined, local-only diagnostic. No coordinates or device identity.
    private var localTouchRouteEvidence = Set<String>()
    /// Queue-confined correlation marker: only a tap originating on the iPhone preview
    /// may bind the following OEM requestUI to the local fullscreen transition.
    private var lastLocalPreviewTouchUptime: TimeInterval?
    private var localPreviewTouchInProgress = false
    private var displaySize: (width: Int, height: Int)?
    private var nightMode: Bool?
    private let generationLock = NSLock()
    private var generation = UUID()
    // Main-thread deliveries must not observe a retired receiver run.
    private func isCurrentGeneration(_ expected: UUID) -> Bool {
        generationLock.lock(); defer { generationLock.unlock() }
        return generation == expected
    }
    private var browserRegionRecommendation: Int?
    private var browserRegionViewer: UUID?
    private var browserGeometryStartupPending = false
    private var browserGeometryWaitingForFullscreenLogged = false
    private var browserGeometryStartupTimeout: DispatchWorkItem?
    private var airPlayIdentity: AirPlayCredentials?
    private let videoOutput = VideoOutputServer()
    private let carLife = CarLifeOutput()
    private let zeeho = ZeehoOutput()
    private let zeeho62 = Zeeho62Legacy.ZeehoOutput()
    var onZeehoState: ((String) -> Void)?
    private let ninebot = NinebotOutput()
    var onNinebotState: ((String) -> Void)?
    private let cfmoto5 = CfmotoOutput(name: "cfmoto5")
    private let cfmoto62 = CfmotoOutput(name: "cfmoto62")
    var onCfmotoState: ((String) -> Void)?
    private let tailing = TailingOutput()
    var onTailingState: ((String) -> Void)?
    private lazy var carLink = CarLinkRelay(queue: queue)
    var onCarLifeState: ((String) -> Void)?
    var onCarLinkState: ((String) -> Void)?
    /// Main thread: the primary browser's screen changed.
    var onBrowserDisplay: ((BrowserDisplay?, UUID?) -> Void)?
    /// Main thread: the initial browser viewport has been applied to the first CarPlay /info response.
    var onBrowserGeometryFailure: ((String) -> Void)?
    var onBrowserGeometryResolved: ((Int, Int, Bool) -> Void)?
    /// Main thread: a browser keeps hitching.
    var onBrowserStruggling: ((String, String) -> Void)?
    /// Main thread: the CarPlay car button was tapped (requestUI).
    var onCarUIRequested: (() -> Void)?
    // NetService must be published/stopped on a thread with a run loop (main).
    private var discoveryService: NetService?
    var onLog: ((String) -> Void)?
    var onListening: ((UInt16) -> Void)?
    var onControlConnected: (() -> Void)?
    var onControlRetired: (() -> Void)?
    var onVideo: ((Result<[Data], Error>, VideoCodec) -> Void)?
    var onAirPlayReady: ((UUID) -> Void)?
    var onVideoOutputState: ((String) -> Void)?
    func readBrowserPlayerStats(_ completion: @escaping (String) -> Void) { videoOutput.readPlayerStats(completion) }
    var onFailure: (() -> Void)?

    /// BMS updates are serialized with output startup; CoreGraphics images are
    /// immutable and reused by the instrument encoder until the next update.
    func setBMSOverlay(_ image: CGImage?, configuration: ANTBMSCardConfiguration) {
        queue.async { [weak self] in self?.ninebot.setBMSOverlay(image, configuration: configuration) }
    }

    private func configureCarLifeCallbacks() {
        carLife.onLog = { [weak self] in self?.log($0) }
        carLife.onState = { [weak self] in self?.onCarLifeState?($0) }
        carLife.onTouches = { [weak self] in self?.touches(source: "carlife", $0) }
        carLife.onControl = { [weak self] in self?.press($0) }
        carLife.onKeyframeRequest = { [weak self] in self?.requestKeyFrame(reason: $0) }
    }

    /// Discover and negotiate on the same sockets that will carry the first frame.
    func prepareCarLife(configuration: ReceiverConfiguration, area: Int, direction: DerPlayCarLifeDisplay.Direction = .automatic,
                        profileAreas: [Int] = [], profileFallbackIndex: Int = 0,
                        onReady: @escaping (Int, Int, Int, Int, Int, Int) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            self.configureCarLifeCallbacks()
            self.carLife.start(targetAddress: configuration.carLifeAddress, width: configuration.width,
                               height: configuration.height, fps: configuration.maxFPS, autoDisplayArea: area, direction: direction,
                               profileAreas: profileAreas, profileFallbackIndex: profileFallbackIndex,
                               onInitialDisplay: { width, height, fps, rawWidth, rawHeight, tier in
                DispatchQueue.main.async { onReady(width, height, fps, rawWidth, rawHeight, tier) }
            })
        }
    }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity, advertise: Bool = true,
               preferredViewer: UUID? = nil, preservePreparedCarLife: Bool = false) {
        let listening = onListening
        let browserDisplay = onBrowserDisplay, browserStruggling = onBrowserStruggling
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue(preserveCarLife: preservePreparedCarLife && configuration.carLifeEnabled)
            self.videoOutput.onLog = { [weak self] in self?.log($0) }
            self.videoOutput.onAirPlayReady = { [weak self] id in
                DispatchQueue.main.async { [weak self] in self?.onAirPlayReady?(id) }
            }
            self.videoOutput.onState = { [weak self] in self?.onVideoOutputState?($0) }
            self.videoOutput.onKeyframeRequest = { [weak self] in self?.requestKeyFrame(reason: $0) }
            self.displaySize = (configuration.width, configuration.height)
            self.configureStartupTouchView(configuration)
            self.videoOutput.onTouches = { [weak self] source, points in self?.touches(source: source, points) }
            self.videoOutput.onControl = { [weak self] in self?.press($0) }
            let displayGeneration = self.generation
            let displayProfile = configuration.dynamicDisplayProfile
            self.browserGeometryStartupPending = configuration.browserAutoAdaptBeforeCarPlay
            self.browserGeometryWaitingForFullscreenLogged = false
            let onDisplay: (BrowserDisplay?, UUID?) -> Void = { [weak self] display, viewerID in
                DispatchQueue.main.async { browserDisplay?(display, viewerID) }
                if let display, configuration.browserAutoAdaptBeforeCarPlay {
                    self?.queue.async { [weak self] in
                        guard let self, self.generation == displayGeneration,
                              self.browserGeometryStartupPending else { return }
                        guard self.browserDisplayFillsScreen(display) else {
                            if !self.browserGeometryWaitingForFullscreenLogged {
                                self.browserGeometryWaitingForFullscreenLogged = true
                                self.log(CWL("接收页面尚未占满屏幕；请点全屏按钮后再协商 CarPlay 显示尺寸。"))
                            }
                            return
                        }
                        self.browserGeometryWaitingForFullscreenLogged = false
                        self.finishBrowserGeometryStartup(display: display, configuration: configuration,
                            identity: identity, onReady: listening, generation: displayGeneration)
                    }
                }
                guard let displayProfile else { return }
                self?.queue.async { [weak self] in
                    guard let self, self.generation == displayGeneration else { return }
                    if self.browserRegionViewer != viewerID || display == nil {
                        self.browserRegionRecommendation = nil
                        self.browserRegionViewer = viewerID
                    }
                    guard let display, let index = displayProfile.recommendedRegion(viewportWidth: display.width, viewportHeight: display.height, previous: self.browserRegionRecommendation),
                          index != self.browserRegionRecommendation else { return }
                    self.browserRegionRecommendation = index
                    let region = displayProfile.regions[index]
                    self.log("DerPlay experimental browser View Area candidate: \(index) (\(region.width)x\(region.height))")
                    self.tryBrowserDisplayProbe(profile: displayProfile)
                }
            }
            let onStruggling: (String, String) -> Void = { peer, reason in DispatchQueue.main.async { browserStruggling?(peer, reason) } }
            if let target = configuration.zeehoAddress {
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                    versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                    model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                    width: configuration.width, height: configuration.height, rotation: 1)
                if configuration.zeehoProfile == .zeeho62 {
                    let legacyPhone = Zeeho62Legacy.TailingPhoneInfo(package: phone.package, versionCode: phone.versionCode,
                        model: phone.model, systemVersion: phone.systemVersion, width: phone.width, height: phone.height, rotation: phone.rotation)
                    self.zeeho62.start(localAddress: configuration.address,
                        targetAddress: configuration.zeehoAutomaticAddress ? "" : target, phone: legacyPhone,
                        onState: { [weak self] in self?.onZeehoState?($0) },
                        onLog: { [weak self] in self?.log($0) },
                        requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: "极核 6.2 寸解码恢复") })
                } else {
                    self.zeeho.start(localAddress: configuration.address,
                        targetAddress: configuration.zeehoAutomaticAddress ? "" : target,
                        profile: configuration.zeehoProfile, frameRate: configuration.zeehoFrameRate,
                        videoMode: configuration.zeehoVideoMode,
                        sourceSize: InstrumentFrameSize(width: configuration.width, height: configuration.height), phone: phone,
                        onState: { [weak self] in self?.onZeehoState?($0) },
                        onLog: { [weak self] in self?.log($0) },
                        requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: CWL("极核解码恢复")) })
                }
            }
            if let profile = configuration.cfmotoProfile,
               let target = configuration.cfmotoAddress.flatMap({ $0.isEmpty ? nil : $0 })
                   ?? PxcConnection.gateway(for: configuration.address) {
                let output = profile == .sixInch ? self.cfmoto62 : self.cfmoto5
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                    versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                    model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                    width: configuration.width, height: configuration.height, rotation: 1)
                output.start(localAddress: configuration.address, targetAddress: target, phone: phone, profile: profile,
                             onState: { [weak self] in self?.onCfmotoState?($0) },
                             onLog: { [weak self] in self?.log($0) },
                             requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: "春风解码恢复") })
            }
            if let target = configuration.ninebotAddress {
                self.ninebot.start(localAddress: configuration.address, targetAddress: target, mode: configuration.ninebotMode,
                    onState: { [weak self] in self?.onNinebotState?($0) },
                    onLog: { [weak self] in self?.log($0) },
                    requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: CWL("九号解码恢复")) })
            }
            if let target = configuration.tailingAddress {
                self.tailing.onLog = { [weak self] in self?.log($0) }
                self.tailing.onState = { [weak self] in self?.onTailingState?($0) }
                self.tailing.onKeyframeRequest = { [weak self] in self?.requestKeyFrame(reason: CWL("台铃解码恢复")) }
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                    versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                    model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                    width: configuration.width, height: configuration.height, rotation: 1)
                self.tailing.start(localAddress: configuration.address, targetAddress: target, phone: phone)
            }
            if configuration.carLifeEnabled && !preservePreparedCarLife {
                self.configureCarLifeCallbacks()
                self.carLife.start(targetAddress: configuration.carLifeAddress, width: configuration.width,
                                   height: configuration.height, fps: configuration.maxFPS)
            }
            if let address = configuration.carLinkRelayAddress {
                self.carLink.onState = { [weak self] status in
                    self?.log(status)
                    DispatchQueue.main.async { [weak self] in self?.onCarLinkState?(status) }
                }
                self.carLink.onTouches = { [weak self] in self?.touches(source: "carlink-relay", $0) }
                self.carLink.onControl = { [weak self] in self?.press($0) }
                self.carLink.onKeyframe = { [weak self] in self?.requestKeyFrame(reason: CWL("CarLink 中继")) }
                self.carLink.start(host: address, port: ReceiverConfiguration.carLinkRelayPort, fps: configuration.maxFPS)
            }
            if let port = configuration.videoOutputPort {
                self.videoOutput.start(port: port, securePort: configuration.secureVideoOutputPort,
                                       width: configuration.width, height: configuration.height, fps: configuration.maxFPS,
                                       performance: configuration.browserPerformance, showTouches: configuration.showTouches,
                                       preferredViewer: preferredViewer, browserAudio: configuration.browserAudio,
                                       airPlayStreamID: configuration.airPlayStreamID, airPlayAddress: configuration.address,
                                       onDisplay: onDisplay, onStruggling: onStruggling)
            }
            do { self.airPlayIdentity = advertise ? try AirPlayCredentials() : nil }
            catch { self.fail(CWL("AirPlay 身份创建失败：{1}", [String(describing: error.localizedDescription)])); return }
            if configuration.audioEnabled {
                do {
                    for bits: UInt64 in [0x10000000, 0x20000000, 0x40000000] {
                        let format = try ReceiverAudioFormat(bits: bits)
                        _ = try NativeAudioDecoder(format: format)
                        _ = try NativeOpusEncoder(rate: format.sampleRate)
                    }
                    self.log(CWL("原生 Opus 语音编解码器可用（16/24/48 kHz）"))
                } catch { self.fail(CWL("无线音频编解码器不可用：{1}", [String(describing: error.localizedDescription)])); return }
            }
            self.log(CWL("请求 {1}×{2} @ {3} FPS，{4}；音频{5}", [String(describing: configuration.width), String(describing: configuration.height), String(describing: configuration.maxFPS), String(describing: configuration.videoCodec.displayName), String(describing: configuration.audioEnabled ? CWL("已启用（PCM/AAC/Opus）") : CWL("已关闭"))]))
            if configuration.browserAutoAdaptBeforeCarPlay {
                let timeout = DispatchWorkItem { [weak self] in
                    guard let self, self.generation == displayGeneration, self.browserGeometryStartupPending else { return }
                    self.failBrowserGeometry(CWL("未获取有效屏幕尺寸，请重新启动并在接收设备打开全屏页面。"), generation: displayGeneration)
                }
                self.browserGeometryStartupTimeout = timeout
                self.queue.asyncAfter(deadline: .now() + 45, execute: timeout)
            } else if configuration.browserAudio {
                // Fixed-size browser mode has no viewport gate. Wait for the actual
                // HTTP/HTTPS listener before advertising CarPlay audio capability.
                self.videoOutput.waitForBrowserListener { [weak self] ready in
                    guard let self else { return }
                    self.queue.async { [weak self] in
                        guard let self, self.generation == displayGeneration else { return }
                        guard ready else {
                            self.fail("R187: browser audio sink listener not ready; CarPlay startup cancelled")
                            return
                        }
                        self.log("R187: browser listener ready before CarPlay advertisement (not playback confirmation)")
                        self.listen(configuration: configuration, identity: identity, port: configuration.port, onReady: listening)
                    }
                }
            } else {
                self.listen(configuration: configuration, identity: identity, port: configuration.port, onReady: listening)
            }
        }
    }
    private func browserDisplayFillsScreen(_ display: BrowserDisplay) -> Bool {
        DisplayGeometry.fillsScreen(viewportWidth: display.width, viewportHeight: display.height,
            screenWidth: display.screenWidth, screenHeight: display.screenHeight, fullscreen: display.fullscreen)
    }

    private func finishBrowserGeometryStartup(display: BrowserDisplay, configuration: ReceiverConfiguration,
                                               identity: AccessoryIdentity, onReady: ((UInt16) -> Void)?,
                                               generation expectedGeneration: UUID) {
        guard browserGeometryStartupPending, generation == expectedGeneration else { return }
        browserGeometryStartupPending = false
        browserGeometryStartupTimeout?.cancel(); browserGeometryStartupTimeout = nil

        // Use the actual tier candidates, not the provisional default raster.
        let candidates = configuration.browserGeometryBounds
        guard let fit = DisplayGeometry.fitPreservingRatio(ratioWidth: display.width, ratioHeight: display.height,
                                                            landscapeBounds: candidates) else {
            failBrowserGeometry(CWL("当前协议无法保持所选画面比例，请选择其他比例或连接模式。"), generation: expectedGeneration)
            return
        }
        var resolved = configuration
        resolved.width = fit.size.width; resolved.height = fit.size.height
        let run = expectedGeneration
        videoOutput.updateOutputSize(width: resolved.width, height: resolved.height) { [weak self] updated in
            guard let self else { return }
            self.queue.async {
                guard self.generation == run else { return }
                guard updated else {
                    self.failBrowserGeometry(CWL("浏览器输出尺寸更新失败，请重新连接。"), generation: run)
                    return
                }
                self.displaySize = (resolved.width, resolved.height)
                self.configureStartupTouchView(resolved)
                self.log(CWL("已在 CarPlay 握手前识别接收屏幕 {1}×{2}，输出画面调整为 {3}×{4}。", [
                    String(display.width), String(display.height), String(resolved.width), String(resolved.height)
                ]))
                let onResolved = self.onBrowserGeometryResolved
                DispatchQueue.main.async {
                    onResolved?(resolved.width, resolved.height, fit.adjustedForMinimumSide)
                }
                self.listen(configuration: resolved, identity: identity, port: resolved.port, onReady: onReady)
            }
        }
    }

    private func failBrowserGeometry(_ message: String, generation expectedGeneration: UUID) {
        guard generation == expectedGeneration else { return }
        let failure = onBrowserGeometryFailure
        log(message)
        stopOnQueue()
        DispatchQueue.main.async { failure?(message) }
    }

    private func listen(configuration: ReceiverConfiguration, identity: AccessoryIdentity, port: UInt16?, onReady: ((UInt16) -> Void)?) {
        let generation = self.generation
        do {
            let candidate = try NWListener(using: .tcp, on: port.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any)
            // Local-only playback has no external sink readiness gate. Wait for
            // the AirPlay registration event as well as TCP readiness on cold start.
            let waitsForRegistration = configuration.mayLoopBackLocally && configuration.videoOutputPort == nil &&
                !configuration.carLifeEnabled && configuration.zeehoAddress == nil && configuration.cfmotoProfile == nil &&
                configuration.ninebotAddress == nil && configuration.tailingAddress == nil && configuration.carLinkRelayAddress == nil &&
                airPlayIdentity != nil
            var readyPort: UInt16?
            var registered = false
            var delivered = false
            var readyUptime: TimeInterval?
            let registrationWait: TimeInterval = 1.5 // R244 candidate: bounded local-only fallback
            let deliverReady: (Bool) -> Void = { [weak self, weak candidate] timedOut in
                guard let self, let candidate, self.generation == generation, self.listener === candidate,
                      !delivered, let actualPort = readyPort,
                      !waitsForRegistration || registered || timedOut else { return }
                delivered = true
                if waitsForRegistration {
                    let elapsed = max(0, ProcessInfo.processInfo.systemUptime - (readyUptime ?? ProcessInfo.processInfo.systemUptime))
                    self.log("R244: local registration gate elapsed_ms=\(Int(elapsed * 1000)) fallback=\(timedOut && !registered)")
                    self.log(timedOut && !registered
                        ? "R233: local Bonjour registration not observed; using existing direct startup fallback"
                        : "R233: local RTSP and Bonjour registration ready")
                }
                let advertiseDiscovery = self.airPlayIdentity != nil
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isCurrentGeneration(generation) else { return }
                    if advertiseDiscovery {
                        let service = NetService(domain: "local.", type: ReceiverConfiguration.discoveryType,
                            name: configuration.name, port: Int32(actualPort))
                        service.setTXTRecord(NetService.data(fromTXTRecord: [
                            "app": Data("TDSCarKit".utf8), "deviceid": Data(configuration.deviceID.utf8)]))
                        self.discoveryService?.stop(); self.discoveryService = service; service.publish()
                        self.onLog?(CWL("正在通过 {1} 发布 {2}", [String(describing: ReceiverConfiguration.discoveryType), String(describing: configuration.name)]))
                    }
                    onReady?(actualPort)
                }
            }
            if let airPlayIdentity {
                let features = CarPlayInfo.features(audio: configuration.audioEnabled)
                let txt: [String: String] = ["deviceid": configuration.deviceID,
                    "features": String(format: "0x%x,0x%x", UInt32(truncatingIfNeeded: features), UInt32(truncatingIfNeeded: features >> 32)),
                    "flags": "0x4", "model": "TDSCarKit1,1", "srcvers": "509.11", "protovers": "1.1",
                    "pi": airPlayIdentity.identifier, "pk": airPlayIdentity.signingKey.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()]
                candidate.service = NWListener.Service(name: configuration.name, type: "_airplay._tcp", txtRecord: NWTXTRecord(txt))
                candidate.serviceRegistrationUpdateHandler = { [weak self, weak candidate] change in
                    guard let self, let candidate, self.generation == generation, self.listener === candidate else { return }
                    self.log(CWL("Bonjour 注册状态：{1}", [String(describing: change)]))
                    if case .add = change { registered = true; deliverReady(false) }
                    if case .remove = change { registered = false }
                }
            }
            listener = candidate
            candidate.stateUpdateHandler = { [weak self, weak candidate] state in
                guard let self, let candidate, self.generation == generation, self.listener === candidate else { return }
                switch state {
                case .ready:
                    guard let actualPort = candidate.port?.rawValue else { self.fail(CWL("监听器未获得端口")); return }
                    self.log(CWL("原生 RTSP 监听器已在端口 {1} 就绪", [String(describing: actualPort)]))
                    guard readyPort == nil else { return }
                    readyUptime = ProcessInfo.processInfo.systemUptime
                    readyPort = actualPort
                    deliverReady(false)
                    if waitsForRegistration && !delivered {
                        self.log("R233: waiting for local Bonjour registration before iAP2 startup")
                        self.queue.asyncAfter(deadline: .now() + registrationWait) { deliverReady(true) }
                    }
                case .failed(let error):
                    if port != nil, case .posix(.EADDRINUSE) = error {
                        self.log(CWL("端口 {1} 已被占用，正在申请可用端口", [String(describing: port!)]))
                        candidate.cancel(); self.listener = nil
                        self.listen(configuration: configuration, identity: identity, port: nil, onReady: onReady)
                    } else { self.fail(CWL("监听器失败：{1}", [String(describing: error.localizedDescription)])) }
                default: break
                }
            }
            candidate.newConnectionHandler = { [weak self, weak candidate] connection in
                guard let self, self.generation == generation, self.listener === candidate,
                      self.connections.count < 8 else { connection.cancel(); return }
                let id = UUID(); self.connections[id] = connection
                let state = SessionState(credentials: self.airPlayIdentity)
                self.sessions[id] = state
                if case .hostPort(let host, _) = connection.endpoint { state.peerAddress = "\(host)" }
                connection.stateUpdateHandler = { [weak self, weak connection] update in
                    guard let self, let connection, self.generation == generation,
                          self.connections[id] === connection else { return }
                    switch update {
                    case .ready:
                        self.log(CWL("收到控制连接"))
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.isCurrentGeneration(generation) else { return }
                            self.onControlConnected?()
                        }
                        self.receive(connection, id: id, state: state, configuration: configuration, identity: identity)
                    case .failed, .cancelled:
                        self.retireControlConnection(connection, id: id)
                    default: break
                    }
                }
                connection.start(queue: self.queue)
            }
            candidate.start(queue: queue)
        } catch let error as NWError {
            if port != nil, case .posix(.EADDRINUSE) = error {
                log(CWL("端口 {1} 已被占用，正在申请可用端口", [String(describing: port!)]))
                listen(configuration: configuration, identity: identity, port: nil, onReady: onReady)
            } else { fail(CWL("无法创建监听器：{1}", [String(describing: error.localizedDescription)])) }
        } catch { fail(CWL("无法创建监听器：{1}", [String(describing: error)])) }
    }
    private func fail(_ message: String) {
        log(message); stopOnQueue()
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }
    func stop() { queue.async { [weak self] in self?.stopOnQueue() } }
    private var activeMedia: CarPlayMediaSession? { sessions.values.first(where: { $0.media != nil })?.media }
    /// One-shot, opt-in diagnostic. Keep the complete raster visible and never infer
    /// presentation from an RTSP status. No active gesture may cross the transition.
    private func tryBrowserDisplayProbe(profile: DynamicDisplayWire) {
        guard let index = browserRegionRecommendation, index != 0, browserRegionViewer != nil,
              touchSlots.isEmpty else { return }
        let active = sessions.values.filter { $0.media != nil }
        guard active.count == 1, let state = active.first, let media = state.media,
              state.declaredDisplayAreaCount == profile.regions.count, state.verifiedDisplayDeclaration,
              !state.displayProbe.blocksTouches, media.readyForDisplayProbe,
              let command = profile.command(index: index), state.displayProbe.begin(index: index) else { return }
        let run = generation
        log("DerPlay experimental: sending one View Area probe (index \(index)); full raster retained, touch suspended for this session")
        let sent = media.sendTrackedDisplayCommand(command) { [weak self, weak state, weak media] outcome in
            guard let self, let state, let media, self.generation == run,
                  self.sessions.values.contains(where: { $0 === state }), state.media === media else { return }
            state.displayProbe.finish(outcome)
            self.log("DerPlay experimental View Area response: \(outcome); presentation unverified")
            // One refresh after the declared 300 ms transition, not a repeat of the layout command.
            // Preserve the entire raster and touch guard: even a new IDR is not presentation evidence.
            guard DerPlayDisplayEventReplies.shouldRefreshVideo(after: outcome) else { return }
            self.queue.asyncAfter(deadline: .now() + .milliseconds(350)) { [weak self, weak state, weak media] in
                guard let self, let state, let media, self.generation == run,
                      self.sessions.values.contains(where: { $0 === state }), state.media === media,
                      media.readyForDisplayProbe else { return }
                let refreshed = media.requestKeyFrame()
                self.log("DerPlay experimental: post-probe keyframe request submitted=\(refreshed); presentation unverified")
            }
        }
        if !sent {
            state.displayProbe.finish(.writeFailed)
            log("DerPlay experimental View Area probe could not be submitted; no automatic retry")
        }
    }
    private func configureStartupTouchView(_ configuration: ReceiverConfiguration) {
        startupTouchBoundary = StartupTouchBoundary()
        let decision = CarPlayGeometryWire.decide(configuration.officialGeometrySnapshot,
            width: configuration.width, height: configuration.height, dynamic: configuration.dynamicDisplayProfile != nil)
        if case let .viewArea(view, _, _) = decision { startupTouchView = view }
        else { startupTouchView = CarPlayGeometryWire.sharedOperation(configuration.officialGeometrySnapshot, decision: decision, width: configuration.width, height: configuration.height) }
    }
    // Ordered with HID on the receiver queue. Reset diagnostic de-duplication
    // on presentation changes without changing slot ownership or OEM pairing.
    func resetLocalTouchPresentationEvidence() {
        queue.async { [weak self] in self?.localTouchRouteEvidence.removeAll() }
    }

    private func recordLocalTouchRoute(_ source: String, _ outcome: String) {
        guard source == "local", localTouchRouteEvidence.insert(outcome).inserted else { return }
        log("R398 local HID route: \(outcome)")
    }

    /// All fingers currently held by `source` (normalized 0…1); an empty list releases them.
    func touches(source: String, _ points: [TouchPoint]) {
        queue.async { [weak self] in
            guard let self else { return }
            guard let size = self.displaySize else {
                self.recordLocalTouchRoute(source, "missing-display")
                return
            }
            let hadContacts = !points.isEmpty
            var points = points
            if source == "local", let view = self.startupTouchView {
                points = self.startupTouchBoundary.filter(points, width: size.width, height: size.height,
                    x: view.x, y: view.y, areaWidth: view.width, areaHeight: view.height)
            }
            if hadContacts, points.isEmpty { self.recordLocalTouchRoute(source, "startup-boundary-rejected") }
            if source == "local" {
                if !points.isEmpty {
                    self.localPreviewTouchInProgress = true
                    self.lastLocalPreviewTouchUptime = nil
                } else if self.localPreviewTouchInProgress {
                    self.localPreviewTouchInProgress = false
                    self.lastLocalPreviewTouchUptime = ProcessInfo.processInfo.systemUptime
                }
            }
            guard !self.sessions.values.contains(where: { $0.displayProbe.blocksTouches }) else {
                self.recordLocalTouchRoute(source, "display-probe-blocked")
                return
            }
            let report = self.touchSlots.update(source: source, points: points)
            guard !report.isEmpty else {
                if hadContacts { self.recordLocalTouchRoute(source, "no-slot-report") }
                return
            }
            let contacts = report.map { entry in
                CarPlayInfo.TouchContact(slot: entry.slot,
                    x: UInt16(clamping: Int((min(max(entry.x, 0), 1) * Double(max(size.width - 1, 0))).rounded())),
                    y: UInt16(clamping: Int((min(max(entry.y, 0), 1) * Double(max(size.height - 1, 0))).rounded())),
                    down: entry.down)
            }
            // Preserve the exact contact report and original media selection.
            // Submitted means local event-channel send accepted, not peer acknowledgement.
            if let media = self.activeMedia {
                let sent = media.touch(contacts)
                self.recordLocalTouchRoute(source, sent ? (hadContacts ? "nonempty-input-report-submitted" : "empty-input-report-submitted") : "event-send-rejected")
            } else {
                self.recordLocalTouchRoute(source, "missing-active-media")
            }
        }
    }
    func press(_ control: CarPlayControl) {
        queue.async { [weak self] in
            guard let self, let media = self.activeMedia else { self?.log(CWL("CarPlay 尚未连接，无法发送「{1}」", [String(describing: control.title)])); return }
            let knobUp = CarPlayInfo.knobReport()
            switch control {
            case .home: media.pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(home: true), release: knobUp)
            case .back: media.pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(back: true), release: knobUp)
            case .select: media.pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(select: true), release: knobUp)
            case .knobPrevious: media.pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(wheel: -1), release: knobUp)
            case .knobNext: media.pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(wheel: 1), release: knobUp)
            case .previous: media.pressHID(CarPlayInfo.HID.media, Data([CarPlayInfo.MediaKey.previous.rawValue]), release: Data([0]))
            case .playPause: media.pressHID(CarPlayInfo.HID.media, Data([CarPlayInfo.MediaKey.playPause.rawValue]), release: Data([0]))
            case .next: media.pressHID(CarPlayInfo.HID.media, Data([CarPlayInfo.MediaKey.next.rawValue]), release: Data([0]))
            case .siri: media.requestSiri()
            case .hookSwitch: media.pressHID(CarPlayInfo.HID.telephony, Data([CarPlayInfo.TelephonyKey.hookSwitch.rawValue]), release: Data([0]))
            }
        }
    }
    /// Day/night appearance for CarPlay. Remembered across sessions and sent once the event channel is up.
    func setNightMode(_ night: Bool) {
        queue.async { [weak self] in
            guard let self, self.nightMode != night else { return }
            self.nightMode = night
            self.sessions.values.forEach { $0.media?.setNightMode(night) }
        }
    }
    /// Thread-safe entry for decoders (local display, browser viewers) that need a fresh keyframe.
    func requestKeyFrame(reason: String) {
        queue.async { [weak self] in self?.requestKeyFrameOnQueue(reason: reason) }
    }
    private func requestKeyFrameOnQueue(reason: String) {
        let now = DispatchTime.now()
        if keyframeWantedSince == nil { keyframeWantedSince = now; keyframeAttempts = 0; keyframeReason = reason }
        // 250 ms throttle: several viewers recovering together share one request.
        if let last = keyframeLastSent, now.uptimeNanoseconds - last.uptimeNanoseconds < 250_000_000 { return }
        sendKeyFrameRequest()
    }
    private func sendKeyFrameRequest() {
        guard keyframeWantedSince != nil else { return }
        guard let media = sessions.values.first(where: { $0.media?.hasEventChannel == true })?.media else { return }
        keyframeAttempts += 1
        keyframeLastSent = .now()
        guard media.requestKeyFrame() else { return }
        if keyframeAttempts == 1 { log(CWL("已请求关键帧（{1}）", [String(describing: keyframeReason)])) }
        guard keyframeAttempts < 8 else {
            log(CWL("iPhone 未响应关键帧请求（已重试 {1} 次），等待自然关键帧", [String(describing: keyframeAttempts)]))
            keyframeWantedSince = nil; return
        }
        let run = generation
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.generation == run, self.keyframeWantedSince != nil else { return }
            self.sendKeyFrameRequest()
        }
    }
    private func keyframeArrived() {
        guard let since = keyframeWantedSince else { return }
        keyframeWantedSince = nil
        let ms = (DispatchTime.now().uptimeNanoseconds - since.uptimeNanoseconds) / 1_000_000
        log(CWL("关键帧已到达（{1} ms，{2} 次请求）", [String(describing: ms), String(describing: keyframeAttempts)]))
    }
    private static func containsRandomAccess(_ accessUnit: Data, codec: VideoCodec) -> Bool {
        AnnexB.containsRandomAccess(in: accessUnit, codec: codec)
    }
    private func stopOnQueue(preserveCarLife: Bool = false) {
        videoArrivalLock.lock(); videoArrivalUptime = nil; videoArrivalLock.unlock()
        DispatchQueue.main.async { [weak self] in self?.discoveryService?.stop(); self?.discoveryService = nil }
        generationLock.lock(); generation = UUID(); generationLock.unlock()
        listener?.cancel(); listener = nil
        browserGeometryStartupTimeout?.cancel(); browserGeometryStartupTimeout = nil
        browserGeometryStartupPending = false; browserGeometryWaitingForFullscreenLogged = false
        browserRegionRecommendation = nil; browserRegionViewer = nil
        videoOutput.stop()
        if !preserveCarLife { carLife.stop() }
        zeeho.stop()
        zeeho62.stop()
        ninebot.stop()
        cfmoto5.stop()
        cfmoto62.stop()
        tailing.stop()
        carLink.stop()
        #if DEBUG
        diagnosticStarted = ProcessInfo.processInfo.systemUptime
        diagnosticCPU = TailingPerformanceDiagnostics.cpuTime()
        diagnosticFrames = 0; diagnosticBytes = 0; diagnosticPreviousArrival = nil
        diagnosticGap = 0; diagnosticWork = 0; diagnosticMainDelay = 0; diagnosticMainWork = 0
        #endif
        localSkipping = false; keyframeWantedSince = nil; keyframeLastSent = nil; keyframeAttempts = 0
        touchSlots.reset()
        localTouchRouteEvidence.removeAll()
        startupTouchBoundary = StartupTouchBoundary(); startupTouchView = nil
        lastLocalPreviewTouchUptime = nil
        localPreviewTouchInProgress = false
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        sessions.values.forEach { $0.retire(); $0.media?.stop() }; sessions.removeAll()
    }
    private final class SessionState {
        private let lifecycleLock = NSLock()
        private var retired = false
        var isActive: Bool {
            lifecycleLock.lock(); defer { lifecycleLock.unlock() }
            return !retired
        }
        func retire() {
            lifecycleLock.lock(); retired = true; lifecycleLock.unlock()
        }
        var parser = RTSPParser()
        var authenticated = false
        var declaredDisplayAreaCount = 1
        var verifiedDisplayDeclaration = false
        var displayProbe = DerPlayDisplayProbe()
        var setup: PairSetup?
        var verify: PairVerify?
        var cipher: ControlCipher?
        var media: CarPlayMediaSession?
        var peerAddress = ""
        init(credentials: AirPlayCredentials?) {
            if let credentials {
                setup = PairSetup(identifier: credentials.identifier, signingKey: credentials.signingKey) {
                    try credentials.saveController($0, key: $1)
                }
                verify = PairVerify(identifier: credentials.identifier, signingKey: credentials.signingKey) {
                    try? credentials.controller($0)
                }
            }
        }
    }
    // All callers run on the receiver queue. Remove ownership before cancellation
    // so a delayed state callback cannot retire a different connection.
    private func retireControlConnection(_ connection: NWConnection, id: UUID) {
        guard connections[id] === connection else { return }
        connections.removeValue(forKey: id)
        sessions[id]?.retire()
        if let media = sessions.removeValue(forKey: id)?.media {
            videoOutput.endBrowserAudioRouteSession(media.browserAudioRouteID)
            media.stop()
        }
        connection.cancel()
        let retiredGeneration = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrentGeneration(retiredGeneration) else { return }
            self.onControlRetired?()
        }
    }

    private func receive(_ connection: NWConnection, id: UUID, state: SessionState,
                         configuration: ReceiverConfiguration, identity: AccessoryIdentity) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32768) { [weak self] data, _, complete, error in
            guard let self, self.connections[id] === connection else { return }
            do {
                if let data, !data.isEmpty {
                    var input = data
                    while true {
                        let plaintext = try state.cipher?.receive(input) ?? input
                        guard let request = try state.parser.append(plaintext, maximumRequests: 1).first else { break }
                        self.log(CWL("{1} {2} [{3} 字节]", [String(describing: request.method), String(describing: request.target.prefix(100)), String(describing: request.body.count)]))
                        let response = try self.respond(request, state: state, configuration: configuration, identity: identity)
                        let encoded = response.encoded(for: request)
                        let wire = try state.cipher?.encrypt(encoded) ?? encoded
                        connection.send(content: wire, completion: .contentProcessed { [weak self] error in
                            if let error { self?.log(CWL("控制通道写入失败：{1}", [String(describing: error.localizedDescription)])); connection.cancel() }
                        })
                        input = Data()
                        if state.cipher == nil, let keys = state.verify?.keys {
                            // M4 is plaintext. Only subsequent bytes use the negotiated record keys.
                            state.cipher = ControlCipher(readKey: keys.read, writeKey: keys.write)
                            input = state.parser.takeBufferedData()
                            self.log(CWL("Pair-Verify 已通过，已启用加密控制"))
                        }
                    }
                }
                if complete || error != nil { self.retireControlConnection(connection, id: id) }
                else { self.receive(connection, id: id, state: state, configuration: configuration, identity: identity) }
            } catch {
                self.log(CWL("控制连接被拒绝：{1}", [String(describing: error)])); self.retireControlConnection(connection, id: id)
            }
        }
    }
    private func respond(_ request: RTSPRequest, state: SessionState, configuration: ReceiverConfiguration,
                         identity: AccessoryIdentity) throws -> RTSPResponse {
        switch (request.method, request.target.components(separatedBy: "?")[0]) {
        case ("OPTIONS", _): return RTSPResponse()
        case ("SETUP", _):
            guard state.cipher != nil, state.authenticated, let secret = state.verify?.mediaSecret else {
                throw ProtocolError.malformed(CWL("在配件会话通过验证前收到 SETUP"))
            }
            if state.media == nil {
                let media = CarPlayMediaSession(queue: queue, secret: secret, peerAddress: state.peerAddress,
                                                audioEnabled: configuration.audioEnabled, hevc: configuration.videoCodec == .h265,
                                                mayLoopBackLocally: configuration.mayLoopBackLocally,
                                                browserDisplayDiagnostics: configuration.browserOnlyOutput,
                                                advertisedDisplayAreaCount: state.declaredDisplayAreaCount)
                media.onLog = { [weak self] in self?.log($0) }
                if configuration.browserAudio {
                    let routeID = media.browserAudioRouteID
                    videoOutput.beginBrowserAudioRouteSession(routeID)
                    media.browserAudioRoute.onChange = { [weak self] destination in
                        self?.videoOutput.setBrowserAudioRoute(routeID, enabled: destination == .browser)
                    }
                    media.onBrowserAudio = { [weak self] stream, buffer, stamp in
                        self?.videoOutput.appendAudio(buffer, stream: stream, stamp: stamp, routeID: routeID)
                    }
                }
                if let nightMode { media.setNightMode(nightMode) }
                let probeProfile = configuration.dynamicDisplayProfile
                media.onVideo = { [weak self] data, codec in
                    guard let self else { return }
                    self.recordVideoArrival()
                    #if DEBUG
                    let diagnosticArrival = ProcessInfo.processInfo.systemUptime
                    defer { self.recordPerformance(arrival: diagnosticArrival, bytes: data.count,
                        work: ProcessInfo.processInfo.systemUptime - diagnosticArrival) }
                    #endif
                    // Parse once on the receiver queue for the normal local path. Under
                    // backpressure or external-only output keep the allocation-free probe.
                    let prepared: Result<[Data], Error>? = self.localVideoEnabled && !self.localSkipping
                        && self.localDeliveryBudget.canAdmit(data.count)
                        ? Result { try AnnexB.units(in: data) } : nil
                    let keyframe: Bool
                    if let prepared {
                        keyframe = (try? prepared.get())?.contains { codec.isRandomAccess($0) } ?? false
                    } else {
                        keyframe = Self.containsRandomAccess(data, codec: codec)
                    }
                    if keyframe { self.keyframeArrived() }
                    self.videoOutput.append(data, codec: codec)
                    // A viewport report can precede the media connection. Revisit it once video is flowing.
                    if let profile = probeProfile, self.browserRegionRecommendation != nil {
                        self.tryBrowserDisplayProbe(profile: profile)
                    }
                    if configuration.zeehoAddress != nil {
                        if configuration.zeehoProfile == .zeeho62 { self.zeeho62.append(data, codec: codec, keyframe: keyframe) }
                        else { self.zeeho.append(data, codec: codec, keyframe: keyframe) }
                    }
                    if configuration.ninebotAddress != nil { self.ninebot.append(data, codec: codec, keyframe: keyframe) }
                    if let cfmoto = configuration.cfmotoProfile {
                        let output = cfmoto == .sixInch ? self.cfmoto62 : self.cfmoto5
                        output.append(data, codec: codec, keyframe: keyframe)
                    }
                    if configuration.tailingAddress != nil { self.tailing.append(data, codec: codec) }
                    if configuration.carLifeEnabled { self.carLife.append(data, codec: codec) }
                    if configuration.carLinkRelayAddress != nil { self.carLink.append(data, codec: codec) }
                    guard self.localVideoEnabled else { return }
                    // The hard admission ceiling includes keyframes. Do not let an
                    // all-IDR stream bypass backpressure while main is blocked.
                    let deliveryBytes = data.count
                    guard self.localDeliveryBudget.canAdmit(deliveryBytes) else {
                        self.localSkipping = true
                        self.requestKeyFrameOnQueue(reason: CWL("本机显示积压"))
                        return
                    }
                    if self.localSkipping {
                        guard self.localDeliveryBudget.canResume(deliveryBytes, keyframe: keyframe) else {
                            if keyframe { self.requestKeyFrameOnQueue(reason: CWL("本机显示积压")) }
                            return
                        }
                        self.localSkipping = false
                    }
                    // A keyframe admitted during backpressure may not have been parsed yet.
                    let localUnits = prepared ?? Result { try AnnexB.units(in: data) }
                    self.localDeliveryBudget.reserve(deliveryBytes)
                    let deliveryGeneration = self.generation
                    DispatchQueue.main.async { [weak self] in
                        #if DEBUG
                        let mainStarted = ProcessInfo.processInfo.systemUptime
                        #endif
                        if let self, self.isCurrentGeneration(deliveryGeneration) {
                            self.onVideo?(localUnits, codec)
                        }
                        #if DEBUG
                        let mainElapsed = ProcessInfo.processInfo.systemUptime - mainStarted
                        #endif
                        self?.queue.async { [weak self] in
                            if let self {
                                self.localDeliveryBudget.complete(deliveryBytes)
                                #if DEBUG
                                self.diagnosticMainDelay = max(self.diagnosticMainDelay, mainStarted - diagnosticArrival)
                                self.diagnosticMainWork = max(self.diagnosticMainWork, mainElapsed)
                                #endif
                            }
                        }
                    }
                }
                state.media = media
            }
            do {
                return RTSPResponse(body: try state.media!.setup(request.body), contentType: "application/x-apple-binary-plist")
            } catch CarPlayMediaSession.SetupRejection.invalidMicrophone {
                // Authentication has already passed; only the media session can issue this narrow rejection.
                log("R185: audio renegotiation rejected; preserving committed media and control channel")
                return RTSPResponse(status: 400, reason: "Bad Request")
            }
        case ("RECORD", _):
            guard state.media != nil else { throw ProtocolError.malformed(CWL("在 SETUP 前收到 RECORD")) }
            state.media?.noteRecord()
            log(CWL("已接受 CarPlay RECORD，正在等待视频"))
            return RTSPResponse()
        case ("POST", "/pair-setup"):
            guard state.cipher == nil, let setup = state.setup else { throw ProtocolError.malformed(CWL("pair-setup 不可用")) }
            let fields = try TLV8.decode(request.body)
            log(CWL("Pair-Setup 状态 {1}，方法 {2}", [String(describing: fields[6]?.first ?? 0), String(describing: fields[0]?.first.map(String.init) ?? CWL("缺失"))]))
            if fields[6]?.first == 3 {
                log("SRP M3 字段长度：public=\(fields[3]?.count ?? 0), proof=\(fields[4]?.count ?? 0)（仅长度）")
            }
            let body = try setup.handle(request.body)
            if setup.complete { log(CWL("Pair-Setup 已完成，已保存通过验证的控制端")) }
            return RTSPResponse(body: body, contentType: "application/pairing+tlv8")
        case ("POST", "/pair-verify"):
            guard state.cipher == nil, let verify = state.verify else { throw ProtocolError.malformed(CWL("pair-verify 不可用")) }
            return RTSPResponse(body: try verify.handle(request.body), contentType: "application/pairing+tlv8")
        case ("GET", "/info"), ("POST", "/info"):
            let info = CarPlayInfo.build(configuration)
            let body = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
            let audioFormats = info["audioFormats"] as? [[String: Any]] ?? []
            let audioLatencies = info["audioLatencies"] as? [[String: Any]] ?? []
            log("R167: /info audioEnabled=\(configuration.audioEnabled), browserSink=\(configuration.browserAudio), formats=\(audioFormats.count), latencies=\(audioLatencies.count)")
            let displays = info["displays"] as? [[String: Any]]
            let count = (displays?.first?["viewAreas"] as? [[String: Any]])?.count ?? 1
            log("R392 /info serialized geometry: " + CarPlayGeometryWire.declarationEvidence(body) + "; peer presentation unverified")
            if let profile = configuration.dynamicDisplayProfile {
                state.verifiedDisplayDeclaration = profile.matchesDeclaration(body)
                log("DerPlay experimental: serialized display declaration verified=\(state.verifiedDisplayDeclaration); peer presentation unverified")
            } else {
                state.verifiedDisplayDeclaration = false
            }

            if state.declaredDisplayAreaCount != count {
                state.declaredDisplayAreaCount = count
                if count > 1 {
                    log("DerPlay experimental View Areas declared: \(count); experimental one-shot probe available")
                }
            }
            // SETUP may already have created media with the conservative single-area default.
            state.media?.noteAdvertisedDisplayAreas(count)
            return RTSPResponse(body: body, contentType: "application/x-apple-binary-plist")
        case ("POST", "/auth-setup"):
            let body = try MFiSAP.respond(to: request.body, identity: identity)
            state.authenticated = true
            log(CWL("已生成 MFiSAP 响应，正在等待 iPhone 接受"))
            return RTSPResponse(body: body)
        case ("POST", "/feedback"):
            if let feedback = try state.media?.feedback() {
                return RTSPResponse(body: feedback, contentType: "application/x-apple-binary-plist")
            }
            return RTSPResponse()
        case ("POST", "/command"):
            guard state.cipher != nil else { throw ProtocolError.malformed(CWL("验证完成前收到 command")) }
            if let command = try PropertyListSerialization.propertyList(from: request.body, format: nil) as? [String: Any] {
                let type = command["type"] as? String ?? CWL("未知")
                log(CWL("CarPlay 命令：{1}；字段：{2}", [String(describing: type), String(describing: command.keys.sorted().joined(separator: ", "))]))
                let url = (command["params"] as? [String: Any])?["url"] as? String
                switch CarPlayVehicleButtonPolicy.classify(commandType: type, url: url) {
                case .vehicleButton:
                    // A physical vehicle-head-unit click arrives as requestUI too. It must
                    // never resize the iPhone preview. Bind only a requestUI that follows a
                    // recent local-preview touch, and only from the sole active media session.
                    let now = ProcessInfo.processInfo.systemUptime
                    let pairedLocalTap = CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(
                        lastTouchUptime: lastLocalPreviewTouchUptime, now: now)
                    lastLocalPreviewTouchUptime = nil // one request per local tap
                    let activeMediaSessions = sessions.values.filter { $0.media != nil }
                    guard pairedLocalTap, activeMediaSessions.count == 1,
                          activeMediaSessions.first === state else {
                        log("R257: remote/unpaired OEM requestUI ignored; iPhone preview unchanged")
                        return RTSPResponse()
                    }
                    let expectedGeneration = generation
                    log("R257: locally paired OEM vehicle-button requestUI accepted")
                    DispatchQueue.main.async { [weak self, weak state] in
                        guard let self, let state, state.isActive,
                              self.isCurrentGeneration(expectedGeneration) else { return }
                        self.onCarUIRequested?()
                    }
                case .parkedVideoPlayback:
                    log("R252: parked-video requestUI ignored")
                case .unrelated:
                    break
                }
                if type == "modesChanged", let params = command["params"] as? [String: Any] {
                    for resource in params["resources"] as? [[String: Any]] ?? [] {
                        let fields = ["resourceID", "entity", "permanentEntity"].compactMap { key -> String? in
                            guard let value = resource[key] as? NSNumber else { return nil }
                            return "\(key)=\(value)"
                        }
                        log(CWL("CarPlay 资源：{1}", [String(describing: fields.joined(separator: ", "))]))
                    }
                }

            }
            return RTSPResponse()
        case ("TEARDOWN", _):
            // Log only protocol structure, never arbitrary values or credentials.
            if let values = try? PropertyListSerialization.propertyList(from: request.body, format: nil) as? [String: Any] {
                let types = (values["streams"] as? [[String: Any]])?.compactMap { ($0["type"] as? NSNumber)?.intValue }
                log("CarPlay TEARDOWN details: keys=\(values.keys.sorted().joined(separator: ",")); streams=\(types.map { String(describing: $0) } ?? "absent (entire media session)")")
            } else {
                log("CarPlay TEARDOWN details: no property-list dictionary; bytes=\(request.body.count)")
            }
            if try state.media?.teardown(request.body) == true {
                if let media = state.media { videoOutput.endBrowserAudioRouteSession(media.browserAudioRouteID) }
                state.media = nil
                log("CarPlay TEARDOWN: all media stopped; control connection may remain open")
            }
            return RTSPResponse()
        default:
            log(CWL("尚未实现：{1} {2}；未占用会话", [String(describing: request.method), String(describing: request.target.prefix(80))]))
            return RTSPResponse(status: 501, reason: "Not Implemented")
        }
    }
    private func log(_ message: String) { DispatchQueue.main.async { [weak self] in self?.onLog?(message) } }
}

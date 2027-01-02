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
#if canImport(DerPlayEasyConnCore)
import DerPlayEasyConnCore

/// Generic HID readiness, owned by the bridge condition lock. A successful
/// write for an old canvas cannot admit a gesture on the new canvas.
private struct EasyConnDirectTouchGate {
    private var firstSequence: UInt64 = 1
    private var ready = false

    mutating func retire(nextSequence: UInt64) {
        firstSequence = nextSequence
        ready = false
    }

    mutating func didWrite(sequence: UInt64, started: Bool, hasCanvas: Bool) {
        if started, hasCanvas, sequence >= firstSequence { ready = true }
    }

    func allowsInput(started: Bool, hasFailure: Bool) -> Bool {
        started && !hasFailure && ready
    }
}

/// Runs the OpenCfMoto session engine found in the 1.0.86 source lineage.
/// The existing output/encoder calls remain synchronous; socket handlers and pull queues are the real engine.
final class EasyConnPxcBridge: VideoFrameWriteObserver, ProjectionGeometryPort, @unchecked Sendable {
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
    private var frames = FrameQueue(capacity: 6)
    private let transportDiagnostics = ProjectionVideoDiagnostics()
    private let outputPictures = OutputPictureTelemetry()
    private var observedPictureFormat: OutputPictureSnapshot.Format?
    private var inFlightPicture: (sequence: UInt64, format: OutputPictureSnapshot.Format)?
    func outputPictureSnapshot() -> OutputPictureSnapshot? {
        condition.withLock { !closed && failure == nil && started ? outputPictures.snapshot() : nil }
    }
    private var nextVideoSequence: UInt64 = 1
    private var firstVideoSequence: UInt64 = 1
    private var reportedVideoOverflows = 0
    private var reportedMissedPulls = 0
    private struct QueuedAt {
        var sequence: UInt64 = 0
        var time: TimeInterval = 0
        var format: OutputPictureSnapshot.Format? = nil
    }
    private var queueTimes = Array(repeating: QueuedAt(), count: 16)
    private let startupPictureProvider: (@Sendable (Int, Int) -> Data?)?
    private let startupPictureQueue = DispatchQueue(label: "DerPlay.easyconn.startup-picture", qos: .userInitiated)
    private let localIP: String
    private let targetIP: String
    private let ssid: String?
    private let phone: TailingPhoneInfo
    private let automaticProfile: Bool
    private let usesAdvancedEasyConnProfile: Bool
    private let remembersGenericCanvas: Bool
    private var invalidTouchReported = false
    private let rawGenericCanvas: Bool
    private let nativeCanvasSelection: (@Sendable (ProjectionVideoFormat) -> ProjectionVideoFormat)?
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
    private var requestedH264: Bool?
    private let reportsH264Request: Bool
    private var failure: Error?
    private var canvas: VideoCanvas?
    // Only the post-reply .canvas event proves that REQ 16 was accepted.
    private var acknowledgedCanvas: VideoCanvas?
    private var started = false
    private var mediaRevision = 0
    // One request per actual closed gate, not per empty pull or dropped P-frame.
    private var directKeyframeRequested = false
    // Arrival of an IDR is not consumer progress. After one recovery, require
    // a new real 114 before requesting another IDR for the same stalled relay.
    private var directPullSequence: UInt64 = 0
    private var directRecoveryPull: UInt64?
    private var directVideoWritten = false
    // Separate from transport readiness: only a picture submitted after the
    // current acknowledged canvas can admit new generic HID contacts.
    private var directTouchGate = EasyConnDirectTouchGate()
    private var requests: [UUID] = []
    private var startupPicture: EncodedFrame?
    private var startupPictureSize: ProjectionCanvas?
    private var startupPictureDeadline: TimeInterval?
    private var servedStartupPicture = false
    private var servedLivePicture = false
    private var sent = 0
    private var stateText = "未启动"

    init(localIP: String, targetIP: String, ssid: String? = nil, phone: TailingPhoneInfo, automaticProfile: Bool = false,
         legacyCaptureCanvas: ProjectionCanvas? = nil,
         usesAdvancedEasyConnProfile: Bool = false, remembersGenericCanvas: Bool = true, rawGenericCanvas: Bool = false,
         nativeCanvasSelection: (@Sendable (ProjectionVideoFormat) -> ProjectionVideoFormat)? = nil,
         reportsH264Request: Bool = false,
         linkOptions: LinkOptions = LinkOptions(), allowLoopbackForTesting: Bool = false,
         startupPicture: (@Sendable (Int, Int) -> Data?)? = nil,
         onTouches: (([EasyConnNormalizedTouch], VideoCanvas) -> Void)? = nil,
         onSteering: ((PxcSteeringAction) -> Void)? = nil,
         log: @escaping (String) -> Void) {
        self.reportsH264Request = reportsH264Request
        self.localIP = localIP; self.targetIP = targetIP; self.ssid = ssid
        self.phone = phone; self.automaticProfile = automaticProfile
        self.legacyCaptureCanvas = automaticProfile ? nil : legacyCaptureCanvas
        self.usesAdvancedEasyConnProfile = usesAdvancedEasyConnProfile
        self.remembersGenericCanvas = remembersGenericCanvas
        self.rawGenericCanvas = rawGenericCanvas
        self.nativeCanvasSelection = nativeCanvasSelection
        self.linkOptions = linkOptions; self.allowLoopbackForTesting = allowLoopbackForTesting
        self.startupPictureProvider = startupPicture
        self.onTouches = onTouches; self.onSteering = onSteering; self.log = log
    }

    var mediaSize: ProjectionVideoFormat {
        condition.lock(); defer { condition.unlock() }
        let size = canvas ?? .defaultLandscape
        return .init(width: size.width, height: size.height, fps: max(1, min(60, size.requestedFps ?? 30)))
    }

    var negotiatedVideoFormat: ProjectionVideoFormat? {
        condition.lock(); defer { condition.unlock() }
        guard !closed, let canvas = rawGenericCanvas ? acknowledgedCanvas : canvas else { return nil }
        return .init(width: canvas.width, height: canvas.height, fps: max(1, min(60, canvas.requestedFps ?? 30)))
    }
    // Capture the effective raster and the raw requested rate together under one lock.
    // The compatibility fallback format is not a peer capability report.
    var peerVideoReport: ProjectionVideoFormat? {
        condition.lock(); defer { condition.unlock() }
        guard !closed, let acknowledgedCanvas else { return nil }
        if nativeCanvasSelection != nil {
            // The RLY17 raster is our selection, not a fresh peer capability.
            // Preserve the original REQ16 evidence for startup/UI and SSID memory.
            guard let raster = EasyConnGenericCanvasMemory.captureRaster(requestedWidth: acknowledgedCanvas.requestedWidth,
                requestedHeight: acknowledgedCanvas.requestedHeight) else { return nil }
            return .init(width: raster.width, height: raster.height, fps: acknowledgedCanvas.requestedFps ?? 0)
        }
        return .init(width: acknowledgedCanvas.width, height: acknowledgedCanvas.height,
                     fps: acknowledgedCanvas.requestedFps ?? 0)
    }
    // A missing request is not the compatibility fallback FPS.
    var explicitlyRequestedFPS: Int? {
        condition.lock(); defer { condition.unlock() }
        guard !closed, let fps = (rawGenericCanvas ? acknowledgedCanvas : canvas)?.requestedFps, fps > 0 else { return nil }
        return fps
    }
    var negotiatedH264Request: Bool? {
        condition.lock(); defer { condition.unlock() }
        return closed ? nil : requestedH264
    }
    var negotiatedCanvas: ProjectionCanvas? { negotiatedVideoFormat?.canvas }

    var hasWrittenVideo: Bool {
        condition.lock(); defer { condition.unlock() }
        return !closed && servedLivePicture && sent > 0
    }

    static func profileOverride(automatic: Bool, advanced: Bool) -> BikeProfileID? {
        automatic ? nil : (advanced ? .nkAdvanced : .legacy)
    }

    var diagnosticState: String {
        condition.lock(); defer { condition.unlock() }
        return "OpenCfMoto PXC：状态=\(stateText)，画布=\(canvas.map { "\($0.width)×\($0.height)" } ?? "未收到")，开流=\(started)，待处理拉帧=\(requests.count)，提交队列=\(frames.pendingCount)，已写入TCP=\(sent)，关键帧门=\(frames.isGateClosed)，关闭=\(closed)"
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
            throw TailingError.protocolFailure("指定车机地址不在当前 Wi-Fi 子网")
        }
        let signer: any HuidSigner
        switch Self.processSigner {
        case .success(let cached): signer = cached
        case .failure(let error): throw TailingError.protocolFailure("OpenCfMoto RSA identity unavailable: \(error)")
        }
        let interfaces = InterfaceAddresses.current().filter { $0.ipv4 == localIP && $0.isUp && !$0.isLoopback }
        var options = linkOptions
        options.eventDrivenNavigationTail = rawGenericCanvas
        options.recoverStalledControlWrites = rawGenericCanvas
        // The existing exact generic-entry marker is true only for the two
        // automotive/general EasyConn relay routes, never named instruments.
        // Sparse native CarPlay output must not drive an instrument stall watchdog.
        if rawGenericCanvas {
            options.reconnectOnMissingStreamingFrames = false
            options.clampTouchesToCanvas = false // Reject malformed generic coordinates before HID; dedicated profiles unchanged.
            options.replyToEmptyVideoPull = true
            options.protectTelephonyLaneFromProgram = true
            log("亿连通用：114无新帧时采用AA-Bridge兼容零长度应答，非视频帧；Wi-Fi车机适用性待验证")
            log("亿连通用：原生视频无新帧不触发断线；保留首次开流和实际连接故障恢复")
        }
        if rawGenericCanvas, let select = nativeCanvasSelection {
            options.captureCanvas = { requested in
                let peer = EasyConnGenericCanvasMemory.captureRaster(requestedWidth: requested.requestedWidth,
                    requestedHeight: requested.requestedHeight)
                let selected = select(.init(width: peer?.width ?? 0, height: peer?.height ?? 0, fps: requested.requestedFps ?? 0))
                var result = requested
                result.width = selected.width; result.height = selected.height
                return result
            }
            log("亿连原生直通：RLY17 使用同一会话选定的 CarPlay 原生画布，保留 REQ16 原始报告")
        } else if rawGenericCanvas, options.captureCanvas == nil, legacyCaptureCanvas == nil {
            options.captureCanvas = { requested in
                guard let raster = EasyConnGenericCanvasMemory.captureRaster(requestedWidth: requested.requestedWidth,
                      requestedHeight: requested.requestedHeight) else { return requested }
                var result = requested
                result.width = raster.width; result.height = raster.height
                return result
            }
            log("亿连通用：有效原始偶数画布优先；非车机已验证能力")
        }
        if reportsH264Request {
            options.onCaptureH264Request = { [weak self] value in
                guard let self else { return }
                self.condition.lock(); defer { self.condition.unlock() }
                if !self.closed { self.requestedH264 = value }
            }
        }
        if automaticProfile {
            options.preferDiscoveredEndpoint = true
        }
        let address = localIP
        options.interfaceProvider = {
            let current = InterfaceAddresses.current().filter { $0.ipv4 == address && $0.isUp && !$0.isLoopback }
            return current.isEmpty
                ? [InterfaceAddress(name: "configured-wifi", ipv4: address, netmask: "255.255.255.0")]
                : current
        }
        options.wifiInterfaceName = interfaces.first?.name
        // The host owns the encoder; OpenCfMoto owns discovery and socket recovery.
        // In particular, do not forceNonTouch: the engine's native touch path is bridged below.
        let initialCanvas = Self.configureLegacyCapture(legacyCaptureCanvas, options: &options)
        let config = LinkConfiguration(profileOverride: Self.profileOverride(automatic: automaticProfile, advanced: usesAdvancedEasyConnProfile), learnedCanvas: initialCanvas,
            phone: PhoneIdentity(phoneUUID: Self.processPhoneUUID, phoneBrand: "Apple", phoneModel: phone.model),
            localHost: localIP, dashHost: targetIP.isEmpty ? nil : targetIP,
            maxReconnectAttempts: 20, framePullTimeout: 3)
        let network = LocalSubnetNetworkProvider(localIP: localIP, policy: policy,
                                                 allowLoopbackForTesting: allowLoopbackForTesting)
        #if canImport(Network)
        let discovery: DashDiscovery? = automaticProfile
            ? EasyConnDashDiscovery(localIP: localIP, expectedHost: targetIP.isEmpty ? nil : targetIP)
            : EasyConnBonjourDiscovery(localIP: localIP, expectedHost: targetIP)
        let gateway = EasyConnWiFiRoute.currentGateway()
        #else
        let discovery: DashDiscovery? = nil
        let gateway: String? = nil
        #endif
        let engine = EasyConnLink(configuration: config, network: network, frameSource: self,
                                  signer: signer, discovery: discovery, gateway: gateway, options: options)
        let sub = DerPlayEasyConnCore.Log.shared.subscribe { [weak self] line in
            self?.log("[EasyConn] " + LogRedactor.redact(line.formatted()))
        }
        condition.lock()
        guard !closed else { condition.unlock(); DerPlayEasyConnCore.Log.shared.unsubscribe(sub); throw TailingError.closed }
        subscription = sub; link = engine
        eventTask = Task { [weak self] in
            for await event in engine.events {
                guard !Task.isCancelled else { break }
                self?.handle(event)
            }
        }
        log("[EasyConn] 启动：本机=\(localIP)，网关=\(gateway ?? "子网推导")，车机=\(targetIP.isEmpty ? "自动发现" : targetIP)，Bonjour + 网关探测 + 同网段备用端口扫描，profile=\(Self.profileOverride(automatic: automaticProfile, advanced: usesAdvancedEasyConnProfile)?.rawValue ?? "auto")")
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
        var videoSummary: String?
        var touchUpdate: ([EasyConnNormalizedTouch], VideoCanvas)?
        switch event {
        case .state(let state):
            stateText = state.description
            if rawGenericCanvas, case .reconnecting = state {
                acknowledgedCanvas = nil; requestedH264 = nil; invalidTouchReported = false
                directTouchGate.retire(nextSequence: nextVideoSequence)
                touchState.reset()
                if let canvas { touchUpdate = ([], canvas) }
            }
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
                    log("[EasyConn] 临时网络错误，保留亿连会话并等待自动重连：\(error.description)")
                }
                if rawGenericCanvas { directTouchGate.retire(nextSequence: nextVideoSequence) }
                touchState.reset()
                if let canvas { touchUpdate = ([], canvas) }
            }
        case .canvas(let value):
            if rawGenericCanvas, acknowledgedCanvas != value {
                if touchState.count > 0, let canvas { touchUpdate = ([], canvas) }
                touchState.reset(); invalidTouchReported = false
                directTouchGate.retire(nextSequence: nextVideoSequence)
            }
            acknowledgedCanvas = value
            canvas = value
            learnedCanvas = value
        case .mediaStarted: started = true
        case .touch(let touch):
            guard let canvas = rawGenericCanvas ? acknowledgedCanvas : canvas else { condition.unlock(); return }
            // Ignore pre-picture DOWN as well as MOVE; do not let a rejected
            // gesture become a press when the first real frame is written.
            if rawGenericCanvas, !directTouchGate.allowsInput(started: started, hasFailure: failure != nil) {
                condition.unlock(); return
            }
            if rawGenericCanvas, !invalidTouchReported, touch.action != .up, !EasyConnTouchState.inside(touch, canvas: canvas) {
                invalidTouchReported = true
                let signedX = Int(Int16(bitPattern: UInt16(truncatingIfNeeded: touch.x)))
                let signedY = Int(Int16(bitPattern: UInt16(truncatingIfNeeded: touch.y)))
                message = "亿连触摸坐标越界：raw=\(touch.x),\(touch.y) signed16=\(signedX),\(signedY) REQ16=\(canvas.requestedWidth)x\(canvas.requestedHeight) RLY17=\(canvas.width)x\(canvas.height)；拒绝无效触点，车机坐标变换未验证"
            }
            if let points = touchState.update(touch, canvas: canvas, strictBounds: rawGenericCanvas) {
                touchUpdate = (points, canvas)
            }
        case .steering(let action):
            condition.unlock()
            onSteering?(action)
            return
        case .stats(let stats):
            sent = stats.framesSent
            let newMisses = stats.missedPulls >= reportedMissedPulls
                ? stats.missedPulls - reportedMissedPulls : stats.missedPulls
            transportDiagnostics.recordMissedPulls(newMisses)
            reportedMissedPulls = stats.missedPulls
            if let canvas {
                videoSummary = transportDiagnostics.report(mode: "EasyConn-PXC-TCP",
                    format: "H.264 \(canvas.width)x\(canvas.height) submittedToTransport",
                    now: ProcessInfo.processInfo.systemUptime)
            }
            message = "[OpenCfMoto PXC 发送统计] 已写入TCP=\(stats.framesSent)帧 / \(stats.bytesSent)字节，关键帧=\(stats.keyframesSent)，空拉帧=\(stats.missedPulls)；TCP写入不等于车机已显示"
        case .dashIdentified(let info):
            message = "[OpenCfMoto PXC 车机] \(info.huName)，channel=\(info.channel)，profile=\(info.profile.rawValue)"
        }
        condition.broadcast(); condition.unlock()
        if let learnedCanvas, remembersGenericCanvas {
            let width = rawGenericCanvas ? learnedCanvas.requestedWidth : learnedCanvas.width
            let height = rawGenericCanvas ? learnedCanvas.requestedHeight : learnedCanvas.height
            EasyConnGenericCanvasMemory.save(width: width, height: height, ssid: ssid, rawRequest: rawGenericCanvas)
            if rawGenericCanvas {
                EasyConnGenericCanvasMemory.saveEffectiveRaster(width: learnedCanvas.width, height: learnedCanvas.height,
                    requestedWidth: width, requestedHeight: height, ssid: ssid)
                EasyConnGenericCanvasMemory.saveRequestedFPS(learnedCanvas.requestedFps, ssid: ssid)
                log("PXC raster evidence: request=\(width)x\(height), negotiated=\(learnedCanvas.width)x\(learnedCanvas.height)")
            }
            log("[OpenCfMoto PXC 画布记忆] 已记住 \(width)×\(height)（Wi-Fi=\((ssid ?? "").isEmpty ? "默认" : "当前 SSID")）；下次启动将自动匹配 CarPlay 画布")
        }
        if let touchUpdate { onTouches?(touchUpdate.0, touchUpdate.1) }
        if let message { log(message) }
        if let videoSummary { log(videoSummary) }
    }

    func prepare(canvas next: VideoCanvas, parameters: EncoderParameters) {
        condition.lock()
        // PXC may negotiate portrait phone canvases as well as landscape dashboards.
        // Keep the shared per-edge + total-pixel safety budget, but do not apply the
        // landscape 2160-pixel height cap to portrait sessions (e.g. 1072×2336).
        if automaticProfile && !AutomotiveEasyConnAdapter.allowsOutput(width: next.width, height: next.height) {
            failure = TailingError.protocolFailure("亿连车机协商画布尺寸超出安全范围（单边 240–4096，总像素不超过 3840×2160）")
            condition.broadcast(); condition.unlock(); return
        }
        if let previous = canvas, previous.width != next.width || previous.height != next.height {
            failure = TailingError.protocolFailure("车机会话内修改画布，请重新开启输出")
        }
        canvas = next
        if !closed, failure == nil, let provider = startupPictureProvider,
           let size = ProjectionCanvas(width: next.width, height: next.height), startupPictureSize != size {
            startupPictureSize = size
            startupPicture = nil
            startupPictureQueue.async { [weak self] in
                guard let self, let data = provider(size.width, size.height) else { return }
                self.condition.withLock {
                    guard !self.closed, self.startupPictureSize == size else { return }
                    self.startupPicture = EncodedFrame(accessUnit: data, isKeyframe: true)
                }
            }
        }
        condition.broadcast(); condition.unlock()
    }

    private func resetMediaLocked() {
        mediaRevision &+= 1
        directKeyframeRequested = false
        directPullSequence = 0
        directRecoveryPull = nil
        directVideoWritten = false
        directTouchGate.retire(nextSequence: nextVideoSequence)
        requests.removeAll()
        frames.close()
        frames = FrameQueue(capacity: 6)
        firstVideoSequence = nextVideoSequence
        reportedVideoOverflows = 0
        transportDiagnostics.reset()
        outputPictures.reset(); observedPictureFormat = nil; inFlightPicture = nil
        servedStartupPicture = false
        servedLivePicture = false
        startupPictureDeadline = nil
        sent = 0
    }

    func resynchronize() {
        condition.lock()
        if !closed { resetMediaLocked() }
        condition.broadcast()
        condition.unlock()
    }

    private func notePull() -> (id: UUID, queue: FrameQueue, revision: Int)? {
        condition.withLock {
            guard !closed, failure == nil else { return nil }
            let pull = UUID()
            requests.append(pull)
            if rawGenericCanvas { directPullSequence &+= 1 }
            transportDiagnostics.pullBacklog(requests.count, now: ProcessInfo.processInfo.systemUptime,
                genericQueuedFrames: rawGenericCanvas ? frames.pendingCount : nil)
            if startupPictureDeadline == nil {
                startupPictureDeadline = ProcessInfo.processInfo.systemUptime + 15
            }
            condition.broadcast()
            return (pull, frames, mediaRevision)
        }
    }

    func nextFrame(timeout: TimeInterval) async -> EncodedFrame? {
        guard let (pull, queue, revision) = notePull() else { return nil }
        defer { condition.withLock { requests.removeAll { $0 == pull } } }

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var remaining = timeout
        while remaining > 0 {
            let canWait = condition.withLock { !closed && failure == nil && mediaRevision == revision }
            guard canWait else { return nil }
            let waitingForLive = condition.withLock {
                startupPictureProvider != nil && !servedLivePicture &&
                    (startupPictureDeadline ?? 0) > ProcessInfo.processInfo.systemUptime
            }
            let interval = waitingForLive ? min(0.25, remaining) : remaining
            if let frame = await queue.next(timeout: interval, cancelResolvedTimeout: rawGenericCanvas) {
                let accepted = condition.withLock { () -> (valid: Bool, replacedStartup: Bool) in
                    guard !closed, failure == nil, mediaRevision == revision else { return (false, false) }
                    let entry = queueTimes[Int(frame.sequence % UInt64(queueTimes.count))]
                    if entry.sequence == frame.sequence, frame.sequence >= firstVideoSequence {
                        let age = ProcessInfo.processInfo.systemUptime - entry.time
                        transportDiagnostics.record(.queue, seconds: age)
                        // A stalled consumer must not receive an old GOP on recovery.
                        // Retire its dependent pictures as a group; the next real pull
                        // owns the normal IDR recovery. No timer or source-rate change.
                        if rawGenericCanvas && age > 0.5 {
                            transportDiagnostics.drop(.writeBacklog, count: queue.pendingCount + 1)
                            queue.resynchronize()
                            directKeyframeRequested = false
                            return (false, false)
                        }
                    }
                    if frame.sequence >= firstVideoSequence {
                        let format = entry.sequence == frame.sequence ? entry.format : nil
                        if let format { inFlightPicture = (frame.sequence, format) }
                    }
                    let replacedStartup = !servedLivePicture && servedStartupPicture
                    servedLivePicture = true
                    return (true, replacedStartup)
                }
                if accepted.replacedStartup { log("亿连首帧：已切换到实时 CarPlay 关键帧") }
                return accepted.valid ? frame : nil
            }
            let preview = condition.withLock { () -> (EncodedFrame, Bool)? in
                guard !closed, failure == nil, mediaRevision == revision, !servedLivePicture,
                      (startupPictureDeadline ?? 0) > ProcessInfo.processInfo.systemUptime,
                      let startupPicture else { return nil }
                let first = !servedStartupPicture
                servedStartupPicture = true
                return (startupPicture, first)
            }
            if let (picture, first) = preview {
                if first { log("亿连首帧：已用协商画布的等待画面应答首次拉帧") }
                return picture
            }
            remaining = deadline - ProcessInfo.processInfo.systemUptime
        }
        return nil
    }
    func mediaStopped() {
        condition.lock()
        started = false
        if !closed { resetMediaLocked() }
        touchState.reset()
        let touchCanvas = canvas
        condition.broadcast(); condition.unlock()
        if let touchCanvas { onTouches?([], touchCanvas) }
    }
    func waitForH264Request() throws {
        _ = try waitForMediaPull()
    }

    func waitForMediaPull() throws -> Int {
        condition.lock(); defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(10)
        while requests.isEmpty && !closed && failure == nil {
            // The automatic PXC engine keeps listening during its own reconnect. Stop and
            // terminal failures still wake this worker immediately.
            if automaticProfile { condition.wait() }
            else if !condition.wait(until: deadline) {
                throw TailingError.timeout("OpenCfMoto PXC 未收到车机114拉帧请求，阶段：\(stateText)")
            }
        }
        try checkLocked()
        requests.removeFirst()
        return mediaRevision
    }
    @discardableResult
    func sendH264(_ data: Data, keyframe: Bool, revision: Int? = nil) throws -> Bool {
        condition.lock(); defer { condition.unlock() }
        return try sendH264Locked(data, keyframe: keyframe, revision: revision)
    }

    private func sendH264Locked(_ data: Data, keyframe: Bool, revision: Int?, maximumBytes: Int? = nil) throws -> Bool {
        try checkLocked()
        guard revision == nil || revision == mediaRevision else {
            transportDiagnostics.drop(.retiredFrame); return false
        }
        guard data.count > 4, data.count <= 8 * 1024 * 1024, data.prefix(4) == Data([0,0,0,1]) else {
            throw TailingError.protocolFailure("EasyConn H.264 Annex B 无效")
        }
        guard !frames.isGateClosed || keyframe else {
            transportDiagnostics.drop(.waitingForKeyframe); return false
        }
        let now = ProcessInfo.processInfo.systemUptime
        let sequence = nextVideoSequence
        nextVideoSequence &+= 1
        if keyframe {
            let size = H264SPS.parse(accessUnit: data)
            observedPictureFormat = .init(codec: "H.264", width: size?.width, height: size?.height)
        }
        queueTimes[Int(sequence % UInt64(queueTimes.count))] = QueuedAt(sequence: sequence, time: now,
            format: observedPictureFormat ?? .init(codec: "H.264", width: nil, height: nil))
        transportDiagnostics.ingress(bytes: data.count, at: now)
        let overflowDrops = frames.push(EncodedFrame(accessUnit: data, isKeyframe: keyframe, sequence: sequence), maximumBytes: maximumBytes)
        let overflows = frames.overflowCount
        if overflows > reportedVideoOverflows {
            transportDiagnostics.drop(.writeBacklog, count: overflowDrops)
            reportedVideoOverflows = overflows
        }
        if rawGenericCanvas {
            let pending = frames.pendingPayload
            transportDiagnostics.backlog(frames: pending.frames, bytes: pending.bytes)
        } else {
            transportDiagnostics.backlog(frames: frames.pendingCount)
        }
        // The queue can reject the incoming P-frame on overflow and close its GOP gate.
        // Tell the existing sender to request native recovery rather than claim submission.
        return !rawGenericCanvas || !frames.isGateClosed
    }

    /// Actual write completion, not submission or a possibly delayed stats event.
    var hasWrittenDirectVideo: Bool {
        condition.withLock { rawGenericCanvas && !closed && failure == nil && started && directVideoWritten }
    }

    /// The native producer captures this token before dispatching an access unit.
    /// No frame from an old 112/media lifetime may enter the new queue.
    var directNativeRevision: Int? {
        condition.withLock {
            rawGenericCanvas && !closed && failure == nil && started && acknowledgedCanvas != nil ? mediaRevision : nil
        }
    }

    private func directRevisionIsCurrentLocked(_ revision: Int) -> Bool {
        rawGenericCanvas && !closed && failure == nil && started && acknowledgedCanvas != nil && revision == mediaRevision
    }

    private func claimDirectKeyframeLocked() -> Bool {
        guard frames.isGateClosed, !directKeyframeRequested,
              directRecoveryPull != directPullSequence else { return false }
        directRecoveryPull = directPullSequence
        directKeyframeRequested = true
        return true
    }

    func requestDirectKeyframeIfNeeded(revision: Int) -> Bool {
        condition.withLock {
            guard directRevisionIsCurrentLocked(revision) else { return false }
            return claimDirectKeyframeLocked()
        }
    }

    func retireDirectVideoReferences(revision: Int) {
        condition.withLock {
            guard directRevisionIsCurrentLocked(revision) else { return }
            // Parameter changes invalidate queued dependencies; a new IDR must
            // start the new group. No connection restart or synthetic picture.
            if !frames.isGateClosed { directKeyframeRequested = false }
            frames.resynchronize()
        }
    }

    func offerDirectH264(_ data: Data, keyframe: Bool, revision: Int) -> (accepted: Bool, requestKeyframe: Bool) {
        condition.withLock {
            guard directRevisionIsCurrentLocked(revision) else {
                transportDiagnostics.drop(.retiredFrame)
                return (false, false)
            }
            // Even an inadmissible source IDR completes the native recovery.
            // Re-arm only for a subsequent pull, not for this same demand.
            if keyframe { directKeyframeRequested = false }
            // Preserve the old upper FIFO's aggregate 8 MiB bound in the only
            // retained queue, without enlarging the six-frame send queue.
            let limit = 8 * 1024 * 1024
            guard data.count <= limit else {
                if !frames.isGateClosed { directKeyframeRequested = false }
                frames.resynchronize()
                transportDiagnostics.drop(.writeBacklog)
                return (false, frames.hasWaitingConsumer && claimDirectKeyframeLocked())
            }
            let accepted = (try? sendH264Locked(data, keyframe: keyframe, revision: revision, maximumBytes: limit)) == true
            if accepted {
                directKeyframeRequested = false
                return (true, false)
            }
            // A completed pull is not new demand. Let the worker handle the next pull,
            // or recover here only when a consumer is actually waiting for a picture.
            return (false, frames.hasWaitingConsumer && claimDirectKeyframeLocked())
        }
    }

    func didWriteVideoFrame(sequence: UInt64, payloadBytes: Int, elapsed: TimeInterval, succeeded: Bool) {
        condition.withLock {
            // Sequence 0 is the optional locally generated startup picture.
            guard !closed, sequence >= firstVideoSequence, sequence < nextVideoSequence else { return }
            if succeeded {
                if rawGenericCanvas {
                    directVideoWritten = true
                    directTouchGate.didWrite(sequence: sequence, started: started, hasCanvas: acknowledgedCanvas != nil)
                }
                transportDiagnostics.written(bytes: payloadBytes, seconds: elapsed,
                    genericCompletionAt: rawGenericCanvas ? ProcessInfo.processInfo.systemUptime : nil)
                let entry = queueTimes[Int(sequence % UInt64(queueTimes.count))]
                // A retired/overwritten metadata slot cannot prove the transmitted format.
                if let inFlightPicture, inFlightPicture.sequence == sequence { outputPictures.record(inFlightPicture.format) }
                else if entry.sequence == sequence, let format = entry.format { outputPictures.record(format) }
            } else {
                transportDiagnostics.drop(.writeFailed)
            }
        }
    }
    func confirmedWiFiAudioChannels() -> [Int: Int] {
        condition.lock()
        let current = closed ? nil : link
        condition.unlock()
        let channels = current?.confirmedWiFiAudioChannels() ?? [:]
        condition.lock(); defer { condition.unlock() }
        return !closed && link === current ? channels : [:]
    }

    func retireInvalidWiFiAudio() {
        condition.lock(); let current = closed ? nil : link; condition.unlock()
        current?.retireInvalidWiFiAudio()
    }

    func offerWiFiAudio(_ pcm: Data?, sampleRate: Int, channels: Int, source: UUID, navigation: Bool = false,
                        telephony: Bool = false, isCurrent: @escaping @Sendable () -> Bool) {
        condition.lock()
        let current = closed ? nil : link
        condition.unlock()
        current?.offerWiFiAudio(pcm, sampleRate: sampleRate, channels: channels, source: source,
                                navigation: navigation, telephony: telephony, isCurrent: isCurrent)
    }

    var reportedCarMicrophoneAdmission: Bool? {
        condition.lock(); let current = closed ? nil : link; condition.unlock()
        let reported = current?.reportedCarMicrophoneAdmission
        condition.lock(); defer { condition.unlock() }
        return !closed && link === current ? reported : nil
    }

    var carMicrophoneAdmitted: Bool {
        condition.lock(); let current = closed ? nil : link; condition.unlock()
        let admitted = current?.carMicrophoneAdmitted == true
        condition.lock(); defer { condition.unlock() }
        return !closed && link === current && admitted
    }

    func startCarRecording(rate: Int, receive: @escaping (Data) -> Void,
                           unavailable: @escaping () -> Void) -> (() -> Void)? {
        condition.lock()
        let current = closed ? nil : link
        condition.unlock()
        return current?.startCarRecording(rate: rate, receive: receive, unavailable: unavailable)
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
        outputPictures.reset()
        requests.removeAll()
        frames.close()
        startupPicture = nil
        let engine = link; link = nil
        let task = eventTask; eventTask = nil
        let sub = subscription; subscription = nil
        touchState.reset()
        let touchCanvas = canvas
        condition.broadcast(); condition.unlock()
        if let touchCanvas { onTouches?([], touchCanvas) }
        engine?.stop(); task?.cancel()
        if let sub { DerPlayEasyConnCore.Log.shared.unsubscribe(sub) }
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

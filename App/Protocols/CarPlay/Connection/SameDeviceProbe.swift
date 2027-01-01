import Foundation
import DerPlayCore
import DerPlayIntegrationContracts

/// Main-queue session for the direct accessory transport.
final class SameDeviceProbe {
    private let transport = DirectAccessoryTransport()
    private var parser = IAP2Parser()
    private var generation = UUID()
    private var active = false
    private var linked = false
    private var authenticated = false
    private var identified = false
    private var sequence: UInt8 = 0x10
    private var acknowledgement: UInt8 = 0
    private var lastPayloadSequence: UInt8?
    private var session: UInt8 = 1
    private var identity: AccessoryIdentity?
    private var configuration: ReceiverConfiguration?
    private var messageBytes = Data()
    private var requested = false
    private var startupProgress = ProjectionStartupProgress()
    private var controlVerified: Bool { startupProgress.controlVerified }
    private var receivedVideo: Bool { startupProgress.receivedVideo }
    private var expectsLocalControl = true
    private var evidenceControlAvailable = false
    private var mediaEvidence = CarPlayMediaEvidence()
    private var artwork = IAP2ArtworkReceiver()
    private var artworkRequested = false
    private var artworkSubscribed = false
    private var artworkTimerToken = UUID()
    private var artworkSession: UInt8?
    private var publishedArtwork: Data?
    var onArtwork: ((Data?) -> Void)?
    var artworkDiagnostic: String {
        "iAP2 artwork: enabled=\(artworkRequested) negotiated=\(artworkSession != nil) subscribed=\(artworkSubscribed) updates=\(artwork.updates) completed=\(artwork.completed) rejected=\(artwork.rejected)"
    }
    private func publishArtwork() {
        guard publishedArtwork != artwork.artwork else { return }
        publishedArtwork = artwork.artwork
        onArtwork?(publishedArtwork)
    }
    private func sendArtworkReply(_ bytes: Data) {
        guard let id = artworkSession else { return }
        do {
            sequence &+= 1
            try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement,
                                          session: id, payload: bytes).encoded())
        } catch { onLog?("iAP2 artwork reply failed") }
    }
    private func subscribeArtwork() {
        guard artworkRequested, artworkSession != nil, authenticated, identified, controlVerified,
              expectsLocalControl, !artworkSubscribed else { return }
        do {
            try send(IAP2ArtworkReceiver.subscription())
            artworkSubscribed = true
            onLog?(artworkDiagnostic)
            artworkTimerToken = UUID()
            scheduleArtworkExpiry(artworkTimerToken)
        } catch { onLog?("iAP2 artwork subscription failed") }
    }
    private func scheduleArtworkExpiry(_ run: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.artworkTimerToken == run, self.artworkSubscribed else { return }
            let rejected = self.artwork.rejected
            if let reply = self.artwork.expire(now: ProcessInfo.processInfo.systemUptime) { self.sendArtworkReply(reply) }
            self.publishArtwork()
            if rejected != self.artwork.rejected { self.onLog?(self.artworkDiagnostic) }
            self.scheduleArtworkExpiry(run)
        }
    }

    // Explicit opt-in, bounded observation; no protocol requests are sent.
    @discardableResult
    func beginMediaEvidence() -> Bool {
        guard active, authenticated, identified, controlVerified, expectsLocalControl else { return false }
        guard evidenceControlAvailable, !mediaEvidence.enabled else { return false }
        mediaEvidence.start()
        guard let token = mediaEvidence.captureID else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            self?.mediaEvidence.freeze(token)
        }
        return true
    }
    func freezeMediaEvidence() -> String? {
        guard active, authenticated, identified, controlVerified, expectsLocalControl,
              evidenceControlAvailable, let token = mediaEvidence.captureID else { return nil }
        mediaEvidence.freeze(token)
        return mediaEvidence.report()
    }
    func endMediaEvidence() { mediaEvidence.reset() }
    func didRetireControl() {
        evidenceControlAvailable = false
        mediaEvidence.reset()
        if artworkSubscribed { try? send(IAP2Message(id: 0x5002)) }
        artworkSubscribed = false; artworkTimerToken = UUID(); artwork.reset(); publishArtwork()
    }
    var onLog: ((String) -> Void)?
    var onFinished: ((String) -> Void)?
    var onStage: ((String) -> Void)?

    func listenerReady(configuration: ReceiverConfiguration, identity: AccessoryIdentity) {
        if active, expectsLocalControl, controlVerified,
           !configuration.carLifeEnabled || evidenceControlAvailable,
           self.configuration?.port == configuration.port,
           self.configuration?.address == configuration.address {
            onLog?("CarPlay 控制监听已恢复，保留现有 iAP2 和 CarPlay 会话")
            return
        }
        start(configuration: configuration, identity: identity)
    }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity, expectsLocalControl: Bool = true) {
        stop(); active = true; self.identity = identity; self.configuration = configuration
        self.expectsLocalControl = expectsLocalControl
        // Fixed default: request artwork only on the existing eligible local control path.
        artworkRequested = expectsLocalControl
        artworkSession = nil
        let run = generation
        transport.onData = { [weak self] data in self?.receive(data) }
        do {
            // Use transport type 2 for a Wi-Fi accessory connection.
            try transport.start(withIdentifier: configuration.deviceID, transportType: 2)
            stage(CWL("已创建本机配件端点（传输类型 2），正在建立 iAP2"))
            try transport.send(IAP2Packet.presence)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self, self.active, self.generation == run else { return }
                do {
                    let syn = IAP2Packet(control: 0x80, sequence: self.sequence, acknowledgement: 0, session: 0,
                        payload: Data([1, 5, 8, 0, 7, 0xd0, 0, 0xfa, 3, 3, 1, 0, 1] + (self.artworkRequested ? [12, 1, 2] : [])))
                    try self.transport.send(syn.encoded())
                } catch { self.finish(CWL("本机传输写入失败：{1}", [String(describing: error.localizedDescription)])) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self, self.active, self.generation == run, !self.requested, !self.controlVerified else { return }
                // Older iPhones may finish identification before announcing CarPlay availability.
                // Keep the existing outer deadline and wait for the real availability notification.
                if self.linked && self.authenticated && self.identified { return }
                self.finish(CWL("会话启动超时（链路={1}，认证={2}，识别={3}）", [String(describing: self.linked), String(describing: self.authenticated), String(describing: self.identified)]))
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
                guard let self, self.active, self.generation == run else { return }
                let allowsLongVideoWait: Bool
                if #available(iOS 17, *) { allowsLongVideoWait = true } else { allowsLongVideoWait = false }
                guard let failure = self.startupProgress.deadlineFailure(requested: self.requested,
                    expectsLocalControl: self.expectsLocalControl, tracksOpeningPicture: configuration.tracksLocalOpeningPicture,
                    allowsLongVideoWait: allowsLongVideoWait) else { return }
                switch failure {
                case .notAuthorized: self.finish(CWL("配件识别已完成，iPhone 尚未允许启动 CarPlay。"))
                case .noControlTCP: self.finish(CWL("已请求启动 CarPlay，45 秒内未收到控制连接。请检查 Wi-Fi 后重试。"))
                case .notVerified: self.finish(CWL("CarPlay 控制连接尚未通过验证，请检查 Wi-Fi 后重试。"))
                case .noVideoSetup: self.finish(CWL("CarPlay 已开始会话，但 45 秒内未请求视频流。"))
                case .noVideoTCP: self.finish(CWL("CarPlay 已请求视频流，但 45 秒内未连接视频通道。"))
                case .noKeyFrame: self.finish(CWL("CarPlay 视频通道已连接，但 45 秒内未收到首个关键帧。"))
                case .noFirstFrame: self.finish(CWL("CarPlay 控制连接已通过验证，但 45 秒内未收到首帧。"))
                }
            }
        } catch { finish(CWL("本机传输失败：{1}", [String(describing: error.localizedDescription)])) }
    }
    func stop() {
        didRetireControl()
        active = false; generation = UUID(); transport.stop(); transport.onData = nil; parser = IAP2Parser()
        identity = nil; configuration = nil; messageBytes = Data(); sequence = 0x10; acknowledgement = 0
        session = 1; lastPayloadSequence = nil; linked = false; authenticated = false; identified = false; requested = false; startupProgress.reset()
    }
    func noteStartupMilestone(_ next: ProjectionStartupMilestone) {
        guard active else { return }
        startupProgress.note(next, expectsLocalControl: expectsLocalControl)
    }
    func didVerifyControl() {
        guard active else { return }
        if expectsLocalControl {
            mediaEvidence.reset()
            evidenceControlAvailable = true
        }
        let newlyVerified = startupProgress.markVerified()
        subscribeArtwork()
        guard newlyVerified else { return }
        stage(CWL("CarPlay 控制连接已验证，等待视频"))
    }
    func didReceiveVideo() {
        guard active else { return }
        startupProgress.markVideo()
    }
    private func requestSession(_ configuration: ReceiverConfiguration) throws {
        let wifi = try AccessoryMessages.WiFi(ssid: configuration.ssid, password: configuration.password, channel: configuration.wifiChannel)
        try send(AccessoryMessages.startSession(address: configuration.address, port: configuration.port,
            deviceID: configuration.deviceID, wifi: wifi))
    }
    private func stage(_ message: String) { onLog?(message); onStage?(message) }
    private func finish(_ message: String) { onLog?(message); stop(); onFinished?(message) }
    private func ack() throws {
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement, session: 0).encoded())
    }
    private func send(_ message: IAP2Message) throws {
        sequence &+= 1
        try transport.send(IAP2Packet(control: 0x40, sequence: sequence, acknowledgement: acknowledgement,
            session: session, payload: message.encoded()).encoded())
        onLog?(String(format: CWL("发送 iAP2 消息 0x%04X"), message.id))
    }
    private func receive(_ data: Data) {
        guard active else { return }
        do {
            for event in try parser.append(data) {
                switch event {
                case .presence: onLog?(CWL("本机 iOS 服务已响应 iAP2 在线探测"))
                case .packet(let packet):
                    acknowledgement = packet.sequence
                    if packet.control & 0x20 != 0 { throw ProtocolError.malformed(CWL("iOS 重置了 iAP2 链路")) }
                    if packet.control & 0x80 != 0 {
                        guard packet.payload.count >= 13 else { throw ProtocolError.malformed(CWL("iAP2 SYN 长度不足")) }
                        session = packet.payload[packet.payload.startIndex + 10]
                        if artworkRequested {
                            let sessions = Array(packet.payload.dropFirst(10))
                            if sessions.count % 3 == 0 {
                                for i in stride(from: 0, to: sessions.count, by: 3) where sessions[i] == 12 && sessions[i] != session && sessions[i+1] == 1 && sessions[i+2] == 2 {
                                    artworkSession = sessions[i]
                                }
                            }
                            onLog?(artworkDiagnostic)
                        }
                        linked = true; try ack(); stage(CWL("本机 iAP2 链路已连接，正在等待配件认证"))
                        continue
                    }
                    guard linked, (packet.session == session || packet.session == artworkSession), !packet.payload.isEmpty else { continue }
                    try ack()
                    if lastPayloadSequence == packet.sequence { continue }
                    lastPayloadSequence = packet.sequence
                    if packet.session == artworkSession && packet.session != session {
                        guard artworkSubscribed, evidenceControlAvailable else { continue }
                        let before = artwork.completed, rejected = artwork.rejected
                        if let response = artwork.receive(packet.payload, now: ProcessInfo.processInfo.systemUptime) { sendArtworkReply(response) }
                        publishArtwork()
                        if artwork.completed != before || artwork.rejected != rejected { onLog?(artworkDiagnostic) }
                        continue
                    }
                    guard messageBytes.count + packet.payload.count <= 65535 else { throw ProtocolError.limitExceeded(CWL("iAP2 控制消息重组")) }
                    messageBytes.append(packet.payload)
                    while messageBytes.count >= 6 {
                        let count = Int(messageBytes[messageBytes.startIndex + 2]) * 256 + Int(messageBytes[messageBytes.startIndex + 3])
                        guard count >= 6 else { throw ProtocolError.malformed(CWL("控制消息长度")) }
                        guard messageBytes.count >= count else { break }
                        let message = try IAP2Message.parse(Data(messageBytes.prefix(count)))
                        messageBytes = Data(messageBytes.dropFirst(count))
                        try handle(message)
                        if !active { return }
                    }
                }
            }
        } catch { finish(CWL("本机配件会话失败：{1}", [String(describing: error.localizedDescription)])) }
    }
    private func handle(_ message: IAP2Message) throws {
        guard let identity, let configuration else { return }
        onLog?(String(format: CWL("收到 iAP2 消息 0x%04X"), message.id))
        switch message.id {
        case 0xaa00:
            try send(IAP2Message(id: 0xaa01, parameters: [IAP2Parameter(id: 0, value: identity.certificateChain)]))
        case 0xaa02:
            guard let challenge = message.parameters.first(where: { $0.id == 0 })?.value else { throw ProtocolError.malformed(CWL("缺少认证挑战")) }
            try send(IAP2Message(id: 0xaa03, parameters: [IAP2Parameter(id: 0, value: identity.sign(challenge: challenge))]))
        case 0xaa04: finish(CWL("iOS 拒绝了配件认证（0xAA04）"))
        case 0xaa05: authenticated = true; stage(CWL("iOS 已接受配件认证"))
        case 0x1d00: try send(AccessoryMessages.identification(name: configuration.name, deviceID: configuration.deviceID, nowPlaying: artworkRequested && artworkSession != nil))
        case 0x1d02: identified = true; stage(CWL("iOS 已接受配件识别，正在等待 CarPlay 可用通知"))
        case 0x1d03:
            let rejected = message.parameters.map { String(format: "%04X:%@", $0.id, $0.value.prefix(32).map { String(format: "%02X", $0) }.joined()) }.joined(separator: ",")
            finish(CWL("iOS 拒绝了配件识别（0x1D03）：{1}", [String(describing: rejected)]))
        case 0x4300:
            guard authenticated, identified else { throw ProtocolError.malformed(CWL("认证或识别完成前收到 CarPlay 可用通知")) }
            for group in message.parameters {
                let nested = try IAP2Parameter.parse(group.value)
                if let value = nested.first(where: { $0.id == 0 })?.value.first {
                    onLog?(CWL("CarPlay 可用传输 {1}：{2}", [String(describing: group.id), String(describing: value)]))
                }
            }
            if controlVerified || (!expectsLocalControl && requested) { return }
            try requestSession(configuration)
            if !requested && expectsLocalControl {
                let run = generation
                for delay in [3.0, 6.0, 9.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self, self.active, self.generation == run, !self.controlVerified else { return }
                        do { try self.requestSession(configuration) }
                        catch { self.finish(CWL("会话重试失败：{1}", [String(describing: error)])) }
                    }
                }
            }
            requested = true
            stage(expectsLocalControl
                ? CWL("已请求在 {1}:{2} 启动 CarPlay，会话正在等待 TCP 连接", [String(describing: configuration.address), String(describing: configuration.port)])
                : CWL("已向 {1}（{2}:{3}）请求 CarPlay。请保持此 App 运行并查看 iPad 画面。", [String(describing: configuration.name), String(describing: configuration.address), String(describing: configuration.port)]))
        case 0x5001 where artworkSubscribed && evidenceControlAvailable:
            do { try artwork.update(message); publishArtwork(); if artwork.updates == 1 { onLog?(artworkDiagnostic) } }
            catch { onLog?("iAP2 artwork metadata malformed") }
        default:
            if evidenceControlAvailable { mediaEvidence.observe(message) }
            onLog?(String(format: CWL("未处理的配件消息 0x%04X"), message.id))
        }
    }
}

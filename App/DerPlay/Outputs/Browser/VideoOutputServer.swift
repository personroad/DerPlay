import Foundation
import CoreFoundation
import AVFoundation
import Network
import CryptoKit
import ImageIO
import DerPlayIntegrationContracts

/// What a browser page reports about its screen; used to size CarPlay to the head unit.
struct BrowserDisplay: Equatable {
    let width: Int, height: Int
    let screenWidth: Int?, screenHeight: Int?
    let devicePixelRatio: Double
    let refreshHz: Int
    let supportsH264: Bool? // nil for older clients without a probe report
    let pcmFloat32: Bool?
    let audioRate: Double?
    let audioMaxChannels: Int?
    let audioCurrentChannels: Int?
    let supportsAAC: Bool? // AAC-LC 48 kHz stereo WebCodecs probe; nil means unknown
    let supportsH265: Bool
    let fullscreen: Bool
    let peer: String

    // Only a representable current output route may narrow the music declaration.
    var nativeMusicRate: Int? {
        guard let rate = audioRate, let channels = audioCurrentChannels,
              (1...2).contains(channels), audioMaxChannels.map({ $0 >= channels }) ?? true,
              rate == 44100 || rate == 48000 else { return nil }
        return Int(rate)
    }
}

/// Browser page options chosen on the iPhone.
enum BrowserPerformance: String, CaseIterable {
    case auto, quality, speed
    var title: String { switch self { case .auto: CWL("自动"); case .quality: CWL("质量优先"); case .speed: CWL("速度优先") } }
}

/// Serves a browser-based CarPlay view over HTTP and WebSocket to several LAN devices at once.
/// It also keeps /video.h264 (raw Annex-B, whichever codec CarPlay sends) for diagnostic clients.
final class VideoOutputServer {
    private enum Mode { case request, raw, webSocket }
    private final class Client {
        let id = UUID()
        let connection: NWConnection
        let peer: String
        var mode: Mode = .request
        var buffer = Data()
        var browserReady = false
        var viewerID: UUID?
        var browserOrder: UInt64 = 0
        var awaitingDisplay = true
        var display: BrowserDisplay?
        var waitingForIDR = true
        var pendingVideoBytes = 0
        let outputPictures = OutputPictureTelemetry()
        var streamStarted = false
        var flow: any ProjectionViewerFlow
        var reportedMessages = 0
        var playerStats: String?
        var playerStatsAt: Date?
        var lastNetworkSampleAt: TimeInterval?
        var fragmentSequence: UInt32 = 1
        var decodeTime: UInt64 = 0
        /// True while this viewer holds at least one CarPlay finger.
        var touching = false
        /// WebCodecs viewers get raw AVCC/HVCC samples instead of fMP4 fragments.
        var webCodecs = false
        var wantsAudio = false
        var usesAudioClock = false
        var audioCapable = false
        var microphoneOriginAllowed = false
        var microphoneCapable = false
        let secure: Bool
        init(connection: NWConnection, secure: Bool, flow: any ProjectionViewerFlow) {
            self.connection = connection; self.secure = secure; self.flow = flow
            if case .hostPort(let host, _) = connection.endpoint { peer = "\(host)" } else { peer = CWL("未知设备") }
        }
    }
    /// One cached access unit; `arrivalUs` is local browser-output ingress (monotonic µs), not native PTS.
    private struct Frame {
        let sample: Data; let keyframe: Bool; let arrivalUs: UInt64
        let pictureFormat: OutputPictureSnapshot.Format?

        /// Raw diagnostics need start codes, not AVCC/HVCC lengths. Both use four
        /// bytes per NAL. Copy on write only for an admitted raw delivery; the
        /// canonical sample in the GOP remains immutable.
        func rawAnnexB() -> Data? {
            var raw = sample
            let valid = raw.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) -> Bool in
                var offset = 0
                while offset < bytes.count {
                    guard bytes.count - offset >= 4 else { return false }
                    let length = (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16)
                        | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
                    guard length > 0, length <= bytes.count - offset - 4 else { return false }
                    bytes[offset] = 0; bytes[offset + 1] = 0; bytes[offset + 2] = 0; bytes[offset + 3] = 1
                    offset += 4 + length
                }
                return offset > 0
            }
            return valid ? raw : nil
        }
    }

    /// Simultaneous viewers (browser or raw). Extra viewers get 503.
    static let maximumViewers = 4
    /// All TCP connections, including short page requests.
    private let maximumConnections = 12

    // All microphone session state is confined to the server queue.
    private final class CallMicrophone {
        let id: UUID
        let clientID: UUID
        let token: Data
        let packetBytes: Int
        let receive: (Data) -> Void
        let unavailable: () -> Void
        let isCurrent: () -> Bool
        var deadline = DispatchTime.now().uptimeNanoseconds + 15_000_000_000
        var lastPacketBudgetUpdate = DispatchTime.now().uptimeNanoseconds
        var packetBudget = 8.0
        var receivedAudio = false

        init(id: UUID, clientID: UUID, rate: Int, receive: @escaping (Data) -> Void,
             unavailable: @escaping () -> Void, isCurrent: @escaping () -> Bool) {
            self.id = id
            self.clientID = clientID
            var uuid = id.uuid
            token = withUnsafeBytes(of: &uuid) { Data($0) }
            packetBytes = rate / 50 * 2
            self.receive = receive
            self.unavailable = unavailable
            self.isCurrent = isCurrent
        }
    }
    private var callMicrophone: CallMicrophone?

    private let queue = DispatchQueue(label: "CarPlays.browser-output", qos: .userInitiated)
    private var listener: NWListener?
    private var secureListener: NWListener?
    private var securePort: UInt16?
    private var httpsRoot: Data?
    private var clients: [UUID: Client] = [:]
    private var nextBrowserOrder: UInt64 = 0
    private var primaryBrowser: UUID?
    private var returningViewer: UUID?
    private var generation = UUID()
    private let videoDiagnostics = ProjectionVideoDiagnostics()
    private var observedPictureFormat: OutputPictureSnapshot.Format?

    /// One current primary viewer only; never sum concurrent client writes.
    func readOutputPicture(_ completion: @escaping (OutputPictureSnapshot?) -> Void) {
        queue.async { [weak self] in
            guard let self, let id = self.primaryBrowser, let client = self.clients[id] else { completion(nil); return }
            completion(client.outputPictures.snapshot())
        }
    }
    private var externalPictureID: UUID?
    private var parameters = VideoParameterSets(codec: .h264)
    private var format: FragmentedMP4.Format?
    /// avcC/hvcC for WebCodecs `description`.
    private var decoderRecord: Data?
    /// Frames from the latest random-access picture onward, so late viewers start at once.
    private var gop: [Frame] = []
    private var gopBytes = 0
    // Previously 24 MiB counted two equally sized representations. Keep
    // exactly the old eviction boundary with one 12 MiB canonical payload.
    private let maximumGOPBytes = 12 * 1024 * 1024
    private var width = 1280
    private var height = 720
    private var fps = 60
    private let maximumRequestBytes = 8 * 1024
    private let maximumInputBytes = 64 * 1024
    private let makeViewerFlow: () -> any ProjectionViewerFlow
    init(makeViewerFlow: @escaping () -> any ProjectionViewerFlow) {
        self.makeViewerFlow = makeViewerFlow
    }
    /// A late viewer replays the cached GOP only when it is short; otherwise it asks for a new IDR,
    /// so it does not start seconds behind live or decode a huge burst first.
    private let maximumReplayFrames = 45
    var onLog: ((String) -> Void)?
    var onState: ((String) -> Void)?
    /// Source id (one per viewer) and every finger it holds, normalized; empty releases them.
    var onTouches: ((String, [TouchPoint]) -> Void)?
    var onTimedTouches: ((String, [TouchPoint], ProjectionTouchCapture) -> Void)?
    var onControl: ((CarPlayControl) -> Void)?
    private var lastPictureUs: UInt64?
    private var reportedStaleBrowserSource = false
    var onStaleBrowserSource: (() -> Void)?
    var onKeyframeRequest: ((String) -> Void)?
    /// The primary page's screen changed or the primary page disconnected.
    var onDisplay: ((BrowserDisplay?, UUID?) -> Void)?
    /// A page keeps hitching (skips, stalls) despite its performance mode. Called on the server queue.
    var onStruggling: ((String, String) -> Void)?
    private var performance: BrowserPerformance = .auto
    private var showTouches = false
    private var browserAudio = false
    // Only the server queue publishes demand; the audio render queue reads a
    // short lock-protected snapshot without synchronously waiting on network I/O.
    private let audioDemandLock = NSLock()
    private var audioSubscribers: [UUID: UInt64] = [:]
    private var primaryAudioSubscriber: UUID?
    private var aacAudioSubscribers = Set<UUID>()
    private var primaryMicrophoneSubscriber: UUID?
    private var audioDemandEpoch: UInt64 = 0
    // Bound work before it reaches the network queue, independently of socket backlog.
    private var pendingAudioPackets = 0
    private func reserveAudioPacket(for recipient: UUID?, requiresAAC: Bool = false) -> [UUID: UInt64]? {
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        guard !audioSubscribers.isEmpty, pendingAudioPackets < 32 else { return nil }
        if requiresAAC, !Set(audioSubscribers.keys).isSubset(of: aacAudioSubscribers) { return nil }
        if let recipient {
            guard primaryAudioSubscriber == recipient, let epoch = audioSubscribers[recipient] else { return nil }
            pendingAudioPackets += 1
            return [recipient: epoch]
        }
        pendingAudioPackets += 1
        return audioSubscribers
    }
    private func aacCompatibleOrIdle() -> Bool {
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        return Set(audioSubscribers.keys).isSubset(of: aacAudioSubscribers)
    }
    private func releaseAudioPacket() {
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        pendingAudioPackets -= 1
    }
    private func refreshAudioDemand() {
        let subscribers = Set(clients.values.filter {
            browserAudio && $0.usesAudioClock && $0.wantsAudio && $0.streamStarted
        }.map(\.id))
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        aacAudioSubscribers = Set(clients.values.filter { subscribers.contains($0.id) && $0.display?.supportsAAC == true && ($0.display?.audioMaxChannels ?? 2) >= 2 && ($0.display?.audioCurrentChannels ?? 2) == 2 && ($0.display?.audioRate ?? 48000) == 48000 }.map(\.id))
        primaryAudioSubscriber = primaryBrowser.flatMap { subscribers.contains($0) ? $0 : nil }
        primaryMicrophoneSubscriber = primaryAudioSubscriber.flatMap { clients[$0]?.microphoneCapable == true ? $0 : nil }
        // Retire only changed subscriptions. An unrelated viewer joining or
        // leaving must not discard audio already queued for a stable viewer.
        for id in Array(audioSubscribers.keys) where !subscribers.contains(id) {
            audioSubscribers.removeValue(forKey: id)
        }
        for id in subscribers where audioSubscribers[id] == nil {
            audioDemandEpoch &+= 1
            audioSubscribers[id] = audioDemandEpoch
        }
    }
    func callAudioRecipient() -> UUID? {
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        return primaryAudioSubscriber
    }
    func supportsCallMicrophone(recipient: UUID) -> Bool {
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        return primaryMicrophoneSubscriber == recipient
    }
    private func currentAudioSubscribers() -> [UUID: UInt64] {
        audioDemandLock.lock(); defer { audioDemandLock.unlock() }
        return audioSubscribers
    }
    // Readiness is independent of the negotiated offer and of first video/audio
    // playback, otherwise waiting for it would deadlock source startup.
    private let audioReadinessLock = NSLock()
    private var audioSinkReady = false
    private var audioReadinessRun: UUID?
    private var readinessRequiresAudioCapability = true
    var onAudioSinkReadiness: (() -> Void)?
    func currentAudioSinkReady(run: UUID) -> Bool {
        audioReadinessLock.lock(); defer { audioReadinessLock.unlock() }
        return audioReadinessRun == run && audioSinkReady
    }
    // Owner queue only. A delayed listener startup must not expose a previous
    // run's readiness to the receiver's preflight timeout.
    func beginAudioReadiness(run: UUID, requiresAudioCapability: Bool = true) {
        audioReadinessLock.lock(); defer { audioReadinessLock.unlock() }
        audioReadinessRun = run; audioSinkReady = false
        readinessRequiresAudioCapability = requiresAudioCapability
    }
    private func refreshAudioSinkReadiness() {
        let ready = clients.values.contains { $0.mode == .webSocket && $0.browserReady && (!readinessRequiresAudioCapability || $0.audioCapable) }
        audioReadinessLock.lock()
        let changed = audioSinkReady != ready
        audioSinkReady = ready
        audioReadinessLock.unlock()
        if changed { onAudioSinkReadiness?() }
    }
    // Called once before the source starts. Never change packet framing in a
    // live media session; a changed declaration requires a fresh source run.
    func setInitialAudioAdmission(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self, self.clients.values.allSatisfy({ !$0.streamStarted }) else { return }
            self.browserAudio = enabled
            if !enabled { self.endCallMicrophone(fallback: true) }
            for client in self.clients.values where client.mode == .webSocket {
                client.usesAudioClock = enabled && client.audioCapable
                if !client.usesAudioClock { client.wantsAudio = false }
                self.sendJSON(["type": "audioAvailability", "audio": client.usesAudioClock], to: client)
            }
            self.refreshAudioDemand()
        }
    }
    /// Last observed source format per stream; diagnostics are emitted only on transitions.
    /// Access is confined to `queue`, like the client and listener state.
    private var lastAudioFormatByStream: [Int: String] = [:]

    private var viewerCount: Int { clients.values.filter { $0.mode != .request }.count }
    private static func nowUs() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1000 }

    func start(port: UInt16, securePort: UInt16? = nil, width: Int, height: Int, fps: Int,
               performance: BrowserPerformance = .auto, showTouches: Bool = false, preferredViewer: UUID? = nil,
               browserAudio: Bool = false, mapEnabled: Bool = false,
               configureCallbacks: @escaping (VideoOutputServer) -> Void) {
        queue.async { [weak self] in
            self?.performance = performance; self?.showTouches = showTouches
            self?.startOnQueue(port: port, securePort: securePort, width: width, height: height, fps: fps,
                               preferredViewer: preferredViewer, browserAudio: browserAudio, mapEnabled: mapEnabled, configureCallbacks: configureCallbacks)
        }
    }

    private var mapEnabled = false
    private var mapCard: CGImage?
    private var cardSettings = ANTBMSCardConfiguration()

    func updateMapCard(_ image: CGImage?, configuration: ANTBMSCardConfiguration) {
        queue.async { [weak self] in
            guard let self else { return }
            self.mapCard = image
            self.cardSettings = configuration
            guard self.mapEnabled else { return }
            self.sendMapCard(to: self.clients.values.filter { $0.mode == .webSocket })
        }
    }

    private func sendMapCard(to viewers: [Client]) {
        guard mapEnabled, !viewers.isEmpty else { return }
        var message: [String: Any] = ["type": "mapCard"]
        if let image = mapCard {
            let bytes = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, image, nil)
            guard CGImageDestinationFinalize(dest) else { return }
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            let frame = cardSettings.overlayFrame(in: bounds, imageSize: CGSize(width: image.width, height: image.height))
            message["rect"] = [frame.minX / bounds.width, frame.minY / bounds.height, frame.width / bounds.width, frame.height / bounds.height]
            message["png"] = (bytes as Data).base64EncodedString()
        }
        for viewer in viewers { sendJSON(message, to: viewer) }
    }

    func switchBrowserScreen(codec: VideoCodec, map: Bool, sourceID: UUID?) {
        queue.async { [weak self] in
            guard let self else { return }
            self.externalPictureID = sourceID
            self.resetStream(codec: codec, reason: map ? "浏览器切换到副屏地图" : "浏览器切换到主屏")
        }
    }

    /// Retire the selected picture before a replacement keyframe is available.
    /// A late viewer must not receive the old map's GOP.
    func retireExternalPicture(sourceID: UUID) {
        queue.async { [weak self] in
            guard let self, self.externalPictureID == sourceID else { return }
            self.externalPictureID = nil
            self.lastPictureUs = nil
            self.reportedStaleBrowserSource = false
            self.resetStream(codec: self.parameters.codec, reason: "外接画面已结束，等待新关键帧")
        }
    }

    func append(_ accessUnit: Data, codec: VideoCodec, isCurrent: @escaping () -> Bool, nalRanges: [Range<Int>]? = nil) {
        guard !accessUnit.isEmpty, isCurrent() else { return }
        let arrived = ProcessInfo.processInfo.systemUptime
        let arrivalUs = Self.nowUs()
        queue.async { [weak self] in
            guard let self, isCurrent() else { return }
            let started = ProcessInfo.processInfo.systemUptime
            self.videoDiagnostics.ingress(bytes: accessUnit.count, at: arrived)
            self.videoDiagnostics.record(.queue, seconds: started - arrived)
            self.appendOnQueue(accessUnit, codec: codec, arrivalUs: arrivalUs, adaptingAt: started, nalRanges: nalRanges)
            self.reportBrowserDiagnostics(now: ProcessInfo.processInfo.systemUptime)
        }
    }

    private func reportBrowserDiagnostics(now: TimeInterval) {
        if let summary = videoDiagnostics.report(mode: "Browser",
            format: "\(parameters.codec.displayName) remux \(width)x\(height) targetFPS=\(fps) viewers=\(viewerCount)",
            now: now) { onLog?(summary) }
    }

    /// Existing browser timestamp/header and subscriber tickets, compressed payload only.
    func appendAAC(_ bytes: Data, rate: Int, stamp: UInt64, isCurrent: @escaping () -> Bool) -> Bool {
        guard isCurrent(), rate == 48000, (1...8184).contains(bytes.count) else { return false }
        // Idle or bounded-queue congestion is not a codec mismatch.
        guard let ticket = reserveAudioPacket(for: nil, requiresAAC: true) else { return aacCompatibleOrIdle() }
        let enqueuedAt = DispatchTime.now().uptimeNanoseconds
        var packet = Data([BrowserPacket.aac.rawValue])
        Self.appendTimestamp(stamp, to: &packet)
        withUnsafeBytes(of: UInt32(rate).bigEndian) { packet.append(contentsOf: $0) }
        packet.append(2); packet.append(102); packet.append(bytes)
        let wire = packet
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.releaseAudioPacket() }
            guard self.browserAudio, isCurrent(), DispatchTime.now().uptimeNanoseconds - enqueuedAt <= 250_000_000 else { return }
            let current = self.currentAudioSubscribers()
            for client in Array(self.clients.values) where client.usesAudioClock && client.wantsAudio && client.streamStarted
                && client.display?.supportsAAC == true && (client.display?.audioMaxChannels ?? 2) >= 2
                && (client.display?.audioCurrentChannels ?? 2) == 2 && (client.display?.audioRate ?? 48000) == 48000
                && client.flow.acceptsAudio && ticket[client.id] != nil && ticket[client.id] == current[client.id] {
                self.sendWebSocket(wire, opcode: 2, to: client)
            }
        }
        return true
    }

    func appendAudio(_ buffer: AVAudioPCMBuffer, stream: Int, stamp: UInt64, recipient: UUID? = nil, isCurrent: @escaping () -> Bool) {
        guard isCurrent() else { return }
        let enqueuedAt = DispatchTime.now().uptimeNanoseconds
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let rate = buffer.format.sampleRate
        let stride = buffer.stride
        let interleaved = buffer.format.isInterleaved
        guard (1...4096).contains(frames), (1...2).contains(channels),
              BrowserPCM16.supportsRate(rate),
              stride == (interleaved ? channels : 1),
              let streamID = UInt8(exactly: stream) else { return }
        let floatPlanes = buffer.floatChannelData
        let int16Planes = buffer.int16ChannelData
        guard floatPlanes != nil || int16Planes != nil, let ticket = reserveAudioPacket(for: recipient) else { return }
        var packet = Data([BrowserPacket.audio.rawValue])
        // Fill the PCM payload in the final packet, avoiding the temporary
        // interleaved sample array and its copy into the WebSocket packet.
        packet.reserveCapacity(15 + frames * channels * 2)
        Self.appendTimestamp(stamp, to: &packet)
        withUnsafeBytes(of: UInt32(rate).bigEndian) { packet.append(contentsOf: $0) }
        packet.append(UInt8(channels)); packet.append(streamID)
        let payloadOffset = packet.count
        packet.count += frames * channels * 2
        packet.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            if let planes = int16Planes,
               BrowserPCM16.copyContiguous(planes, frames: frames, channels: channels,
                                           stride: stride, interleaved: interleaved,
                                           into: bytes, at: payloadOffset) {
                return
            }
            var offset = payloadOffset
            for frame in 0..<frames {
                for channel in 0..<channels {
                    let value: Int16
                    if let planes = int16Planes {
                        value = BrowserPCM16.sample(planes, frame: frame, channel: channel, stride: stride, interleaved: interleaved)
                    } else if let planes = floatPlanes {
                        value = BrowserPCM16.quantize(BrowserPCM16.sample(planes, frame: frame, channel: channel, stride: stride, interleaved: interleaved))
                    } else { return }
                    let sample = UInt16(bitPattern: value)
                    bytes[offset] = UInt8(truncatingIfNeeded: sample)
                    bytes[offset + 1] = UInt8(truncatingIfNeeded: sample >> 8)
                    offset += 2
                }
            }
        }
        let wire = packet
        let commonFormat: String
        switch buffer.format.commonFormat {
        case .pcmFormatFloat32: commonFormat = "float32"
        case .pcmFormatFloat64: commonFormat = "float64"
        case .pcmFormatInt16: commonFormat = "int16"
        case .pcmFormatInt32: commonFormat = "int32"
        case .otherFormat: commonFormat = "other"
        @unknown default: commonFormat = "unknown"
        }
        let formatDiagnostic = "\(commonFormat)/\(Int(rate))Hz/\(channels)ch/\(interleaved ? "interleaved" : "planar")/stride=\(stride)"
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.releaseAudioPacket() }
            guard self.browserAudio, isCurrent(),
                  recipient == nil || recipient == self.primaryBrowser,
                  DispatchTime.now().uptimeNanoseconds - enqueuedAt <= 250_000_000 else { return }
            let current = self.currentAudioSubscribers()
            guard ticket.contains(where: { current[$0.key] == $0.value }) else { return }
            if self.lastAudioFormatByStream[stream] != formatDiagnostic {
                self.lastAudioFormatByStream[stream] = formatDiagnostic
                self.onLog?("浏览器音频流 \(stream) 格式：\(formatDiagnostic)；当前帧 \(frames) samples")
            }
            // Video can wait for the next keyframe while the same connection still has
            // capacity for audio. Only the actual socket backlog limits audio writes.
            for client in Array(self.clients.values) where client.usesAudioClock && client.wantsAudio && client.streamStarted
                && client.flow.acceptsAudio && ticket[client.id] != nil && ticket[client.id] == current[client.id] {
                self.sendWebSocket(wire, opcode: 2, to: client)
            }
        }
    }

    /// Snapshot only: no log spam, no persisted data, disconnected clients disappear.
    func readPlayerStats(_ completion: @escaping (String) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let viewers = self.clients.values.filter { $0.mode == .webSocket }.sorted { $0.browserOrder < $1.browserOrder }
            let result = viewers.map { client -> String in
                let age = client.playerStatsAt.map { max(0, Int(Date().timeIntervalSince($0))) }
                let freshness = age.map { "\($0) s ago" } ?? "—"
                let protocolName = client.secure ? "HTTPS" : "HTTP"
                let stream = client.streamStarted ? "\(self.width)×\(self.height) · \(self.fps) FPS · \(self.parameters.codec.displayName)" : "—"
                return "\(client.peer) · \(protocolName) · \(stream)\n\(freshness)\n\(client.playerStats ?? "—")"
            }.joined(separator: "\n\n")
            DispatchQueue.main.async { completion(result) }
        }
    }

    func stop() { queue.async { [weak self] in self?.stopOnQueue() } }

    // MARK: Listener

    private func startOnQueue(port: UInt16, securePort: UInt16?, width: Int, height: Int, fps: Int, preferredViewer: UUID?,
                              browserAudio: Bool, mapEnabled: Bool,
                              configureCallbacks: (VideoOutputServer) -> Void) {
        stopOnQueue()
        // Closing old clients can emit releases. They must use the old run's
        // callbacks, never callbacks installed for the replacement listener.
        onAudioSinkReadiness = nil
        configureCallbacks(self)
        self.browserAudio = browserAudio
        self.mapEnabled = mapEnabled
        let run = generation
        self.width = width; self.height = height; self.fps = fps
        returningViewer = preferredViewer
        if preferredViewer != nil {
            queue.asyncAfter(deadline: .now() + 6) { [weak self] in
                guard let self, self.generation == run, self.returningViewer != nil else { return }
                self.returningViewer = nil
                self.updatePrimaryDisplay(force: true)
            }
        }
        // Small frame tails and control replies must not wait for Nagle.
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        let plain = NWParameters(tls: nil, tcp: tcp)
        plain.allowLocalEndpointReuse = true
        listener = makeListener(port: port, parameters: plain, secure: false, run: run)
        guard let securePort else { return }
        do {
            let addresses = ReceiverConfiguration.localIPv4Addresses()
            let tlsIdentity = try LocalTLSIdentity.load(addresses: addresses)
            onLog?(CWL("{1}浏览器 HTTPS 证书（{2}）", [String(describing: tlsIdentity.created ? CWL("已生成") : CWL("已载入")), String(describing: addresses.joined(separator: ", "))]))
            if !tlsIdentity.rootDER.isEmpty { onLog?(CWL("HTTPS 根证书 SHA-256：{1}", [String(describing: LocalTLSIdentity.fingerprint(tlsIdentity.rootDER))])) }
            let nativeIdentity = tlsIdentity.chain.isEmpty ? sec_identity_create(tlsIdentity.identity)
                : sec_identity_create_with_certificates(tlsIdentity.identity, tlsIdentity.chain as CFArray)
            guard let identity = nativeIdentity else { throw LocalTLSIdentity.TLSIdentityError.certificate(CWL("无法使用证书")) }
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
            let secureTCP = NWProtocolTCP.Options(); secureTCP.noDelay = true
            let parameters = NWParameters(tls: tls, tcp: secureTCP)
            parameters.allowLocalEndpointReuse = true
            self.securePort = securePort
            httpsRoot = tlsIdentity.rootDER
            secureListener = makeListener(port: securePort, parameters: parameters, secure: true, run: run)
        } catch { report(CWL("低延迟 HTTPS 接收页未开启：{1}", [String(describing: error.localizedDescription)])) }
    }

    private func makeListener(port: UInt16, parameters: NWParameters, secure: Bool, run: UUID) -> NWListener? {
        let name = secure ? CWL("低延迟 HTTPS 接收页") : CWL("浏览器接收页")
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { report(CWL("{1}端口无效", [String(describing: name)])); return nil }
        do {
            let candidate = try NWListener(using: parameters, on: endpointPort)
            candidate.stateUpdateHandler = { [weak self, weak candidate] state in
                guard let self, let candidate, self.generation == run,
                      self.listener === candidate || self.secureListener === candidate else { return }
                switch state {
                case .ready: self.report(CWL("{1}已开启，端口 {2}", [String(describing: name), String(describing: port)]))
                case .failed(let error):
                    self.report(CWL("{1}启动失败：{2}", [String(describing: name), String(describing: error.localizedDescription)]))
                    candidate.cancel()
                    if secure { self.secureListener = nil; self.securePort = nil; self.httpsRoot = nil } else { self.listener = nil }
                default: break
                }
            }
            candidate.newConnectionHandler = { [weak self, weak candidate] connection in
                guard let self, let candidate, self.generation == run,
                      self.listener === candidate || self.secureListener === candidate else { connection.cancel(); return }
                self.accept(connection, secure: secure)
            }
            candidate.start(queue: queue)
            return candidate
        } catch { report(CWL("{1}启动失败：{2}", [String(describing: name), String(describing: error.localizedDescription)])); return nil }
    }

    private func accept(_ connection: NWConnection, secure: Bool) {
        guard clients.count < maximumConnections else {
            connection.start(queue: queue)
            sendHTTP(status: "503 Service Unavailable", contentType: "text/plain; charset=utf-8",
                     body: Data(CWL("连接数过多，请稍后再试").utf8), to: connection) { connection.cancel() }
            return
        }
        let candidate = Client(connection: connection, secure: secure, flow: makeViewerFlow())
        clients[candidate.id] = candidate
        connection.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate else { return }
            switch state {
            case .ready: self.receive(candidate)
            case .failed, .cancelled: self.remove(candidate, reason: nil)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { [weak self, weak candidate] in
            guard let self, let candidate, self.clients[candidate.id] != nil, candidate.mode == .request else { return }
            self.close(candidate, reason: nil)
        }
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self, weak client] data, _, complete, error in
            guard let self, let client, self.clients[client.id] != nil else { return }
            if let data { client.buffer.append(data) }
            switch client.mode {
            case .request: self.handleHTTPRequest(client)
            case .webSocket: self.handleWebSocketInput(client)
            case .raw: client.buffer.removeAll()
            }
            if complete || error != nil { self.close(client, reason: nil); return }
            if self.clients[client.id] != nil { self.receive(client) }
        }
    }

    // MARK: HTTP

    private func handleHTTPRequest(_ client: Client) {
        guard client.buffer.count <= maximumRequestBytes else {
            reject(client, status: "431 Request Header Fields Too Large"); return
        }
        guard let end = client.buffer.range(of: Data("\r\n\r\n".utf8))?.upperBound else { return }
        let headerText = String(decoding: client.buffer.prefix(upTo: end), as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        let request = lines.first?.split(separator: " ") ?? []
        guard request.count == 3 else { reject(client, status: "405 Method Not Allowed"); return }
        let path = String(request[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
        guard request[0] == "GET" else {
            reject(client, status: "405 Method Not Allowed"); return
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        client.buffer.removeAll(keepingCapacity: false)
        switch path {
        case "/", "/index.html":
            sendHTTP(status: "200 OK", contentType: "text/html; charset=utf-8", body: BrowserReceiverPage.html, to: client.connection) { [weak self, weak client] in
                guard let self, let client else { return }; self.close(client, reason: nil)
            }
        case "/https-setup", "/derplay.cer", "/derplay.crt", "/derplay.mobileconfig",
             "/carwithin.cer", "/carwithin.crt", "/carwithin.mobileconfig":
            serveHTTPSSetup(path, to: client)
        case "/video.h264", "/video.h265", "/video":
            guard viewerCount < Self.maximumViewers else { reject(client, status: "503 Service Unavailable"); return }
            client.mode = .raw; client.waitingForIDR = true
            let type = parameters.codec == .h264 ? "video/h264" : "video/h265"
            sendRaw("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n", to: client)
            report(CWL("{1} 已连接原始视频流（共 {2} 台）", [String(describing: client.peer), String(describing: viewerCount)]))
            replayGOP(to: client)
        case "/stream", "/oxp/v0":
            guard viewerCount < Self.maximumViewers else { reject(client, status: "503 Service Unavailable"); return }
            upgradeWebSocket(client, headers: headers)
        default:
            reject(client, status: "404 Not Found")
        }
    }

    private func serveHTTPSSetup(_ path: String, to client: Client) {
        guard let root = httpsRoot, let port = securePort else { reject(client, status: "404 Not Found"); return }
        if root.isEmpty {
            guard path == "/https-setup", let domain = HTTPSConfiguration.normalizedDomain(HTTPSConfiguration.domain) else { reject(client, status: "404 Not Found"); return }
            sendHTTP(status: "200 OK", contentType: "text/html; charset=utf-8", body: Data(CWL("<meta charset=utf-8><h1>HTTPS 已配置证书</h1><p>使用公开 CA 证书时无需安装本地根证书。</p><a href=\"https://{1}:{2}/\">打开 HTTPS 接收页</a>", [String(describing: domain), String(describing: port)]).utf8), to: client.connection) { [weak self, weak client] in
                guard let self, let client else { return }; self.close(client, reason: nil)
            }
            return
        }
        let content: (type: String, body: Data, attachment: String?)
        switch path {
        case "/derplay.cer", "/carwithin.cer":
            content = ("application/pkix-cert", root, nil)
        case "/derplay.crt", "/carwithin.crt":
            content = ("application/pkix-cert", root, "DerPlay-HTTPS.crt")
        case "/derplay.mobileconfig", "/carwithin.mobileconfig":
            guard let profile = try? LocalTLSIdentity.profile(root: root) else {
                reject(client, status: "500 Internal Server Error"); return
            }
            content = ("application/x-apple-aspen-config", profile, nil)
        default:
            content = ("text/html; charset=utf-8", LocalTLSIdentity.setupPage(root: root, port: port), nil)
        }
        sendHTTP(status: "200 OK", contentType: content.type, body: content.body, to: client.connection,
                 attachment: content.attachment) { [weak self, weak client] in
            guard let self, let client else { return }; self.close(client, reason: nil)
        }
    }

    private func upgradeWebSocket(_ client: Client, headers: [String: String]) {
        guard headers["upgrade"]?.lowercased() == "websocket",
              headers["connection"]?.lowercased().split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }).contains("upgrade") == true,
              headers["sec-websocket-version"] == "13",
              let key = headers["sec-websocket-key"], Data(base64Encoded: key)?.count == 16 else {
            reject(client, status: "400 Bad Request"); return
        }
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let accept = Data(digest).base64EncodedString()
        if client.secure, let host = headers["host"], let origin = headers["origin"] {
            client.microphoneOriginAllowed = origin.lowercased() == "https://\(host.lowercased())"
        }
        client.mode = .webSocket
        client.browserOrder = nextBrowserOrder
        nextBrowserOrder += 1
        queue.asyncAfter(deadline: .now() + 2) { [weak self, weak client] in
            guard let self, let client, self.clients[client.id] != nil, client.awaitingDisplay else { return }
            client.awaitingDisplay = false
            self.updatePrimaryDisplay()
        }
        client.waitingForIDR = true
        sendRaw("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n", to: client)
        // Tells an HTTP page where the low-latency HTTPS page is, and lets an outdated page reload.
        sendJSON(["type": "hello", "page": BrowserReceiverPage.version, "securePort": Int(securePort ?? 0),
                  "controls": CarPlayControl.allCases.map(\.rawValue),
                  "perf": performance.rawValue, "showTouches": showTouches, "audio": browserAudio], to: client)
        sendMapCard(to: [client])
        report(CWL("{1} 已连接浏览器{2}（共 {3} 台）", [String(describing: client.peer), String(describing: client.secure ? "（HTTPS）" : ""), String(describing: viewerCount)]))
    }

    /// The UUID binds PCM to a single call and connection across socket reconnects.
    func startCallMicrophone(recipient: UUID, rate: Int, receive: @escaping (Data) -> Void,
                             unavailable: @escaping () -> Void,
                             isCurrent: @escaping () -> Bool) -> () -> Void {
        let id = UUID()
        queue.async { [weak self] in
            guard let self, isCurrent(), self.supportsCallMicrophone(recipient: recipient),
                  let client = self.clients[recipient], (8_000...48_000).contains(rate),
                  rate.isMultiple(of: 50) else { unavailable(); return }
            self.endCallMicrophone(fallback: true)
            self.callMicrophone = CallMicrophone(id: id, clientID: recipient, rate: rate,
                receive: receive, unavailable: unavailable, isCurrent: isCurrent)
            self.sendJSON(["type": "callMicrophone", "id": id.uuidString, "rate": rate], to: client)
            self.checkCallMicrophone(id)
        }
        return { [weak self] in
            guard let self else { return }
            self.queue.async { [weak self] in
                guard let self, self.callMicrophone?.id == id else { return }
                self.endCallMicrophone(fallback: false)
            }
        }
    }

    private func checkCallMicrophone(_ id: UUID) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let mic = self.callMicrophone, mic.id == id else { return }
            guard mic.isCurrent(), DispatchTime.now().uptimeNanoseconds < mic.deadline else {
                self.endCallMicrophone(fallback: true)
                return
            }
            self.checkCallMicrophone(id)
        }
    }

    private func endCallMicrophone(fallback: Bool) {
        guard let mic = callMicrophone else { return }
        callMicrophone = nil
        if let client = clients[mic.clientID] {
            sendJSON(["type": "callMicrophone", "id": mic.id.uuidString, "rate": 0], to: client)
        }
        if fallback && mic.isCurrent() { mic.unavailable() }
    }

    private func receiveCallMicrophone(_ payload: Data, from client: Client) {
        guard let mic = callMicrophone, client.id == mic.clientID, client.id == primaryBrowser,
              client.microphoneCapable, browserAudio, mic.isCurrent(),
              payload.count == mic.token.count + mic.packetBytes,
              payload.prefix(mic.token.count) == mic.token else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        mic.packetBudget = min(8, mic.packetBudget + Double(now - mic.lastPacketBudgetUpdate) / 20_000_000)
        mic.lastPacketBudgetUpdate = now
        guard mic.packetBudget >= 1 else { return }
        mic.packetBudget -= 1
        mic.deadline = now + 2_000_000_000
        if !mic.receivedAudio {
            mic.receivedAudio = true
            onLog?("Browser call microphone received PCM")
        }
        mic.receive(Data(payload.dropFirst(mic.token.count)))
    }

    // MARK: WebSocket input

    private func handleWebSocketInput(_ client: Client) {
        guard client.buffer.count <= maximumInputBytes else { close(client, reason: CWL("{1} 输入过大，已断开", [String(describing: client.peer)])); return }
        do {
            while let frame = try takeWebSocketFrame(from: &client.buffer) {
                switch frame.opcode {
                case 2: receiveCallMicrophone(frame.payload, from: client)
                case 1: try handleText(String(decoding: frame.payload, as: UTF8.self), client: client)
                case 8: close(client, reason: nil); return
                case 9: sendWebSocket(frame.payload, opcode: 10, to: client)
                case 10: break
                default: throw WebSocketError.unsupportedFrame
                }
            }
        } catch { close(client, reason: CWL("{1} 协议错误：{2}", [String(describing: client.peer), String(describing: error.localizedDescription)])) }
    }

    private func handleText(_ text: String, client: Client) throws {
        let capture = ProjectionTouchCapture()
        guard let data = text.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { throw WebSocketError.invalidJSON }
        switch type {
        case "ready":
            if callMicrophone?.clientID == client.id { endCallMicrophone(fallback: true) }
            if !client.browserReady, let id = object["viewer"] as? String { client.viewerID = UUID(uuidString: id) }
            client.browserReady = true; client.waitingForIDR = true; client.streamStarted = false; client.flow.resetReferenceLoss()
            let webCodecs = object["decoder"] as? String == "webcodecs"
            if webCodecs != client.webCodecs || !client.streamStarted {
                onLog?(CWL("{1} 使用{2}解码", [String(describing: client.peer), String(describing: webCodecs ? CWL(" WebCodecs 低延迟") : CWL(" MSE 兼容"))]))
            }
            client.webCodecs = webCodecs
            client.audioCapable = object["audioClock"] as? Bool == true
            client.microphoneCapable = client.microphoneOriginAllowed && object["callMicrophone"] as? Bool == true
            client.usesAudioClock = browserAudio && client.audioCapable
            if !client.usesAudioClock { client.wantsAudio = false }
            refreshAudioDemand()
            refreshAudioSinkReadiness()
            sendJSON(["type": "audioAvailability", "audio": client.usesAudioClock], to: client)
            sendJSON(["type": "status", "text": CWL("已连接 DerPlay，正在等待关键帧")], to: client)
            replayGOP(to: client)
        case "audio":
            client.wantsAudio = client.usesAudioClock && object["enabled"] as? Bool == true
            refreshAudioDemand()
        case "microphoneUnavailable":
            if let mic = callMicrophone, mic.clientID == client.id, object["id"] as? String == mic.id.uuidString {
                endCallMicrophone(fallback: true)
            }
        case "keyframe":
            // Browser decoder recovery (stall, decode error, buffer trim). The receiver throttles.
            let reason = (object["reason"] as? String).map { String($0.prefix(60)) } ?? CWL("浏览器请求")
            onKeyframeRequest?("\(client.peer)：\(reason)")
        case "playerStats":
            guard client.browserReady, let text = object["text"] as? String else { break }
            let now = Date()
            if let previous = client.playerStatsAt, now.timeIntervalSince(previous) < 2 { break }
            client.playerStats = String(text.prefix(2000)); client.playerStatsAt = now
        case "error", "info":
            // Browser-side diagnostics land in the iPhone log; capped so a page cannot flood it.
            guard client.reportedMessages < 40, let text = object["text"] as? String else { break }
            client.reportedMessages += 1
            onLog?(CWL("浏览器 {1} {2}：{3}", [String(describing: client.peer), String(describing: type == "error" ? CWL("错误") : CWL("信息")), String(describing: text.prefix(300))]))
        case "touches":
            // Every finger this viewer currently holds; fingers missing from the list are released.
            guard let list = object["points"] as? [[String: Any]], list.count <= 10 else { throw WebSocketError.invalidTouch }
            let points = try list.map { item -> TouchPoint in
                guard let id = item["id"] as? Int, let x = item["x"] as? Double, let y = item["y"] as? Double,
                      (0...255).contains(id), x.isFinite, y.isFinite, (0...1).contains(x), (0...1).contains(y) else {
                    throw WebSocketError.invalidTouch
                }
                return TouchPoint(id: id, x: x, y: y)
            }
            guard Set(points.map(\.id)).count == points.count else { throw WebSocketError.invalidTouch }
            guard client.touching || !points.isEmpty else { break }
            client.touching = !points.isEmpty
            emitTouches(points, from: client, capture: capture)
        case "control":
            guard let name = object["name"] as? String, let control = CarPlayControl(rawValue: name) else { break }
            onControl?(control)
        case "display":
            guard client.browserReady else { break }
            // JSON booleans bridge to NSNumber too; they are not numeric evidence.
            func number(_ key: String) -> Double? {
                guard let value = object[key] as? NSNumber, CFGetTypeID(value) == CFNumberGetTypeID(),
                      value.doubleValue.isFinite else { return nil }
                return value.doubleValue
            }
            func int(_ key: String) -> Int? { number(key).flatMap { Int(exactly: $0) } }
            func bool(_ key: String) -> Bool? {
                guard let value = object[key] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
                return value.boolValue
            }
            guard let width = int("w"), let height = int("h"), (160...8192).contains(width), (160...8192).contains(height) else { break }
            let dpr = number("dpr") ?? 1
            func screenDimension(_ key: String) -> Int? {
                int(key).flatMap { (160...16_384).contains($0) ? $0 : nil }
            }
            let display = BrowserDisplay(width: width, height: height,
                screenWidth: screenDimension("sw"), screenHeight: screenDimension("sh"),
                devicePixelRatio: min(max(dpr, 0.5), 5),
                refreshHz: min(max(int("hz") ?? 0, 0), 240),
                supportsH264: bool("h264"),
                pcmFloat32: bool("pcmFloat32"),
                audioRate: number("audioRate").flatMap { $0 > 0 ? $0 : nil },
                audioMaxChannels: int("audioMaxChannels").flatMap { $0 > 0 ? $0 : nil },
                audioCurrentChannels: int("audioCurrentChannels").flatMap { $0 > 0 ? $0 : nil },
                supportsAAC: bool("aac"),
                supportsH265: bool("h265") ?? false, fullscreen: bool("fullscreen") ?? false,
                peer: client.peer)
            onLog?(CWL("{1} 屏幕 {2}×{3}（像素比 {4}，{5} Hz，H.265 {6}解码{7}）", [String(describing: client.peer), String(describing: width), String(describing: height), String(describing: display.devicePixelRatio), String(describing: display.refreshHz), String(describing: display.supportsH265 ? CWL("可") : CWL("不可")), String(describing: display.fullscreen ? CWL("，全屏") : "")]))
            onLog?("Browser H.264 probe: \(display.supportsH264.map { String($0) } ?? "unknown")")
            client.display = display
            refreshAudioDemand()
            client.awaitingDisplay = false
            updatePrimaryDisplay(changed: client.id)
        case "struggling":
            guard client.id == primaryBrowser else { break }
            let reason = (object["reason"] as? String).map { String($0.prefix(40)) } ?? CWL("卡顿")
            let decoder = object["decoder"] as? String == "webcodecs" ? "WebCodecs" : "MSE"
            onStruggling?(client.peer, "\(decoder) \(reason)")
        case "ping":
            let now = ProcessInfo.processInfo.systemUptime
            if client.browserReady, client.id == primaryBrowser,
               client.lastNetworkSampleAt.map({ now - $0 >= 1 }) ?? true {
                client.lastNetworkSampleAt = now
                videoDiagnostics.browserNetwork(rttMicroseconds: object["rttUs"] as? Double,
                                                bufferedBytes: object["bufferedBytes"] as? Int, now: now)
                reportBrowserDiagnostics(now: now)
            }
            // Clock sync: the page estimates the offset to CarWithin's clock for end-to-end latency.
            var reply: [String: Any] = ["type": "pong", "s": Double(Self.nowUs())]
            if let t0 = object["t0"] as? Double, t0.isFinite { reply["t0"] = t0 }
            sendJSON(reply, to: client)
        default:
            break
        }
    }

    // MARK: Video

    private func appendOnQueue(_ accessUnit: Data, codec: VideoCodec, arrivalUs: UInt64, adaptingAt: TimeInterval? = nil, nalRanges: [Range<Int>]? = nil) {
        guard accessUnit.count <= 8 * 1024 * 1024 else {
            if adaptingAt != nil { videoDiagnostics.drop(.invalidInput) }
            return
        }
        let ranges: [Range<Int>]
        do { ranges = try AnnexB.unitRanges(in: accessUnit, reusing: nalRanges) }
        catch {
            if adaptingAt != nil { videoDiagnostics.drop(.invalidInput) }
            onLog?(CWL("浏览器输出忽略了无效视频数据：{1}", [String(describing: error.localizedDescription)])); return }
        if parameters.codec != codec { resetStream(codec: codec, reason: CWL("视频编码已切换为 {1}", [String(describing: codec.displayName)])) }
        var picture: [Range<Int>] = []
        picture.reserveCapacity(ranges.count)
        var changed = false
        var keyframe = false
        var isPicture = false
        do {
            for range in ranges {
                let first = accessUnit[range.lowerBound]
                if codec.parameterSet(firstByte: first) != nil {
                    // Parameter sets are small; keep them independent of the large access-unit buffer.
                    if parameters.absorb(try AnnexB.unit(range, in: accessUnit)) { changed = true }
                    continue
                }
                if codec.isRandomAccess(firstByte: first) { keyframe = true }
                picture.append(range)
                let type = codec.nalType(firstByte: first)
                if codec == .h265 ? type <= 31 : (1...5).contains(type) || (19...21).contains(type) { isPicture = true }
            }
        } catch {
            onLog?(CWL("浏览器输出忽略了无效视频数据：{1}", [String(describing: error.localizedDescription)]))
            return
        }
        if changed, parameters.isComplete {
            let size = parameters.encodedPresentationDimensions()
            observedPictureFormat = .init(codec: codec.displayName, width: size.flatMap { Int(exactly: $0.width) }, height: size.flatMap { Int(exactly: $0.height) })
            let previous = format?.codecString
            do {
                format = try FragmentedMP4.format(parameters: parameters, width: width, height: height, fps: fps)
                decoderRecord = try parameters.decoderConfigurationRecord()
            } catch { onLog?(CWL("浏览器视频格式生成失败：{1}", [String(describing: error.localizedDescription)])); format = nil; decoderRecord = nil }
            gop.removeAll(); gopBytes = 0
            // Raw viewers also need new parameter sets; unlike WebSocket viewers
            // they do not mark streamStarted. Retire them just as on a codec switch.
            for client in Array(clients.values) where (previous != nil && client.streamStarted) || (client.mode == .raw && !client.waitingForIDR) {
                close(client, reason: nil)
            }
            if let format { onLog?(CWL("浏览器视频格式：{1}（{2}）", [String(describing: format.codecString), String(describing: parameters.summary)])) }
        }
        guard !picture.isEmpty else { return }
        reportedStaleBrowserSource = false
        lastPictureUs = Self.nowUs()
        let sample: Data
        do { sample = try AnnexB.lengthPrefixed(picture, in: accessUnit) }
        catch { onLog?(CWL("视频帧转换失败：{1}", [String(describing: error.localizedDescription)])); return }
        let frame = Frame(sample: sample, keyframe: keyframe, arrivalUs: arrivalUs,
                          pictureFormat: isPicture ? (observedPictureFormat ?? .init(codec: codec.displayName, width: nil, height: nil)) : nil)
        if let adaptingAt { videoDiagnostics.record(.adaptation, seconds: ProcessInfo.processInfo.systemUptime - adaptingAt) }
        cache(frame)
        // Share a transient raw representation across admitted raw viewers of
        // this live frame, never retain it in the GOP.
        var rawSample: Data?
        for client in Array(clients.values) { deliver(frame, to: client, rawSample: &rawSample) }
    }

    private func resetStream(codec: VideoCodec, reason: String) {
        observedPictureFormat = nil
        parameters = VideoParameterSets(codec: codec)
        format = nil; decoderRecord = nil; gop.removeAll(); gopBytes = 0
        for client in Array(clients.values) where client.streamStarted || (client.mode == .raw && !client.waitingForIDR) {
            close(client, reason: nil)
        }
        onLog?(reason)
    }

    private func cache(_ frame: Frame) {
        if frame.keyframe { gop.removeAll(); gopBytes = 0 }
        guard !gop.isEmpty || frame.keyframe else { return }
        let size = frame.sample.count
        guard gopBytes + size <= maximumGOPBytes else { gop.removeAll(); gopBytes = 0; return }
        gop.append(frame); gopBytes += size
    }

    private var hasFreshBrowserGOP: Bool {
        guard gop.count <= maximumReplayFrames, let first = gop.first, let last = gop.last else { return false }
        let now = Self.nowUs()
        // Ingress timestamps can precede queue execution. Reject invalid ordering
        // rather than subtracting unsigned timestamps across an inverted boundary.
        guard first.arrivalUs <= last.arrivalUs, last.arrivalUs <= now else { return false }
        return last.arrivalUs - first.arrivalUs <= 750_000 && now - last.arrivalUs <= 1_500_000
    }

    private func replayGOP(to client: Client) {
        guard client.waitingForIDR else { return }
        if !gop.isEmpty, gop.count <= maximumReplayFrames,
           client.mode == .raw || hasFreshBrowserGOP {
            for item in gop {
                var rawSample: Data?
                deliver(item, to: client, rawSample: &rawSample)
            }
            return
        }
        // CarPlay sends a keyframe only at stream start, so a late viewer must ask for one.
        onKeyframeRequest?(CWL("{1} 新连接", [String(describing: client.peer)]))
        let run = generation
        queue.asyncAfter(deadline: .now() + 2.5) { [weak self, weak client] in
            // Fallback if the iPhone ignores forceKeyFrame: start from the cached GOP anyway.
            guard let self, let client, self.generation == run, self.clients[client.id] != nil,
                  client.waitingForIDR else { return }
            if client.mode == .webSocket && !self.hasFreshBrowserGOP {
                if let last = self.lastPictureUs, Self.nowUs() - last >= 5_000_000,
                   !self.reportedStaleBrowserSource {
                    self.reportedStaleBrowserSource = true
                    self.onStaleBrowserSource?()
                }
                return
            }
            guard !self.gop.isEmpty else { return }
            self.onLog?(CWL("{1} 未等到新关键帧，改用缓存画面（{2} 帧）", [String(describing: client.peer), String(describing: self.gop.count)]))
            for item in self.gop {
                var rawSample: Data?
                self.deliver(item, to: client, rawSample: &rawSample)
            }
        }
    }

    /// Binary WebSocket messages carry a 1-byte header so the page knows what it appends:
    /// 2 = initialization segment, 1 = keyframe fragment, 0 = dependent fragment.
    /// WebCodecs viewers get the same first byte, then 8 bytes big-endian arrival time (µs),
    /// then the length-prefixed (AVCC/HVCC) sample.
    private enum BrowserPacket: UInt8 { case delta = 0, keyframe = 1, initialization = 2, audio = 3, timedDelta = 4, timedKeyframe = 5, aac = 6 }

    private static func appendTimestamp(_ timestamp: UInt64, to data: inout Data) {
        withUnsafeBytes(of: timestamp.bigEndian) { data.append(contentsOf: $0) }
    }

    private func deliver(_ frame: Frame, to client: Client, rawSample: inout Data?) {
        let keyframe = frame.keyframe, sample = frame.sample
        guard clients[client.id] != nil else { return }
        if !client.waitingForIDR, (client.mode == .raw || client.streamStarted) {
            switch client.flow.admitVideo(isKeyFrame: keyframe) {
            case .skip:
                videoDiagnostics.drop(.writeBacklog); return
            case .requestKeyFrame:
                videoDiagnostics.drop(.writeBacklog)
                // Never drop a single dependent frame: skip the rest of this GOP and ask for an IDR.
                if client.flow.gaps == 1 || client.flow.gaps % 10 == 0 {
                    onLog?(CWL("{1} 网络跟不上，跳到下一个关键帧（第 {2} 次）", [String(describing: client.peer), String(describing: client.flow.gaps)]))
                }
                onKeyframeRequest?(CWL("{1} 网络积压", [String(describing: client.peer)]))
                return
            case .deliver: break
            @unknown default: return
            }
        }
        switch client.mode {
        case .raw:
            if client.waitingForIDR {
                guard keyframe, parameters.isComplete else { videoDiagnostics.drop(.waitingForKeyframe); return }
            }
            if rawSample == nil { rawSample = frame.rawAnnexB() }
            guard let annexB = rawSample else { videoDiagnostics.drop(.invalidInput); return }
            if client.waitingForIDR {
                client.waitingForIDR = false
                let header = parameters.ordered.reduce(into: Data()) { $0.append(contentsOf: [0, 0, 0, 1]); $0.append($1) }
                send(header + annexB, to: client, videoPicture: true, pictureFormat: frame.pictureFormat)
            } else { send(annexB, to: client, videoPicture: true, pictureFormat: frame.pictureFormat) }
        case .webSocket:
            guard client.browserReady, let format, let decoderRecord else { return }
            if client.waitingForIDR {
                guard keyframe else { videoDiagnostics.drop(.waitingForKeyframe); return }
                client.waitingForIDR = false; client.streamStarted = true
                refreshAudioDemand()
                client.fragmentSequence = 1; client.decodeTime = 0
                var message: [String: Any] = ["type": "format", "codec": format.codecString, "name": parameters.codec.displayName,
                    "width": width, "height": height, "fps": fps, "viewers": viewerCount,
                    "duration": Int(format.sampleDuration), "timescale": Int(format.timescale),
                    "page": BrowserReceiverPage.version, "decoder": client.webCodecs ? "webcodecs" : "mse"]
                if client.webCodecs { message["description"] = decoderRecord.base64EncodedString() }
                sendJSON(message, to: client)
                if !client.webCodecs {
                    sendWebSocket(Data([BrowserPacket.initialization.rawValue]), payload: format.initializationSegment, opcode: 2, to: client)
                }
                report(CWL("{1} 已开始显示 CarPlay（{2}{3}）", [String(describing: client.peer), String(describing: parameters.codec.displayName), String(describing: client.webCodecs ? CWL("，低延迟") : "")]))
            }
            if client.webCodecs {
                var header = Data([keyframe ? BrowserPacket.keyframe.rawValue : BrowserPacket.delta.rawValue])
                Self.appendTimestamp(frame.arrivalUs, to: &header)
                sendWebSocket(header, payload: sample, opcode: 2, to: client, videoPicture: true, pictureFormat: frame.pictureFormat)
                return
            }
            let fragment = FragmentedMP4.fragment(sequence: client.fragmentSequence, decodeTime: client.decodeTime,
                                                   duration: format.sampleDuration, accessUnit: sample, keyframe: keyframe)
            client.fragmentSequence &+= 1; client.decodeTime &+= UInt64(format.sampleDuration)
            let kind: BrowserPacket = client.usesAudioClock
                ? (keyframe ? .timedKeyframe : .timedDelta) : (keyframe ? .keyframe : .delta)
            var header = Data([kind.rawValue])
            if client.usesAudioClock { Self.appendTimestamp(frame.arrivalUs, to: &header) }
            sendWebSocket(header, payload: fragment, opcode: 2, to: client, videoPicture: true, pictureFormat: frame.pictureFormat)
        case .request:
            break
        }
    }

    // MARK: Output

    private func sendJSON(_ object: [String: Any], to client: Client) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        sendWebSocket(data, opcode: 1, to: client)
    }

    private func sendWebSocket(_ payload: Data, opcode: UInt8, to client: Client) {
        sendWebSocket(Data(), payload: payload, opcode: opcode, to: client)
    }

    /// Writes the WebSocket header, the page-level header and the payload into one buffer.
    /// Keeping the media payload separate avoids an extra full-frame Data copy.
    private func sendWebSocket(_ header: Data, payload: Data, opcode: UInt8, to client: Client,
                               videoPicture: Bool = false, pictureFormat: OutputPictureSnapshot.Format? = nil) {
        guard clients[client.id] != nil else { return }
        let length = header.count + payload.count
        var frame = Data(capacity: WebSocketFraming.headerSize(for: length) + length)
        WebSocketFraming.appendHeader(opcode: opcode, payloadLength: length, to: &frame)
        frame.append(header)
        frame.append(payload)
        send(frame, to: client, videoPicture: videoPicture, pictureFormat: pictureFormat)
    }

    private func send(_ data: Data, to client: Client, videoPicture: Bool = false,
                      pictureFormat: OutputPictureSnapshot.Format? = nil) {
        guard clients[client.id] != nil else { return }
        guard client.flow.reserve(bytes: data.count) else {
            if videoPicture { videoDiagnostics.drop(.writeBacklog) }
            close(client, reason: CWL("{1} 读取过慢，已断开", [String(describing: client.peer)])); return
        }
        let submitted = videoPicture ? ProcessInfo.processInfo.systemUptime : nil
        if videoPicture {
            client.pendingVideoBytes += data.count
            videoDiagnostics.backlog(bytes: client.pendingVideoBytes)
        }
        let run = generation
        client.connection.send(content: data, completion: .contentProcessed { [weak self, weak client] error in
            guard let self, let client else { return }
            client.flow.complete(bytes: data.count)
            if let submitted, self.generation == run, self.clients[client.id] === client {
                client.pendingVideoBytes -= data.count
                if error == nil {
                    self.videoDiagnostics.written(bytes: data.count, seconds: ProcessInfo.processInfo.systemUptime - submitted)
                    if let pictureFormat { client.outputPictures.record(pictureFormat) }
                } else {
                    self.videoDiagnostics.drop(.writeFailed)
                }
            }
            if error != nil { self.close(client, reason: nil) }
        })
    }

    private func sendRaw(_ text: String, to client: Client) { send(Data(text.utf8), to: client) }

    private func reject(_ client: Client, status: String) {
        let body = status.hasPrefix("503") ? CWL("最多支持 {1} 台设备同时观看", [String(describing: Self.maximumViewers)]) : CWL("请求不受支持")
        sendHTTP(status: status, contentType: "text/plain; charset=utf-8", body: Data(body.utf8), to: client.connection) { [weak self, weak client] in
            guard let self, let client else { return }; self.close(client, reason: nil)
        }
    }

    private func sendHTTP(status: String, contentType: String, body: Data, to connection: NWConnection,
                          attachment: String? = nil, completion: @escaping () -> Void) {
        let disposition = attachment.map { "Content-Disposition: attachment; filename=\"\($0)\"\r\n" } ?? ""
        var response = Data("HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n\(disposition)\r\n".utf8)
        response.append(body)
        connection.send(content: response, completion: .contentProcessed { _ in completion() })
    }

    // MARK: Lifecycle

    private func updatePrimaryDisplay(changed: UUID? = nil, force: Bool = false) {
        let candidates = clients.values.filter { $0.display != nil }
        let selected: Client?
        if let returningViewer {
            guard let returning = candidates.first(where: { $0.viewerID == returningViewer }) else { return }
            self.returningViewer = nil
            selected = returning
        } else if let primaryBrowser, let current = clients[primaryBrowser] {
            selected = current
        } else {
            selected = candidates.min { $0.browserOrder < $1.browserOrder }
            if let selected, clients.values.contains(where: {
                $0.mode == .webSocket && $0.awaitingDisplay && $0.browserOrder < selected.browserOrder
            }) { return }
        }
        let previous = primaryBrowser
        primaryBrowser = selected?.id
        if previous != primaryBrowser {
            if callMicrophone?.clientID != primaryBrowser { endCallMicrophone(fallback: true) }
            refreshAudioDemand()
        }
        guard force || previous != primaryBrowser || (changed != nil && changed == primaryBrowser) else { return }
        if previous != primaryBrowser, let selected { onLog?(CWL("主接收屏幕：{1}", [String(describing: selected.peer)])) }
        onDisplay?(selected?.display, selected?.viewerID)
    }

    private func emitTouches(_ points: [TouchPoint], from client: Client, capture: ProjectionTouchCapture = .init(isSynthetic: true)) {
        if let onTimedTouches { onTimedTouches(client.id.uuidString, points, capture) }
        else { onTouches?(client.id.uuidString, points) }
    }

    private func close(_ client: Client, reason: String?) {
        guard clients[client.id] != nil else { return }
        client.connection.cancel()
        remove(client, reason: reason)
    }

    private func remove(_ client: Client, reason: String?) {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        if callMicrophone?.clientID == client.id { endCallMicrophone(fallback: true) }
        refreshAudioDemand()
        refreshAudioSinkReadiness()
        if client.mode == .webSocket { updatePrimaryDisplay() }
        if client.touching { emitTouches([], from: client); client.touching = false }
        if let reason { report(reason) }
        else if client.mode != .request { report(CWL("{1} 已断开（剩余 {2} 台）", [String(describing: client.peer), String(describing: viewerCount)])) }
    }

    private func stopOnQueue() {
        observedPictureFormat = nil
        videoDiagnostics.reset()
        endCallMicrophone(fallback: true)
        lastPictureUs = nil
        reportedStaleBrowserSource = false
        externalPictureID = nil
        generation = UUID(); listener?.cancel(); listener = nil
        secureListener?.cancel(); secureListener = nil; securePort = nil
        httpsRoot = nil; browserAudio = false; mapEnabled = false
        lastAudioFormatByStream.removeAll(keepingCapacity: false)
        for client in Array(clients.values) {
            if client.touching { emitTouches([], from: client) }
            client.connection.cancel()
        }
        clients.removeAll()
        refreshAudioDemand()
        refreshAudioSinkReadiness()
        audioReadinessLock.lock(); audioReadinessRun = nil; audioReadinessLock.unlock()
        primaryBrowser = nil; returningViewer = nil; nextBrowserOrder = 0
        parameters = VideoParameterSets(codec: .h264); format = nil; decoderRecord = nil; gop.removeAll(); gopBytes = 0
    }

    private func report(_ message: String) {
        onLog?(message)
        let callback = onState
        DispatchQueue.main.async { callback?(message) }
    }

    // MARK: WebSocket framing

    private struct WebSocketFrame { let opcode: UInt8; let payload: Data }
    private func takeWebSocketFrame(from buffer: inout Data) throws -> WebSocketFrame? {
        guard buffer.count >= 2 else { return nil }
        let first = buffer[buffer.startIndex], second = buffer[buffer.startIndex + 1]
        guard first & 0x80 != 0, first & 0x70 == 0, second & 0x80 != 0 else { throw WebSocketError.unsupportedFrame }
        let opcode = first & 0x0f
        var offset = 2
        var length = Int(second & 0x7f)
        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = Int(buffer[buffer.startIndex + 2]) << 8 | Int(buffer[buffer.startIndex + 3]); offset = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            var value: UInt64 = 0
            for index in 2..<10 { value = (value << 8) | UInt64(buffer[buffer.startIndex + index]) }
            guard value <= UInt64(maximumInputBytes) else { throw WebSocketError.frameTooLarge }
            length = Int(value); offset = 10
        }
        guard length <= maximumInputBytes else { throw WebSocketError.frameTooLarge }
        guard buffer.count >= offset + 4 + length else { return nil }
        let mask = Array(buffer[(buffer.startIndex + offset)..<(buffer.startIndex + offset + 4)])
        offset += 4
        var payload = Data(buffer[(buffer.startIndex + offset)..<(buffer.startIndex + offset + length)])
        payload.withUnsafeMutableBytes { raw in
            guard let bytes = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for index in 0..<length { bytes[index] ^= mask[index & 3] }
        }
        buffer.removeFirst(offset + length)
        return WebSocketFrame(opcode: opcode, payload: payload)
    }

    private enum WebSocketError: LocalizedError {
        case unsupportedFrame, frameTooLarge, invalidJSON, invalidTouch
        var errorDescription: String? {
            switch self {
            case .unsupportedFrame: CWL("不支持的 WebSocket 帧")
            case .frameTooLarge: CWL("WebSocket 帧过大")
            case .invalidJSON: CWL("控制消息不是有效 JSON")
            case .invalidTouch: CWL("触控坐标无效")
            }
        }
    }
}

/// Browser PCM wire format: signed 16-bit little-endian, normalized by 32768.
/// Every decoded Int16 sample is exactly representable in Float32 and round-trips.
enum BrowserPCM16 {
    static func supportsRate(_ rate: Double) -> Bool {
        rate.isFinite && (8000...48000).contains(rate) && rate.rounded(.towardZero) == rate
    }

    /// The wire payload is little-endian PCM16. Only copy a contiguous native
    /// Int16 plane when its byte order and layout already match that payload.
    /// Planar stereo and other layouts must use the existing sample writer.
    static func copyContiguous(_ planes: UnsafePointer<UnsafeMutablePointer<Int16>>,
                               frames: Int, channels: Int, stride: Int, interleaved: Bool,
                               into bytes: UnsafeMutableRawBufferPointer, at offset: Int) -> Bool {
        #if _endian(little)
        guard (1...4096).contains(frames), (1...2).contains(channels),
              stride == channels, interleaved || channels == 1,
              offset >= 0, offset <= bytes.count,
              let destination = bytes.baseAddress else { return false }
        let count = frames * channels * MemoryLayout<Int16>.size
        guard count <= bytes.count - offset else { return false }
        destination.advanced(by: offset).copyMemory(from: UnsafeRawPointer(planes[0]), byteCount: count)
        return true
        #else
        return false
        #endif
    }

    @inline(__always) static func sample<T>(_ planes: UnsafePointer<UnsafeMutablePointer<T>>, frame: Int, channel: Int, stride: Int, interleaved: Bool) -> T {
        interleaved ? planes[0][frame * stride + channel] : planes[channel][frame * stride]
    }

    @inline(__always) static func quantize(_ value: Float) -> Int16 {
        guard value.isFinite else { return 0 }
        let bounded = min(1, max(-1, value))
        return Int16(min(32767, (bounded * 32768).rounded(.toNearestOrAwayFromZero)))
    }
}

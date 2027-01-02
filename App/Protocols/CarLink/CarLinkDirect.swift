import Foundation
import AVFoundation

struct VehiclePCM16 {
    let data: Data
    let sampleRate: UInt32
    let channels: UInt8

    init?(_ buffer: AVAudioPCMBuffer) {
        let format = buffer.format
        let channels = Int(format.channelCount)
        let frames = Int(buffer.frameLength)
        let stride = buffer.stride
        let interleaved = format.isInterleaved
        let ints = buffer.int16ChannelData
        let floats = buffer.floatChannelData
        guard BrowserPCM16.supportsRate(format.sampleRate), (1...2).contains(channels),
              (1...4096).contains(frames), stride == (interleaved ? channels : 1),
              ints != nil || floats != nil else { return nil }
        let sampleCount = frames * channels
        if let ints, interleaved || channels == 1 {
            // iOS is little-endian. Contiguous PCM16 is already in wire order.
            self.data = Data(bytes: ints[0], count: sampleCount * MemoryLayout<Int16>.size)
        } else {
            var pcm = Data(count: sampleCount * MemoryLayout<Int16>.size)
            pcm.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
                var offset = 0
                for frame in 0..<frames {
                    for channel in 0..<channels {
                        let sample: Int16
                        if let ints {
                            sample = BrowserPCM16.sample(ints, frame: frame, channel: channel, stride: stride, interleaved: interleaved)
                        } else if let floats {
                            sample = BrowserPCM16.quantize(BrowserPCM16.sample(floats, frame: frame, channel: channel, stride: stride, interleaved: interleaved))
                        } else { return }
                        let bits = UInt16(bitPattern: sample)
                        bytes[offset] = UInt8(truncatingIfNeeded: bits)
                        bytes[offset + 1] = UInt8(truncatingIfNeeded: bits >> 8)
                        offset += 2
                    }
                }
            }
            self.data = pcm
        }
        self.sampleRate = UInt32(format.sampleRate)
        self.channels = UInt8(channels)
    }

    var formatKey: UInt32 { sampleRate << 8 | UInt32(channels) }
}

final class CarLinkDirect {
    static let isAvailable: Bool = {
        #if CARLINK_DIRECT
        true
        #else
        false
        #endif
    }()

    enum PairingRequest: Equatable {
        case pin
        case replace
    }

    var onState: ((String) -> Void)?
    var onPairing: ((PairingRequest, UUID) -> Void)?
    var onPairingEnded: (() -> Void)?
    var onTouches: (([TouchPoint]) -> Void)?
    var onControl: ((CarPlayControl) -> Void)?
    var onKeyframe: (() -> Void)?

    private let queue: DispatchQueue
    private var outputPictureSessionID = UUID()
    #if CARLINK_DIRECT
    private var session: OpaquePointer?
    private var timer: DispatchSourceTimer?
    private var networkAddress: (() -> String?)?
    private var boundAddress = ""
    private var missingAddressSince: TimeInterval?
    private var nextNetworkCheck: TimeInterval = 0
    private var pollBuffer = [UInt8](repeating: 0, count: 8192)
    private var microphone: (stream: UInt8, owner: UUID, bytes: Int, sink: (Data) -> Void)?
    private var pairingID: UUID?
    private var parameterSets = VideoParameterSets(codec: .h264)
    private var sentFormat = false
    private var sentAACFormat = false
    private var voiceFormats: [UInt8: (owner: UUID, format: UInt32, telephony: Bool)] = [:]
    private var waitingForKeyframe = true
    private var failed = false
    private var openingPairingChannel = true
    private var headUnitAddress = ""
    private var fps = 30
    #endif

    init(queue: DispatchQueue) { self.queue = queue }

    deinit {
        #if CARLINK_DIRECT
        timer?.cancel()
        if let session { cw_clink_close(session) }
        #endif
    }

    func start(headUnit: String, localIP: String, fps: Int,
               currentAddress: @escaping () -> String? = ReceiverConfiguration.wifiIPv4Address) {
        stop()
        outputPictureSessionID = UUID()
        #if CARLINK_DIRECT
        guard currentAddress() == localIP else {
            onState?(CWL("请先加入 CarLink 车机可访问的 Wi-Fi。"))
            return
        }
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            onState?(CWL("无法打开 CarLink 配对存储。"))
            return
        }
        let directory = support.appendingPathComponent("CarLinkDirect", isDirectory: true)
        guard let handle = cw_clink_open(headUnit, localIP, directory.path) else {
            onState?(CWL("CarLink 直连启动失败。"))
            return
        }
        session = handle
        headUnitAddress = headUnit
        boundAddress = localIP
        networkAddress = currentAddress
        self.fps = fps
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(4))
        let run = outputPictureSessionID
        timer.setEventHandler { [weak self] in self?.poll(run: run) }
        self.timer = timer
        timer.resume()
        #else
        onState?(CWL("当前构建未包含 CarLink 直连组件。"))
        #endif
    }

    func stop() {
        #if CARLINK_DIRECT
        timer?.cancel()
        timer = nil
        let retired = session
        let hadPairing = pairingID != nil
        session = nil
        outputPictureSessionID = UUID()
        networkAddress = nil
        boundAddress = ""
        missingAddressSince = nil
        nextNetworkCheck = 0
        microphone = nil
        pairingID = nil
        parameterSets = VideoParameterSets(codec: .h264)
        waitingForKeyframe = true
        sentFormat = false
        sentAACFormat = false
        voiceFormats.removeAll()
        failed = false
        openingPairingChannel = true
        headUnitAddress = ""
        // Invalidate all Swift state before closing or invoking outward callbacks.
        if let retired {
            cw_clink_close(retired)
            if hadPairing { onPairingEnded?() }
            onTouches?([])
        }
        #endif
    }

    func reply(_ value: String, to request: UUID) {
        #if CARLINK_DIRECT
        guard let session, !failed, pairingID == request else { return }
        pairingID = nil
        cw_clink_reply(session, value)
        #endif
    }

    func append(_ unit: Data, codec: VideoCodec) {
        #if CARLINK_DIRECT
        guard let session, !failed, codec == .h264, unit.count <= 2 * 1024 * 1024,
              let nals = try? AnnexB.units(in: unit) else { return }
        var picture: [Data] = []
        var keyframe = false
        for nal in nals {
            if codec.parameterSet(nal) != nil {
                if parameterSets.absorb(nal) {
                    sentFormat = false
                    waitingForKeyframe = true
                }
            } else {
                picture.append(nal)
                keyframe = keyframe || codec.isRandomAccess(nal)
            }
        }
        if !sentFormat, parameterSets.isComplete,
           let config = try? parameterSets.decoderConfigurationRecord() {
            sentFormat = config.withUnsafeBytes { bytes in
                cw_clink_format(session, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, UInt32(fps))
            }
        }
        guard sentFormat, !picture.isEmpty, !waitingForKeyframe || keyframe,
              let bytes = try? AnnexB.lengthPrefixed(picture) else { return }
        let pts = Int64(DispatchTime.now().uptimeNanoseconds / 1_000)
        bytes.withUnsafeBytes { data in
            cw_clink_video(session, data.bindMemory(to: UInt8.self).baseAddress, data.count, pts, keyframe)
        }
        waitingForKeyframe = false
        #endif
    }

    // Read on the receiver queue. Rust reports only complete live RTP unit writes.
    func outputPictureSnapshot() -> OutputPictureSnapshot? {
        #if CARLINK_DIRECT
        guard let session, !failed else { return nil }
        var codec: UInt32 = 0, width: UInt32 = 0, height: UInt32 = 0
        var fps: Double = -1
        guard cw_clink_picture_snapshot(session, &codec, &width, &height, &fps) else {
            return .init(sessionID: outputPictureSessionID, format: nil, fps: nil)
        }
        let name: String
        switch codec {
        case 264: name = "H.264"
        case 265: name = "H.265"
        default: return .init(sessionID: outputPictureSessionID, format: nil, fps: nil)
        }
        return .init(sessionID: outputPictureSessionID,
                     format: .init(codec: name, width: Int(width), height: Int(height)),
                     fps: fps.isFinite && fps >= 0 ? fps : nil)
        #else
        return nil
        #endif
    }

    func appendAAC(_ data: Data, pts: UInt64) {
        #if CARLINK_DIRECT
        guard !data.isEmpty, data.count <= 8184,
              let session, !failed, sentFormat, !waitingForKeyframe else { return }
        if !sentAACFormat {
            cw_clink_aac_format(session)
            sentAACFormat = true
        }
        data.withUnsafeBytes { bytes in
            cw_clink_aac(session, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, Int64(pts))
        }
        #endif
    }

    func appendVoice(_ pcm: VehiclePCM16, stream: UInt8, owner: UUID, telephony: Bool, pts: UInt64) {
        #if CARLINK_DIRECT
        guard let session, !failed else { return }
        if let voice = voiceFormats[stream], voice.owner != owner {
            stopVoice(stream, owner: voice.owner)
        }
        if voiceFormats[stream]?.format != pcm.formatKey || voiceFormats[stream]?.telephony != telephony {
            cw_clink_voice_format(session, UInt32(stream), pcm.sampleRate, pcm.channels, telephony)
            voiceFormats[stream] = (owner, pcm.formatKey, telephony)
        }
        pcm.data.withUnsafeBytes { bytes in
            cw_clink_voice_packet(session, UInt32(stream), bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, Int64(pts))
        }
        #endif
    }

    func stopVoice(_ stream: UInt8, owner: UUID) {
        #if CARLINK_DIRECT
        guard let session, voiceFormats[stream]?.owner == owner else { return }
        voiceFormats.removeValue(forKey: stream)
        cw_clink_voice_format(session, UInt32(stream), 0, 0, false)
        #endif
    }

    func requestMic(_ stream: UInt8, owner: UUID, rate: Int, sink: ((Data) -> Void)?) {
        #if CARLINK_DIRECT
        guard let session, !failed, (8000...48000).contains(rate), rate.isMultiple(of: 50) else { return }
        guard sink != nil || microphone?.owner == owner else { return }
        microphone = sink.map { (stream, owner, rate / 50 * 2, $0) }
        cw_clink_request_mic(session, UInt32(stream), sink == nil ? 0 : UInt32(rate))
        #endif
    }

    #if CARLINK_DIRECT
    // The timer is owned by the receiver queue. Check the actual bound address
    // at most once per second, not for every media frame. Never guess a new peer.
    private func networkIsValid(now: TimeInterval) -> Bool {
        guard now >= nextNetworkCheck else { return true }
        nextNetworkCheck = now + 1
        if let address = networkAddress?() {
            missingAddressSince = nil
            return address == boundAddress
        }
        if missingAddressSince == nil { missingAddressSince = now }
        return now - (missingAddressSince ?? now) < 3
    }

    private func poll(run: UUID) {
        guard outputPictureSessionID == run, let session else { return }
        guard networkIsValid(now: ProcessInfo.processInfo.systemUptime) else {
            stop()
            onState?(CWL("请先加入 CarLink 车机可访问的 Wi-Fi。"))
            return
        }
        for _ in 0..<32 {
            let size = pollBuffer.withUnsafeMutableBufferPointer { buffer in
                cw_clink_poll(session, buffer.baseAddress, buffer.count)
            }
            guard size > 0 else { return }
            guard let json = (try? JSONSerialization.jsonObject(with: Data(pollBuffer.prefix(size)))) as? [String: Any]
            else { continue }
            handle(json)
            guard outputPictureSessionID == run, self.session == session else { return }
        }
    }

    private func handle(_ event: [String: Any]) {
        // A terminal failure must not deliver queued controls, mic data, or
        // pairing prompts while the native lifecycle is winding down.
        if failed && !(event["type"] as? String == "state" && event["value"] as? String == "Ended") { return }
        switch event["type"] as? String {
        case "mic":
            guard let microphone, event["stream"] as? Int == Int(microphone.stream),
                  let bytes = event["data"] as? [UInt8], bytes.count == microphone.bytes else { return }
            microphone.sink(Data(bytes))
        case "keyframe":
            waitingForKeyframe = true
            onKeyframe?()
        case "touch":
            guard let points = event["points"] as? [[Double]] else { return }
            onTouches?(points.compactMap { point in
                guard point.count == 3 else { return nil }
                return TouchPoint(id: Int(point[0]), x: point[1], y: point[2])
            })
        case "key":
            let keys: [CarPlayControl] = [.home, .back, .select, .knobPrevious, .knobNext, .knobPrevious,
                                           .knobNext, .playPause, .next, .previous, .siri, .hookSwitch]
            if let code = event["code"] as? Int, keys.indices.contains(code) { onControl?(keys[code]) }
        case "pin", "confirm":
            let id = UUID()
            pairingID = id
            onPairing?((event["type"] as? String) == "pin" ? .pin : .replace, id)
        case "pin-incorrect":
            failed = true
            onState?(CWL("CarLink 配对码不正确。"))
        case "error":
            failed = true
            if let message = event["message"] as? String {
                if openingPairingChannel, message.contains("(os error \(ECONNREFUSED))") {
                    onState?(CWL("CarLink 配对端口被拒绝（{1}:57209，错误 61）。请确认车机已在当前 Wi-Fi 开启 CarLink。", [headUnitAddress]))
                } else if openingPairingChannel, message == "connect timeout" {
                    onState?(CWL("连接 CarLink 超时（{1}:57209）。请核对当前 Wi-Fi 和车机 IP。", [headUnitAddress]))
                } else {
                    onState?(CWL("CarLink 直连失败：{1}", [message]))
                }
            }
        case "state":
            switch event["value"] as? String {
            case "Connecting": onState?(CWL("正在连接 CarLink 车机…"))
            case "Authenticating":
                onState?(CWL("正在连接 CarLink 配对端口（{1}:57209）…", [headUnitAddress]))
            case "Negotiating":
                openingPairingChannel = false
                onState?(CWL("正在协商 CarLink 投屏…"))
            case "Playing":
                waitingForKeyframe = true
                onKeyframe?()
                onState?(CWL("CarLink 投屏会话已建立。"))
            case "Ended":
                let report = !failed
                stop()
                if report { onState?(CWL("CarLink 会话已结束。")) }
            default: break
            }
        default: break
        }
    }
    #endif
}

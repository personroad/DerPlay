// OXP-Wire v0 adapter for the OpenXPlay oxp-clink relay.
// https://github.com/OpenXPlay/OpenXPlay-Stream
import Foundation
import Network
import CoreMedia

final class CarLinkRelay {
    private let queue: DispatchQueue
    private var connection: NWConnection?
    private var input = Data()
    private var ready = false
    private var waitingForKeyframe = true
    private var sentFormat = false
    private var sentAACFormat = false
    private var microphone: (stream: UInt8, owner: UUID, rate: Int, sink: (Data) -> Void)?
    private var voiceFormats: [UInt8: (owner: UUID, format: UInt32, telephony: Bool)] = [:]
    private var audioSequence: UInt32 = 0
    private var pendingBytes = 0
    private var sequence: UInt32 = 0
    private var parameterSets = VideoParameterSets(codec: .h264)
    private var fps = 30
    private let maximumQueuedBytes = 2 * 1024 * 1024
    var onState: ((String) -> Void)?
    var onTouches: (([TouchPoint]) -> Void)?
    var onControl: ((CarPlayControl) -> Void)?
    var onKeyframe: (() -> Void)?

    init(queue: DispatchQueue) { self.queue = queue }

    func start(host: String, port: UInt16, fps: Int) {
        stop()
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return }
        self.fps = fps
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let candidate = NWConnection(host: NWEndpoint.Host(host), port: endpointPort,
                                     using: NWParameters(tls: nil, tcp: tcp))
        connection = candidate
        onState?(CWL("正在连接 CarLink 中继…"))
        candidate.stateUpdateHandler = { [weak self, weak candidate] state in
            guard let self, let candidate, self.connection === candidate else { return }
            switch state {
            case .ready:
                self.sendJSON(["type": "hello", "version": 0, "role": "producer", "name": "DerPlay", "client": "default"])
                self.receive(candidate)
            case .failed(let error):
                self.fail(CWL("CarLink 中继连接失败：{1}", [String(describing: error.localizedDescription)]))
            default: break
            }
        }
        candidate.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 8) { [weak self, weak candidate] in
            guard let self, let candidate, self.connection === candidate, !self.ready else { return }
            self.fail(CWL("连接 CarLink 中继超时，请检查中继地址及运行状态。"))
        }
    }

    func append(_ unit: Data, codec: VideoCodec) {
        guard connection != nil, unit.count <= maximumQueuedBytes,
              codec == .h264, let nals = try? AnnexB.units(in: unit) else { return }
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
        guard ready, parameterSets.isComplete, !picture.isEmpty, !waitingForKeyframe || keyframe,
              let bytes = try? AnnexB.lengthPrefixed(picture) else { return }
        if pendingBytes + bytes.count + 28 > maximumQueuedBytes {
            waitingForKeyframe = true
            return
        }
        if !sentFormat {
            guard let config = try? parameterSets.decoderConfigurationRecord(),
                  let codecString = try? parameterSets.codecString(),
                  let dimensions = displayDimensions() else { return }
            sendJSON(["type": "video-format", "screen": 0, "format": [
                "codec": "H264", "codecString": codecString,
                "config": config.base64EncodedString(), "fpsHint": fps,
                "width": Int(dimensions.width.rounded()), "height": Int(dimensions.height.rounded())
            ]])
            sentFormat = true
        }
        let now = DispatchTime.now().uptimeNanoseconds / 1000
        var payload = Data([1, 0, keyframe ? 1 : 0, 0])
        appendLE(sequence, to: &payload)
        appendLE(now, to: &payload)
        appendLE(now, to: &payload)
        payload.append(bytes)
        sequence &+= 1
        waitingForKeyframe = false
        send(payload)
    }

    func appendAAC(_ data: Data, pts: UInt64) {
        guard !data.isEmpty, data.count <= 8184,
              ready, sentFormat, !waitingForKeyframe,
              pendingBytes + data.count + 28 <= maximumQueuedBytes else { return }
        if !sentAACFormat {
            sendJSON(["type": "audio-format", "stream": 0, "format": [
                "role": "MEDIA", "codec": "AAC_LC", "sampleRate": 48000,
                "channels": 2, "config": Data([0x11, 0x90]).base64EncodedString()
            ]])
            sentAACFormat = true
        }
        var payload = Data([2, 0, 0, 0])
        appendLE(audioSequence, to: &payload)
        appendLE(pts, to: &payload)
        appendLE(DispatchTime.now().uptimeNanoseconds / 1000, to: &payload)
        payload.append(data)
        audioSequence &+= 1
        send(payload)
    }

    func appendVoice(_ pcm: VehiclePCM16, stream: UInt8, owner: UUID, telephony: Bool, pts: UInt64) {
        guard ready, pendingBytes + pcm.data.count + 28 <= maximumQueuedBytes else { return }
        if let voice = voiceFormats[stream], voice.owner != owner {
            stopVoice(stream, owner: voice.owner)
        }
        if voiceFormats[stream]?.format != pcm.formatKey || voiceFormats[stream]?.telephony != telephony {
            sendJSON(["type": "audio-format", "stream": stream, "format": [
                "role": telephony ? "TELEPHONY" : "VOICE", "codec": "PCM_S16LE",
                "sampleRate": pcm.sampleRate, "channels": pcm.channels
            ]])
            voiceFormats[stream] = (owner, pcm.formatKey, telephony)
        }
        var payload = Data([2, stream, 0, 0])
        appendLE(audioSequence, to: &payload)
        appendLE(pts, to: &payload)
        appendLE(DispatchTime.now().uptimeNanoseconds / 1000, to: &payload)
        payload.append(pcm.data)
        audioSequence &+= 1
        send(payload)
    }

    func stopVoice(_ stream: UInt8, owner: UUID) {
        guard ready, voiceFormats[stream]?.owner == owner else { return }
        voiceFormats.removeValue(forKey: stream)
        sendJSON(["type": "audio-format", "stream": stream, "format": NSNull()])
    }

    func requestMic(_ stream: UInt8, owner: UUID, rate: Int, sink: ((Data) -> Void)?) {
        guard (8000...48000).contains(rate), rate.isMultiple(of: 50) else { return }
        guard sink != nil || microphone?.owner == owner else { return }
        microphone = sink.map { (stream, owner, rate, $0) }
        if ready { sendMicRequest(stream, rate: sink == nil ? nil : rate) }
    }

    private func sendMicRequest(_ stream: UInt8, rate: Int?) {
        let request: Any
        if let rate {
            request = ["codec": "PCM_S16LE", "sampleRate": rate, "channels": 1, "frameMs": 20] as [String: Any]
        } else { request = NSNull() }
        sendJSON(["type": "mic", "stream": stream, "request": request])
    }

    private func displayDimensions() -> CGSize? {
        let units = parameterSets.ordered.map { $0 as NSData }
        let pointers = units.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        var description: CMVideoFormatDescription?
        let status = withExtendedLifetime(units) {
            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault, parameterSetCount: pointers.count,
                parameterSetPointers: pointers, parameterSetSizes: units.map(\.length),
                nalUnitHeaderLength: 4, formatDescriptionOut: &description)
        }
        guard status == noErr, let description else { return nil }
        return CMVideoFormatDescriptionGetPresentationDimensions(description, usePixelAspectRatio: false, useCleanAperture: true)
    }

    func stop() {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        if connection != nil { onTouches?([]) }
        connection = nil
        input.removeAll()
        ready = false; waitingForKeyframe = true; sentFormat = false
        pendingBytes = 0; sequence = 0
        audioSequence = 0
        voiceFormats.removeAll()
        microphone = nil
        sentAACFormat = false
        parameterSets = VideoParameterSets(codec: .h264)
    }

    private func fail(_ message: String) {
        stop()
        onState?(message)
    }

    private func receive(_ candidate: NWConnection) {
        candidate.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak candidate] bytes, _, done, error in
            guard let self, let candidate, self.connection === candidate else { return }
            if let bytes { self.input.append(bytes) }
            while self.input.count >= 4 {
                let size = self.input.prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
                guard (1...65_536).contains(size) else { self.fail(CWL("CarLink 中继消息长度无效")); return }
                guard self.input.count >= 4 + size else { break }
                let body = Data(self.input.dropFirst(4).prefix(size))
                self.input.removeFirst(4 + size)
                self.handle(body)
                guard self.connection === candidate else { return }
            }
            if done || error != nil { self.fail(CWL("CarLink 中继已断开。请启动中继后重新开始 CarPlay。")) }
            else { self.receive(candidate) }
        }
    }

    private func handle(_ message: Data) {
        if message.first == 123,
           let json = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any],
           let type = json["type"] as? String {
            if !ready {
                guard type == "hello", json["version"] as? Int == 0, json["role"] as? String == "consumer" else {
                    fail(CWL("CarLink 中继握手无效")); return
                }
                ready = true
                sendJSON(["type": "session", "session": ["id": "1", "phase": "ACTIVE"]])
                if let microphone { sendMicRequest(microphone.stream, rate: microphone.rate) }
                onState?(CWL("中继已连接，等待车机配对或投屏。"))
                onKeyframe?()
            } else if type == "keyframe" || type == "restart" {
                waitingForKeyframe = true
                onKeyframe?()
            } else if type == "error" {
                let detail = (json["message"] as? String).map { String($0.prefix(100)) } ?? CWL("请查看中继日志")
                fail(CWL("CarLink 中继出错：{1}", [String(describing: detail)]))
            }
            return
        }
        guard ready, message.count >= 24, message[3] == 0 else { return }
        if message[0] == 3 {
            guard let microphone, message[1] == microphone.stream,
                  message.count == 24 + microphone.rate / 50 * 2 else { return }
            microphone.sink(Data(message.dropFirst(24)))
            return
        }
        guard message[1] == 0 else { return }
        let payload = Array(message.dropFirst(24))
        switch message[0] {
        case 16:
            guard let count = payload.first, count <= 10, payload.count == 1 + Int(count) * 6 else { return }
            var points: [TouchPoint] = []
            var ids = Set<UInt8>()
            for offset in stride(from: 1, to: payload.count, by: 6) {
                let id = payload[offset]
                guard id < 10, ids.insert(id).inserted, payload[offset + 1] <= 1 else { return }
                guard payload[offset + 1] == 1 else { continue }
                func coordinate(_ index: Int) -> Double {
                    Double(UInt16(payload[index]) | UInt16(payload[index + 1]) << 8) / 65535
                }
                points.append(TouchPoint(id: Int(id), x: coordinate(offset + 2), y: coordinate(offset + 4)))
            }
            onTouches?(points)
        case 17:
            let keys: [CarPlayControl] = [.home, .back, .select, .knobPrevious, .knobNext, .knobPrevious,
                                          .knobNext, .playPause, .next, .previous, .siri, .hookSwitch]
            if payload.count == 3, payload[1] == 0, payload[2] == 1, Int(payload[0]) < keys.count {
                onControl?(keys[Int(payload[0])])
            }
        default: break
        }
    }

    private func sendJSON(_ json: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: json) { send(data) }
    }

    private func send(_ payload: Data) {
        guard let candidate = connection else { return }
        var wire = Data()
        appendLE(UInt32(payload.count), to: &wire)
        wire.append(payload)
        let count = wire.count
        pendingBytes += count
        candidate.send(content: wire, completion: .contentProcessed { [weak self, weak candidate] error in
            guard let self, let candidate, self.connection === candidate else { return }
            let previouslyQueued = self.pendingBytes
            self.pendingBytes -= count
            if let error { self.fail(CWL("CarLink 中继发送失败：{1}", [String(describing: error.localizedDescription)])) }
            else if self.waitingForKeyframe && (self.pendingBytes == 0 ||
                        previouslyQueued >= self.maximumQueuedBytes / 2 && self.pendingBytes < self.maximumQueuedBytes / 2) {
                self.onKeyframe?()
            }
        })
    }

    private func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}

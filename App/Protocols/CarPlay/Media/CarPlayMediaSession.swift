// SPDX-License-Identifier: GPL-3.0-or-later
// Native event/video session adapted from PlayPort's AirPlaySession and media engine.
import Foundation
import CoreFoundation
#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif
import CryptoKit
import AVFoundation

final class CarPlayMediaSession {
    /// Shared by media instances on one pair-verified RTSP connection, including full TEARDOWN.
    final class VerifiedMediaStreams {
        enum Refusal: Error { case reusedID, exhausted }
        private var screenIDs: Set<UInt64> = []
        private var eventAccepted = false
        func claimEvent() -> Bool {
            guard !eventAccepted else { return false }
            eventAccepted = true
            return true
        }
        func checkScreenID(_ id: UInt64, reserving pending: Set<UInt64> = []) throws {
            guard !screenIDs.contains(id), !pending.contains(id) else { throw Refusal.reusedID }
            // Bound storage per verified control session without evicting retired IDs.
            guard screenIDs.count + pending.count < 4096 else { throw Refusal.exhausted }
        }
        func rememberScreenID(_ id: UInt64) { screenIDs.insert(id) }
    }
    private let queue: DispatchQueue
    private let verifiedStreams: VerifiedMediaStreams?
    private let tracksOpeningPicture: Bool
    private let useUptimeClock: Bool
    private let secret: SymmetricKey
    private let peerAddress: String
    private let listenerFactory: (() throws -> MediaTCPListener)?
    private var eventListener: MediaTCPListener?
    // Protocol reference: xmz28/DiPlay-Android 43963bb, CarPlayClusterDisplay.
    static let mapUUID = "b7e6c5a0-2222-4000-8000-000000000002"
    private var mapListener: MediaTCPListener?
    private var mapConnection: MediaTCPConnection?
    private var mapID: UInt64?
    private var lastMapRequest = -Double.infinity
    var browserScreens: BrowserScreenRouter?
    var onResumeBrowserMain: (() -> Void)?
    private var videoListener: MediaTCPListener?
    private var event: MediaTCPConnection?
    private var video: MediaTCPConnection?
    private var timing: MediaTiming?
    private var audio: [Int: CarPlayAudio] = [:]
    // Diagnostic metadata only; never consulted for media routing or audio focus.
    // Snapshot supplied by the current control request; each new screen captures
    // it at installation. A later /info cannot rewrite that screen's evidence.
    var setupDeclarationEvidence: CarPlaySetupDeclarationEvidence?
    private var audioRoleEvidence: [Int: String] = [:]
    var audioEvidenceEnabled = false
    var carLifeVoiceEvidenceEnabled = false
    var acceptedAudioEvidence: [ReceiverAudioStreamEvidence] {
        audio.values.compactMap { $0.audioEvidence }.sorted { $0.stream < $1.stream }
    }
    private var hadAudio = false
    private let interruptionGate = MediaAudioInterruptionGate()
    private let audioEnabled: Bool
    private let hevc: Bool
    private let audioPolicy: any ProjectionAudioPolicy
    private var eventCipher: ControlCipher?
    private var eventParser = RTSPParser(allowResponses: true)
    private var screen: ScreenStream?
    private var screenConnectionID: UInt64?
    private var cseq = 0
    private var videoPackets = 0
    private var videoBytes = 0
    private(set) var videoSourceID: UUID?
    private(set) var videoSourceActive = false
    var onLog: ((String) -> Void)?
    var onNativePCMFormat: ((AVAudioFormat) -> Void)?
    var prefersNativePCM16 = false
    var vehicleMicRequest: ((Int, Int, UUID, ((Data) -> Void)?, (() -> Void)?) -> Void)?
    var vehicleVoiceSink: ((Int, String, UUID) -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)?
    var vehicleCallPlaybackSink: (() -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)?
    var usesCallMicForSiri = false
    var prefersSystemVoiceFallback = false
    var vehicleMicAdmission: (() -> Bool)?
    // Non-nil only for standard CarLife/generic EasyConn, scoped to this control session.
    var nativeAccessoryInputSuppressed: (() -> Bool)?
    var vehicleCallMicSource: ((Int) -> CarPlayCallMicSource?)?
    var compatibleMediaAAC: ((Data, UInt64, Int) -> Bool)?
    var scopedAudioRetired: (() -> Void)?
    var scopedDecodedAudio: ((ReceiverAudioSetupLifetime, AVAudioPCMBuffer, UInt64) -> Void)?
    var scopedCompatibleAAC: ((ReceiverAudioSetupLifetime, Data, UInt64, Int) -> Bool)?
    var scopedVehicleVoiceSink: ((ReceiverAudioSetupLifetime, String, UUID) -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)?
    var onMediaAAC48: ((Data, UInt64) -> Void)?
    var onBrowserAudio: ((Int, AVAudioPCMBuffer, UInt64) -> Void)?
    var onVideo: ((Data, VideoCodec) -> Void)?
    /// Queue-confined source lifecycle. No timer: a quiet TCP stream can be a static page.
    /// Consumers opt in; existing output transports keep their current stop policies.
    var onVideoSourceState: ((UUID, Bool) -> Void)?
    var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)?
    init(queue: DispatchQueue, secret: SymmetricKey, peerAddress: String, audioEnabled: Bool, hevc: Bool,
         audioPolicy: any ProjectionAudioPolicy, verifiedStreams: VerifiedMediaStreams? = nil, tracksOpeningPicture: Bool = false, useUptimeClock: Bool = false,
         listenerFactory: (() throws -> MediaTCPListener)? = nil) {
        self.useUptimeClock = useUptimeClock
        self.queue = queue; self.secret = secret; self.peerAddress = peerAddress
        self.listenerFactory = listenerFactory
        self.audioEnabled = audioEnabled; self.hevc = hevc; self.audioPolicy = audioPolicy
        self.verifiedStreams = verifiedStreams
        self.tracksOpeningPicture = verifiedStreams != nil || tracksOpeningPicture
    }
    var showingExternalMap: Bool { browserScreens?.showingMap == true }
    var externalMapEnabled: Bool { browserScreens != nil }
    var externalVideoSourceID: UUID? { browserScreens?.sourceID }
    var onExternalVideoSourceState: ((UUID, Bool) -> Void)?
    func enableExternalMap(output: @escaping (Data, VideoCodec, Bool, Bool) -> Void,
                           resumeMain: @escaping () -> Void) {
        guard verifiedStreams != nil else { return }
        guard browserScreens == nil else { return }
        browserScreens = BrowserScreenRouter(output: output, sourceState: { [weak self] id, active in
            self?.onExternalVideoSourceState?(id, active)
        })
        onResumeBrowserMain = resumeMain
    }
    private enum StreamRequest {
        case audio(type: NSNumber, connectionID: NSNumber, format: ReceiverAudioFormat, fields: [String: Any])
        case screen(type: Int, id: UInt64)
    }

    private func integer(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID() else { return nil }
        switch String(cString: number.objCType) {
        case "c", "C", "s", "S", "i", "I", "l", "L", "q", "Q": return number
        default: return nil
        }
    }

    /// Validate the whole request before changing any live stream or claiming a new cipher ID.
    /// A malformed/unsupported member still fails the entire SETUP, not a partial-success reply.
    private func preflightStreams(_ streams: [[String: Any]]) throws -> [StreamRequest] {
        var requests: [StreamRequest] = []
        var pendingIDs: Set<UInt64> = []
        var mainID = videoListener == nil ? nil : screenConnectionID
        var secondaryID = mapListener == nil ? nil : mapID
        for stream in streams {
            guard let type = integer(stream["type"]) else { throw ProtocolError.malformed(CWL("媒体流类型")) }
            onLog?(CWL("已请求媒体流 {1}，音频格式 {2}", [String(describing: type), String(describing: (stream["audioFormat"] as? NSNumber)?.stringValue ?? CWL("无"))]))
            if [100, 101, 102].contains(type.intValue), audioEnabled {
                guard eventListener != nil, let connectionID = integer(stream["streamConnectionID"]),
                      let bits = integer(stream["audioFormat"]) else { throw ProtocolError.malformed(CWL("音频 SETUP 字段")) }
                let format = try ReceiverAudioFormat(bits: bits.uint64Value)
                requests.append(.audio(type: type, connectionID: connectionID, format: format, fields: stream))
                continue
            }
            guard type.intValue == 110 || (type.intValue == 111 && browserScreens != nil && verifiedStreams != nil),
                  let connectionID = stream["streamConnectionID"] as? NSNumber,
                  verifiedStreams == nil || integer(connectionID) != nil else {
                throw ProtocolError.malformed(CWL("不支持的媒体流类型 {1}", [String(describing: type)]))
            }
            guard eventListener != nil else { throw ProtocolError.malformed(CWL("初始 SETUP 前请求了屏幕流")) }
            let id = connectionID.uint64Value
            if let verifiedStreams {
                // Mirror SETUP's live same-screen idempotence; a second screen may not
                // reuse this ID, and a replacement retires its previous ID even in one batch.
                let currentID = type.intValue == 111 ? secondaryID : mainID
                if currentID != id {
                    try verifiedStreams.checkScreenID(id, reserving: pendingIDs)
                    pendingIDs.insert(id)
                    if type.intValue == 111 { secondaryID = id } else { mainID = id }
                }
            }
            requests.append(.screen(type: type.intValue, id: id))
        }
        return requests
    }

    func setup(_ data: Data) throws -> Data {
        guard let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ProtocolError.malformed(CWL("SETUP 属性列表"))
        }
        onLog?(CWL("SETUP 字段：{1}", [String(describing: values.keys.sorted().joined(separator: ", "))]))
        if let rawStreams = values["streams"] {
            guard let streams = rawStreams as? [[String: Any]] else { throw ProtocolError.malformed(CWL("SETUP 属性列表")) }
            return try setupStreams(preflightStreams(streams))
        }
        guard eventListener == nil else { throw ProtocolError.malformed(CWL("重复的初始 SETUP")) }
        let timingPort: Int
        if let rawTimingPort = values["timingPort"] {
            guard let port = integer(rawTimingPort), (0...65535).contains(port.intValue) else {
                throw ProtocolError.malformed(CWL("时钟同步端口"))
            }
            timingPort = port.intValue
        } else { timingPort = 0 }
        let listener = try makeMediaListener()
        let timing = try MediaTiming(queue: queue, peerAddress: peerAddress, peerPort: UInt16(timingPort), useUptimeClock: useUptimeClock,
            malformedPeer: { ProtocolError.malformed(CWL("时钟同步对端地址")) })
        var features = hevc ? ["hevc", "viewAreas"] : ["viewAreas"]
        if browserScreens != nil && verifiedStreams != nil { features.append("altScreen") }
        let response: [String: Any] = ["eventPort": listener.port, "timingPort": timing.port, "enabledFeatures": features]
        let reply = try PropertyListSerialization.data(fromPropertyList: response, format: .binary, options: 0)
        self.timing = timing
        eventListener = listener
        if useUptimeClock {
            onLog?("本机 iOS 16 对时采用系统运行时间")
            timing.onClockMapped = { [weak self] in self?.onLog?("本机 iOS 16 已完成首次对时") }
        }
        listener.onConnection = { [weak self, weak listener] connection in
            guard let self, let listener, self.eventListener === listener else { connection.stop(); return }
            self.acceptEvent(connection)
        }
        if let proposed = values["features"] as? [String] {
            onLog?(CWL("iPhone 提议的会话功能：{1}", [String(describing: proposed.joined(separator: ", "))]))
        }
        onLog?(CWL("事件/时钟同步监听器已就绪：{1}/{2}", [String(describing: listener.port), String(describing: timing.port)]))
        return reply
    }

    /// Stage the ports and reply before replacing streams. If a bind or codec
    /// fails, staged sockets are released without claiming any live stream.
    private func setupStreams(_ requests: [StreamRequest]) throws -> Data {
        var replies: [[String: Any]] = []
        var install: [() -> Void] = []
        var main = (id: screenConnectionID, listener: videoListener)
        var secondary = (id: mapID, listener: mapListener)
        for request in requests {
            switch request {
            case let .audio(type, connectionID, format, fields):
                let streamType = type.intValue
                let requestedMicrophone = audioPolicy.microphone(streamType: streamType,
                    audioType: fields["audioType"] as? String ?? "", inputRequested: (fields["input"] as? Bool) == true,
                    dataPort: (fields["dataPort"] as? NSNumber)?.intValue, isAAC: format.isAAC, channels: Int(format.channels))
                let suppressAccessoryInput = nativeAccessoryInputSuppressed?() == true
                let microphone = suppressAccessoryInput ? ProjectionMicrophoneDecision(requested: requestedMicrophone.requested,
                    privatePlayback: requestedMicrophone.privatePlayback, capturePort: nil) : requestedMicrophone
                if suppressAccessoryInput && requestedMicrophone.requested {
                    onLog?("CarPlay native input mismatch: peer still requests accessory input; no admitted vehicle capture; native route renegotiation unverified")
                }
                let mediaAAC = streamType == 102 && format.isAAC && format.sampleRate == 48000 && format.channels == 2 &&
                    !microphone.privatePlayback && !microphone.requested ? onMediaAAC48 : nil
                let setupLifetime = ReceiverAudioSetupLifetime(stream: streamType, connectionID: connectionID.uint64Value,
                    codec: format.name, sampleRate: format.sampleRate, channels: Int(format.channels),
                    onRetire: scopedAudioRetired)
                let scopedAAC: ((Data, UInt64, Int) -> Bool)? = scopedCompatibleAAC.map { sink in
                    { bytes, stamp, rate in
                        // A retired stream must not request a PCM fallback.
                        guard setupLifetime.isCurrent else { return true }
                        return sink(setupLifetime, bytes, stamp, rate)
                    }
                }
                let compatibleAAC = streamType == 102 && format.isAAC && format.channels == 2 &&
                    [44100, 48000].contains(format.sampleRate) && !microphone.privatePlayback &&
                    !microphone.requested && mediaAAC == nil ? (scopedAAC ?? compatibleMediaAAC) : nil
                let output = try CarPlayAudio(secret: secret, peerAddress: peerAddress,
                    connectionID: connectionID.uint64Value, format: format, streamType: streamType, microphonePort: microphone.capturePort,
                    aacPassthrough: mediaAAC != nil, compatibleAAC: compatibleAAC != nil, prefersNativePCM16: prefersNativePCM16, playbackFlow: audioPolicy.makePlaybackFlow(), interruptionGate: interruptionGate,
                    holdsBackgroundAudioSession: { [audioPolicy] in audioPolicy.holdsBackgroundAudioSession() })
                output.setupLifetime = setupLifetime
                let voiceType = (fields["audioType"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let isCall = streamType == 100 && voiceType == "telephony"
                let isSiri = streamType == 100 && voiceType == "speechrecognition"
                let privateVehicleVoice = isCall || isSiri
                let nativeRouteOnly = privateVehicleVoice && nativeAccessoryInputSuppressed != nil
                if privateVehicleVoice && nativeAccessoryInputSuppressed != nil {
                    let flag = (fields["input"] as? Bool).map { String($0) } ?? "absent"
                    onLog?("CarPlay native route evidence role=\(voiceType) inputFlag=\(flag) peerPortPresent=\(((fields["dataPort"] as? NSNumber)?.intValue ?? 0) > 0) accessoryCaptureSuppressed=\(suppressAccessoryInput); actual OS microphone unknown")
                }
                // One owner for this negotiated voice stream, including its paired CarLife playback and capture.
                let voiceOwner = UUID()
                let scopedVoice = (!microphone.privatePlayback || privateVehicleVoice) ? scopedVehicleVoiceSink?(setupLifetime, voiceType, voiceOwner) : nil
                let callPlayback = isCall ? (scopedVoice ?? vehicleCallPlaybackSink?()) : nil
                let voice = callPlayback ?? ((!microphone.privatePlayback || privateVehicleVoice) ? (scopedVoice ?? vehicleVoiceSink?(streamType, voiceType, voiceOwner)) : nil)
                // Generic EasyConn opts in to the existing cancellable call microphone.
                // Other voice paths retain their original request/stop contract.
                let useSiriMic = usesCallMicForSiri && isSiri && voice != nil
                let voiceMicAdmitted = !privateVehicleVoice || vehicleMicAdmission?() != false
                let rawCallMic = voiceMicAdmitted && (callPlayback != nil || useSiriMic) && microphone.capturePort != nil
                    ? vehicleCallMicSource?(format.sampleRate) : nil
                let callMic: CarPlayCallMicSource?
                if let rawCallMic, scopedVoice != nil {
                    callMic = { receive, unavailable in
                        guard setupLifetime.isCurrent else { return {} }
                        return rawCallMic({ data in
                            if setupLifetime.isCurrent { receive(data) }
                        }, { if setupLifetime.isCurrent { unavailable() } })
                    }
                } else { callMic = rawCallMic }
                let mic: ((((Data) -> Void)?, (() -> Void)?) -> Void)?
                if voiceMicAdmitted, callPlayback == nil, voice != nil, privateVehicleVoice,
                   microphone.capturePort != nil, let request = vehicleMicRequest {
                    mic = { sink, unavailable in
                        if scopedVoice != nil, let sink {
                            guard setupLifetime.isCurrent else { return }
                            request(streamType, format.sampleRate, voiceOwner, { data in
                                if setupLifetime.isCurrent { sink(data) }
                            }, { if setupLifetime.isCurrent { unavailable?() } })
                        } else { request(streamType, format.sampleRate, voiceOwner, sink, unavailable) }
                    }
                } else { mic = nil }
                let browser: ((AVAudioPCMBuffer, UInt64) -> Void)?
                // The browser path never receives private voice, even during vehicle forwarding.
                if voice == nil, let onBrowserAudio, audioPolicy.route(browserAvailable: true,
                    privatePlayback: microphone.privatePlayback,
                    microphoneRequested: microphone.requested) == .browser {
                    if let scopedDecodedAudio {
                        browser = { buffer, stamp in
                            guard setupLifetime.isCurrent else { return }
                            scopedDecodedAudio(setupLifetime, buffer, stamp)
                        }
                    } else {
                        browser = { buffer, stamp in onBrowserAudio(streamType, buffer, stamp) }
                    }
                } else { browser = nil }
                if streamType == 102, onMediaAAC48 != nil, mediaAAC == nil {
                    onLog?("CarLink AAC passthrough unavailable for negotiated stream 102 format")
                }
                replies.append(["type": type, "dataPort": output.dataPort, "controlPort": output.controlPort,
                                "streamConnectionID": connectionID])
                let negotiatedFormatName = format.isAAC || format.isOpus ? format.name : "PCM16 BE"
                install.append {
                    output.onLog = { [weak self] in self?.onLog?($0) }
                    if self.onNativePCMFormat != nil {
                        output.onNativePCMFormat = { [weak self, weak output] format in
                            self?.queue.async { [weak self, weak output] in
                                guard let self, let output, self.audio[streamType] === output else { return }
                                self.onNativePCMFormat?(format)
                            }
                        }
                    }
                    if self.audioEvidenceEnabled {
                        let inputRoute = microphone.capturePort == nil || format.isAAC || format.channels != 1 ? "unavailable" :
                            (mic != nil || callMic != nil ? "external" : (nativeRouteOnly ? "system-unverified" : "system"))
                        output.setAudioEvidence(ReceiverAudioStreamEvidence(stream: streamType,
                            category: ReceiverAudioStreamEvidence.category(stream: streamType, type: voiceType),
                            codec: negotiatedFormatName,
                            sampleRate: format.sampleRate, channels: Int(format.channels),
                            outputRoute: voice != nil ? "directed" : browser != nil ? "forwarded" : "system",
                            inputRequested: microphone.requested, initialInputRoute: inputRoute))
                    }
                    // Preserve the real SETUP category and the selected admission path, not
                    // an inferred physical volume domain or a claim of remote playback.
                    let observedRole = ["compatibility", "default", "media", "alert", "navigation", "telephony", "speechrecognition"].contains(voiceType) ? voiceType : (voiceType.isEmpty ? "absent" : "unknown")
                    let selectedRoute = voice != nil ? "directed" : (mediaAAC != nil ? "native-aac" : (browser != nil ? "forwarded" : "system"))
                    if let previous = self.audioRoleEvidence.updateValue(observedRole, forKey: streamType) {
                        self.onLog?("CarPlay audio role retired: stream=\(streamType) role=\(previous) reason=replaced")
                    }
                    self.onLog?("CarPlay audio role SETUP: stream=\(streamType) role=\(observedRole) category=\(ReceiverAudioStreamEvidence.category(stream: streamType, type: voiceType)) route=\(selectedRoute); admission only, vehicle volume unverified")
                    self.audio.updateValue(output, forKey: streamType)?.stop()
                    self.hadAudio = true
                    if self.carLifeVoiceEvidenceEnabled, privateVehicleVoice {
                        output.carLifeVoiceRole = voiceType
                        let input = microphone.capturePort == nil ? "unavailable" : (mic != nil || callMic != nil ? "vehicle" : (nativeRouteOnly ? "system-unverified" : "system"))
                        self.onLog?("CarLife voice evidence role=\(voiceType) SETUP rate=\(format.sampleRate) inputRequested=\(microphone.requested) input=\(input) downlink=\(voice == nil ? "system" : "vehicle")")
                    }
                    output.start(onBrowserAudio: browser, onMediaAAC: mediaAAC, compatibleAAC: browser != nil ? compatibleAAC : nil, onVehicleVoice: voice,
                                 vehicleMic: mic, callMic: callMic, explicitVoiceInput: privateVehicleVoice,
                                 preferBuiltInVoiceFallback: privateVehicleVoice && (self.usesCallMicForSiri || self.prefersSystemVoiceFallback),
                                 retryPermittedVoiceResume: privateVehicleVoice && self.prefersSystemVoiceFallback,
                                 nativeVoiceRoutingOnly: privateVehicleVoice && self.nativeAccessoryInputSuppressed != nil)
                    if isCall {
                        let input = microphone.capturePort == nil ? "unavailable" :
                            (mic != nil || callMic != nil ? "vehicle" : (nativeRouteOnly ? "system-unverified" : "system"))
                        let downlink = voice == nil ? "system" : "vehicle"
                        self.onLog?("CarPlay telephony SETUP: downlink=\(downlink) inputRequested=\(microphone.requested) input=\(input)")
                    }
                    self.onLog?(CWL("音频流 {1} 已就绪：{2} {3} Hz / {4} 声道", [String(describing: type), negotiatedFormatName, String(describing: format.sampleRate), String(describing: format.channels)]))
                }
            case let .screen(type, id):
                let current = type == 111 ? secondary : main
                let listener: MediaTCPListener
                if verifiedStreams != nil, current.id == id, let existing = current.listener {
                    listener = existing
                } else {
                    listener = try makeMediaListener()
                    if type == 111 {
                        secondary = (id, listener)
                        install.append { self.setupMap(id, listener: listener) }
                    } else {
                        main = (id, listener)
                        install.append { self.setupScreen(id, listener: listener) }
                    }
                }
                if type == 110 { install.append { self.onStartupMilestone?(.screenSetup) } }
                replies.append(["type": type, "dataPort": listener.port])
            }
        }
        let reply = try PropertyListSerialization.data(fromPropertyList: ["streams": replies], format: .binary, options: 0)
        for activate in install { activate() }
        return reply
    }

    private func makeMediaListener() throws -> MediaTCPListener {
        if let listenerFactory { return try listenerFactory() }
        return try MediaTCPListener(queue: queue, peerAddress: peerAddress,
            malformedPeer: { ProtocolError.malformed(CWL("需要 IPv4 媒体对端地址")) },
            outputLimit: { ProtocolError.limitExceeded(CWL("事件输出队列")) })
    }

    private func observeVideoConfiguration(_ record: ScreenStream.Record, type: Int,
                                           declaration: CarPlaySetupDeclarationEvidence?, last: inout String?) {
        guard record.isConfiguration else { return }
        var sets = VideoParameterSets(codec: record.codec)
        if let units = try? AnnexB.units(in: record.data) {
            for unit in units { sets.absorb(unit) }
        }
        let size = sets.encodedPresentationDimensions()
        let width = size.flatMap { Int(exactly: $0.width) }
        let height = size.flatMap { Int(exactly: $0.height) }
        let evidence = CarPlaySetupDeclarationEvidence.observedVideo(type: type, codec: record.codec.rawValue,
            width: width, height: height, declaration: declaration)
        guard last != evidence else { return }
        last = evidence
        onLog?("CarPlay video configuration comparison: " + evidence)
    }

    private func setupMap(_ id: UInt64, listener: MediaTCPListener) {
        verifiedStreams?.rememberScreenID(id)
        stopMap()
        mapID = id
        mapListener = listener
        let declaration = setupDeclarationEvidence
        listener.onConnection = { [weak self, weak listener] connection in
            guard let self, let listener, self.mapListener === listener, self.mapConnection == nil else {
                connection.stop(); return
            }
            let screen = ScreenStream(secret: self.secret, connectionID: id)
            self.mapConnection = connection
            var lastConfiguration: String?
            connection.reportsTerminalState = true
            connection.onBytes = { [weak self, weak connection] bytes in
                guard let self, let connection, self.mapConnection === connection else { return }
                for record in try screen.appendRecords(bytes) {
                    self.observeVideoConfiguration(record, type: 111, declaration: declaration, last: &lastConfiguration)
                    self.browserScreens?.receive(record.data, codec: record.codec, map: true)
                }
            }
            connection.onClose = { [weak self, weak connection] _ in
                guard let self, let connection, self.mapConnection === connection else { return }
                _ = screen.finish()
                self.stopMap()
            }
            connection.start()
            self.onLog?("副屏 111 已连接，等待地图关键帧")
            for delay in [1, 3, 6] {
                self.queue.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self, weak connection] in
                    guard let self, let connection, self.mapConnection === connection,
                          self.browserScreens?.showingMap == false else { return }
                    self.requestMapKeyFrame()
                }
            }
        }
    }

    func requestMapKeyFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        guard mapConnection != nil, now - lastMapRequest >= 0.5 else { return }
        if sendCommand(["type": "forceKeyFrame", "params": ["uuid": Self.mapUUID]], label: "副屏关键帧") {
            lastMapRequest = now
        }
    }

    private func stopMap(resume: Bool = true) {
        let connection = mapConnection, listener = mapListener
        mapConnection = nil; mapListener = nil; mapID = nil; lastMapRequest = -.infinity
        connection?.stop(); listener?.stop()
        if browserScreens?.endMap() == true, resume {
            onLog?("副屏已断开，等待主屏关键帧")
            onResumeBrowserMain?()
        }
    }

    private func setupScreen(_ id: UInt64, listener: MediaTCPListener) {
        guard let verifiedStreams else { setupLegacyScreen(id, listener: listener); return }
        verifiedStreams.rememberScreenID(id)
        stopVideoSource()
        let sourceID = UUID()
        videoListener = listener; videoSourceID = sourceID; screenConnectionID = id
        let declaration = setupDeclarationEvidence
        listener.onConnection = { [weak self, weak listener] connection in
            guard let self, let listener, self.videoListener === listener, self.video == nil else { connection.stop(); return }
            self.acceptVideo(connection, id: id, sourceID: sourceID, declaration: declaration)
        }
        onLog?(CWL("视频监听器已在端口 {1} 就绪", [String(describing: listener.port)]))
    }

    private func setupLegacyScreen(_ id: UInt64, listener: MediaTCPListener) {
        video?.stop(); video = nil; videoListener?.stop()
        screen = ScreenStream(secret: secret, connectionID: id, tracksOpeningPicture: tracksOpeningPicture)
        videoPackets = 0
        videoBytes = 0
        videoListener = listener
        let declaration = setupDeclarationEvidence
        listener.onConnection = { [weak self, weak listener] connection in
            guard let self, let listener, self.videoListener === listener, self.video == nil else { connection.stop(); return }
            self.videoBytes = 0
            self.videoPackets = 0
            let sourceID = UUID()
            self.video = connection; self.onLog?(CWL("视频 TCP 通道已连接"))
            self.onStartupMilestone?(.videoTCP)
            self.onVideoSourceState?(sourceID, true)
            var lastConfiguration: String?
            connection.onBytes = { [weak self, weak connection] bytes in
                guard let self, let connection, self.video === connection, let screen = self.screen else { return }
                self.videoBytes += bytes.count
                do {
                    for record in try screen.appendRecords(bytes) {
                        self.observeVideoConfiguration(record, type: 110, declaration: declaration, last: &lastConfiguration)
                        let unit = record.data
                        self.videoPackets += 1
                        if self.videoPackets <= 2 {
                            self.onLog?(CWL("已解码 {1} 访问单元 {2}（{3} 字节）", [String(describing: record.codec.displayName), String(describing: self.videoPackets), String(describing: unit.count)]))
                        }
                        self.onVideo?(unit, record.codec)
                    }
                } catch { self.onLog?(CWL("视频数据被拒绝：{1}", [String(describing: error)])); throw error }
            }
            connection.onClose = { [weak self, weak connection] _ in
                guard let self, let connection, self.video === connection else { return }
                self.video = nil; self.onLog?(CWL("视频通道已关闭"))
                self.onVideoSourceState?(sourceID, false)
            }
            connection.start()
            self.armFirstVideoRecovery()
        }
        onLog?(CWL("视频监听器已在端口 {1} 就绪", [String(describing: listener.port)]))
    }

    private func acceptVideo(_ connection: MediaTCPConnection, id: UInt64, sourceID: UUID, declaration: CarPlaySetupDeclarationEvidence?) {
        let screen = ScreenStream(secret: secret, connectionID: id)
        self.screen = screen; video = connection
        connection.reportsTerminalState = true
        videoBytes = 0; videoPackets = 0
        onLog?(CWL("视频 TCP 通道已连接"))
        onStartupMilestone?(.videoTCP)
        videoSourceActive = true
        onVideoSourceState?(sourceID, true)
        var lastConfiguration: String?
        connection.onBytes = { [weak self, weak connection] bytes in
            guard let self, let connection, self.video === connection else { return }
            self.videoBytes += bytes.count
            do {
                for record in try screen.appendRecords(bytes) {
                    self.observeVideoConfiguration(record, type: 110, declaration: declaration, last: &lastConfiguration)
                    let unit = record.data
                    self.videoPackets += 1
                    if self.videoPackets <= 2 {
                        self.onLog?(CWL("已解码 {1} 访问单元 {2}（{3} 字节）", [record.codec.displayName, String(self.videoPackets), String(unit.count)]))
                    }
                    self.browserScreens?.receive(unit, codec: record.codec, map: false)
                    self.onVideo?(unit, record.codec)
                }
            } catch { self.onLog?(CWL("视频数据被拒绝：{1}", [String(describing: error)])); throw error }
        }
        connection.onClose = { [weak self, weak connection] reason in
            guard let self, let connection, self.video === connection else { return }
            let framing = screen.finish()
            switch reason {
            case .rejectedInput: self.onLog?("CarPlay screen: rejected record; waiting for new SETUP")
            case .ioError(let code): self.onLog?("CarPlay screen: TCP error \(code), partial=\(framing == .partialRecord); waiting for new SETUP")
            case .eof: self.onLog?(framing == .partialRecord ? "CarPlay screen: EOF inside record; waiting for new SETUP"
                                                              : "CarPlay screen: EOF at record boundary; waiting for new SETUP")
            }
            self.stopVideoSource()
        }
        connection.start()
        armFirstVideoRecovery()
    }

    private func armFirstVideoRecovery() {
        guard let video, let event else { return }
        recoverFirstVideoUnit(on: video, event: event, attempt: 1)
    }

    private func recoverFirstVideoUnit(on connection: MediaTCPConnection, event: MediaTCPConnection, attempt: Int) {
        queue.asyncAfter(deadline: .now() + (attempt == 1 ? 2 : 3)) { [weak self, weak connection, weak event] in
            guard let self, let connection, let event, self.video === connection, self.event === event else { return }
            guard self.videoPackets == 0 || (self.tracksOpeningPicture && self.screen?.hasOpeningPicture == false) else { return }
            let sent = self.requestKeyFrame()
            self.onLog?(CWL("等待首帧：视频 TCP 已读 {1} 字节，第 {2} 次关键帧请求{3}", [String(describing: self.videoBytes), String(describing: attempt), String(describing: sent ? CWL("已发送") : CWL("未发送"))]))
            if attempt < 2 { self.recoverFirstVideoUnit(on: connection, event: event, attempt: attempt + 1) }
        }
    }
    private func acceptEvent(_ connection: MediaTCPConnection) {
        guard event == nil else { connection.stop(); return }
        // Event keys derive from Pair-Verify alone. A second TCP socket under the
        // same secret cannot safely restart the counters for forceKeyFrame or HID.
        guard verifiedStreams?.claimEvent() != false else {
            onLog?("CarPlay event: retired channel; a new verified control session is required")
            connection.stop()
            return
        }
        // Each TCP event stream owns its framing buffer. A legacy replacement
        // must not append a new response to an incomplete retired-stream record.
        eventParser = RTSPParser(allowResponses: true)
        event = connection
        connection.reportsTerminalState = verifiedStreams != nil
        eventCipher = ControlCipher(readKey: PairVerify.derive(secret, salt: "Events-Salt", info: "Events-Read-Encryption-Key"),
            writeKey: PairVerify.derive(secret, salt: "Events-Salt", info: "Events-Write-Encryption-Key"))
        onLog?(CWL("加密事件通道已连接"))
        connection.onBytes = { [weak self, weak connection] bytes in
            guard let self, let connection, self.event === connection, let cipher = self.eventCipher else { return }
            for request in try self.eventParser.append(cipher.receive(bytes)) {
                if request.method.hasPrefix("RTSP/") || request.method.hasPrefix("HTTP/") {
                    // Answer to one of our commands; only failures are worth a log line.
                    if request.target != "200" { self.onLog?(CWL("iPhone 拒绝了事件命令（状态 {1}，CSeq {2}）", [String(describing: request.target), String(describing: request.headers["cseq"] ?? "?")])) }
                    continue
                }
                try connection.send(cipher.encrypt(RTSPResponse().encoded(for: request)))
            }
        }
        connection.onClose = { [weak self, weak connection] _ in
            // Legacy write completions may arrive after a stopped socket
            // has been replaced. Only its current owner can clear the channel.
            guard let self, let connection, self.event === connection else { return }
            self.event = nil; self.eventCipher = nil; self.onLog?(CWL("事件通道已关闭"))
        }
        connection.start()
        flushNightMode()
        armFirstVideoRecovery()
    }
    var hasEventChannel: Bool { event != nil && eventCipher != nil }
    /// Full multitouch state: every slot is reported each time; missing slots report up.
    func touch(_ contacts: [CarPlayInfo.TouchContact]) {
        _ = sendHID(CarPlayInfo.HID.touch, CarPlayInfo.touchReport(contacts), label: CWL("触控"))
    }
    /// Momentary HID key: the press report followed by the all-released report.
    func pressHID(_ uuid: String, _ report: Data, release: Data) {
        guard sendHID(uuid, report, label: CWL("按键")) else { onLog?(CWL("按键未发送：事件通道尚未连接")); return }
        _ = sendHID(uuid, release, label: CWL("按键"))
    }
    func requestSiri() {
        guard sendCommand(["type": "requestSiri", "params": ["siriAction": 2]], label: "Siri") else {
            onLog?(CWL("Siri 未发送：事件通道尚未连接")); return
        }
        _ = sendCommand(["type": "requestSiri", "params": ["siriAction": 3]], label: "Siri")
    }
    /// Latest wanted day/night state; kept until the event channel can carry it.
    private var pendingNightMode: Bool?
    func setNightMode(_ night: Bool) {
        pendingNightMode = night
        flushNightMode()
    }
    private func flushNightMode() {
        guard let night = pendingNightMode, hasEventChannel else { return }
        if sendCommand(["type": "setNightMode", "params": ["nightMode": night]], label: CWL("夜间模式")) {
            pendingNightMode = nil
            onLog?(CWL("已通知 iPhone 切换为{1}外观", [String(describing: night ? CWL("夜间") : CWL("白天"))]))
        }
    }
    private func sendHID(_ uuid: String, _ report: Data, label: String) -> Bool {
        sendCommand(["type": "hidSendReport", "uuid": uuid, "hidReport": report], label: label)
    }
    /// Asks the iPhone to encode an IDR/IRAP picture now. CarPlay only sends one keyframe at stream
    /// start, so every decoder recovery and every late browser viewer depends on this command.
    func requestKeyFrame() -> Bool { sendCommand(["type": "forceKeyFrame"], label: CWL("关键帧请求")) }
    /// Car-initiated command on the encrypted event channel (same framing as HID reports).
    private func sendCommand(_ command: [String: Any], label: String) -> Bool {
        guard let event, let eventCipher else { return false }
        do {
            let body = try PropertyListSerialization.data(fromPropertyList: command, format: .binary, options: 0)
            cseq += 1
            let header = "POST /command RTSP/1.0\r\nContent-Type: application/x-apple-binary-plist\r\nContent-Length: \(body.count)\r\nCSeq: \(cseq)\r\n\r\n"
            try event.send(eventCipher.encrypt(Data(header.utf8) + body))
            return true
        } catch {
            onLog?(CWL("{1}写入失败：{2}", [String(describing: label), String(describing: error)]))
            event.stop()
            if verifiedStreams != nil { self.event = nil; self.eventCipher = nil }
            return false
        }
    }
    func stop() {
        guard verifiedStreams == nil || eventListener != nil || timing != nil else { return }
        stopMap(resume: false)
        for (stream, role) in audioRoleEvidence.sorted(by: { $0.key < $1.key }) {
            onLog?("CarPlay audio role retired: stream=\(stream) role=\(role) reason=session-stop")
        }
        audioRoleEvidence.removeAll()
        audio.values.forEach { $0.stop() }; audio.removeAll()
        // A video-only session never created an audio stream. Its teardown must not
        // release the shared system audio session; keep cleanup for any session that
        // negotiated audio, including streams retired before this full TEARDOWN.
        if hadAudio { hadAudio = false; ProjectionAudioSession.endMediaSession(holdsBackgroundAudioSession: { [audioPolicy] in audioPolicy.holdsBackgroundAudioSession() }) }
        stopVideoSource()
        eventListener?.stop(); event?.stop(); timing?.stop()
        eventListener = nil; videoListener = nil; event = nil; video = nil; timing = nil; screen = nil; eventCipher = nil
    }
    func feedback() throws -> Data? {
        guard !audio.isEmpty, let timing else { return nil }
        let streams = audio.map { $0.value.feedback(type: $0.key, ntp: timing.timestamp()) }
        return try PropertyListSerialization.data(fromPropertyList: ["streams": streams], format: .binary, options: 0)
    }
    /// A stream-specific teardown must not terminate the other live streams.
    func teardown(_ body: Data) throws -> Bool {
        guard !body.isEmpty, let values = try PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any],
              let streams = values["streams"] as? [[String: Any]] else { stop(); return true }
        for stream in streams {
            guard let type = stream["type"] as? NSNumber else { continue }
            if type.intValue == 110 { stopVideoSource() }
            if type.intValue == 111 { stopMap() }
            if let role = audioRoleEvidence.removeValue(forKey: type.intValue) {
                onLog?("CarPlay audio role retired: stream=\(type.intValue) role=\(role) reason=teardown")
            }
            audio.removeValue(forKey: type.intValue)?.stop()
        }
        return false
    }
    private func stopVideoSource() {
        browserScreens?.endMain()
        let sourceID = videoSourceID, wasActive = videoSourceActive
        let oldVideo = video, oldListener = videoListener
        // Invalidate ownership before closing. A delayed close from the old connection
        // must not clear a newly accepted connection or end its source generation.
        if verifiedStreams != nil { screen?.finish() }
        video = nil; videoListener = nil; screen = nil; screenConnectionID = nil
        videoSourceID = nil; videoSourceActive = false
        oldVideo?.stop(); oldListener?.stop()
        if wasActive, let sourceID { onVideoSourceState?(sourceID, false) }
    }
    deinit { stop() }
}

/// Queue-confined. Never mix parameter sets or predictive frames between displays.
final class BrowserScreenRouter {
    typealias Output = (Data, VideoCodec, Bool, Bool) -> Void
    private let output: Output
    private var main = VideoParameterSets(codec: .h264)
    private var secondary = VideoParameterSets(codec: .h264)
    private var source: Bool?
    private(set) var sourceID: UUID?
    private let sourceState: (UUID, Bool) -> Void
    var showingMap: Bool { source == true }
    init(output: @escaping Output, sourceState: @escaping (UUID, Bool) -> Void = { _, _ in }) {
        self.output = output; self.sourceState = sourceState
    }

    private func retireSource() {
        let previous = sourceID
        source = nil; sourceID = nil
        if let previous { sourceState(previous, false) }
    }

    func endMain() {
        main = VideoParameterSets(codec: .h264)
        if !showingMap { retireSource() }
    }

    @discardableResult func endMap() -> Bool {
        secondary = VideoParameterSets(codec: .h264)
        guard showingMap else { return false }
        retireSource()
        return true
    }

    func receive(_ unit: Data, codec: VideoCodec, map: Bool) {
        guard let ranges = try? AnnexB.unitRanges(in: unit) else { return }
        var sets = map ? secondary : main
        if sets.codec != codec {
            if source == map { retireSource() }
            sets = VideoParameterSets(codec: codec)
        }
        var keyframe = false
        for range in ranges {
            let first = unit[range.lowerBound]
            if codec.parameterSet(firstByte: first) != nil {
                guard range.count <= 65535, let parameter = try? AnnexB.unit(range, in: unit) else { return }
                sets.absorb(parameter)
            }
            if codec.isRandomAccess(firstByte: first) { keyframe = true }
        }
        if map { secondary = sets } else { main = sets }
        guard map || !showingMap else { return }
        if source == map { output(unit, codec, map, false); return }
        guard sets.isComplete, keyframe else { return }
        var opening = Data()
        for parameter in sets.ordered {
            opening.append(contentsOf: [0, 0, 0, 1])
            opening.append(parameter)
        }
        opening.append(unit)
        // A new picture must retire the old decoder lease before its opening IDR.
        retireSource()
        let id = UUID()
        source = map; sourceID = id
        sourceState(id, true)
        output(opening, codec, map, true)
    }
}

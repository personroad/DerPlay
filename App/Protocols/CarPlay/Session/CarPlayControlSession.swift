import Foundation
import ImageIO
import DerPlayIntegrationContracts

/// Integrated CarPlay control session. It owns protocol state, pairing,
/// verification, authentication, RTSP dispatch and native media lifetime. Host
/// supplies immutable session configuration, product information and UI/media
/// routing callbacks. No vehicle engine or UI implementation is referenced here.
final class CarPlayControlSession: ReceiverControlSessionPort {
    private let verifiedStreams = CarPlayMediaSession.VerifiedMediaStreams()
    private let control = ControlMessagePump<RTSPParser, ControlCipher>(parser: RTSPParser())
    private var authenticated = false
    private var diagnosticControlVerified = false
    private var setup: PairSetup?
    private var verify: PairVerify?
    private(set) var media: CarPlayMediaSession?
    var receiverMedia: (any ReceiverMediaSession)? { media }
    var peerAddress = ""
    private let queue: DispatchQueue
    private let audioEnabled: Bool
    private let hevc: Bool
    private let audioPolicy: any ProjectionAudioPolicy
    private let useVerifiedStreams: Bool
    private let tracksOpeningPicture: Bool
    private let useUptimeClock: Bool
    private let carLifeVoiceEvidenceEnabled: Bool
    private let nativeAccessoryInputUnavailable: (() -> Bool?)?
    private var nativeInputPolicy = NativeAccessoryInputPolicy()
    private let allowsNativeCornerMasks: Bool
    private var nativeCornerInfo: Data?
    private var hasVerifiedInfo = false
    private var nativeCornerMaskPNG: Data?
    // Read by the native receiver only on its owner queue and for the current verified session.
    var declaredAccessoryInputUnavailable: Bool? { nativeInputPolicy.declaredUnavailable }
    var hasActiveNativeVoice: Bool {
        // Scoped media sessions already enable real audio evidence on SETUP.
        media?.acceptedAudioEvidence.contains { $0.category == "call" || $0.category == "siri" } == true
    }
    var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)?
    init(credentials: AirPlayCredentials?, queue: DispatchQueue, audioEnabled: Bool,
         hevc: Bool, audioPolicy: any ProjectionAudioPolicy, useVerifiedStreams: Bool, tracksOpeningPicture: Bool, useUptimeClock: Bool = false, carLifeVoiceEvidenceEnabled: Bool = false, nativeAccessoryInputUnavailable: (() -> Bool?)? = nil, allowsNativeCornerMasks: Bool = false) {
        self.allowsNativeCornerMasks = allowsNativeCornerMasks
        self.nativeAccessoryInputUnavailable = nativeAccessoryInputUnavailable
        self.carLifeVoiceEvidenceEnabled = carLifeVoiceEvidenceEnabled
        self.useUptimeClock = useUptimeClock
        self.queue = queue; self.audioEnabled = audioEnabled; self.hevc = hevc
        self.audioPolicy = audioPolicy; self.useVerifiedStreams = useVerifiedStreams
        self.tracksOpeningPicture = tracksOpeningPicture
        if let credentials {
            setup = PairSetup(identifier: credentials.identifier, signingKey: credentials.signingKey) {
                try credentials.saveController($0, key: $1)
            }
            verify = PairVerify(identifier: credentials.identifier, signingKey: credentials.signingKey) {
                try? credentials.controller($0)
            }
        }
    }

    func receive(_ data: Data, identity: AccessoryIdentity,
                 makeInfo: () throws -> Data,
                 configureMedia: (any ReceiverMediaSession) -> Void,
                 onCommand: (String, String?) -> Void,
                 send: (Data) -> Void, onVerified: () -> Void, log: (String) -> Void) throws {
        try control.receive(data,
            parse: { try $0.append($1, maximumRequests: 1).first },
            takeBufferedData: { $0.takeBufferedData() },
            decrypt: { try $0.receive($1) }, encrypt: { try $0.encrypt($1) },
            respond: { request in
                log(CWL("{1} {2} [{3} 字节]", [String(describing: request.method), String(describing: request.target.prefix(100)), String(describing: request.body.count)]))
                return try self.respond(request, identity: identity, makeInfo: makeInfo,
                    configureMedia: configureMedia, onCommand: onCommand, log: log).encoded(for: request)
            }, send: send, negotiateCipher: {
                guard let keys = self.verify?.keys else { return nil }
                return ControlCipher(readKey: keys.read, writeKey: keys.write)
            }, onVerified: {
                self.diagnosticControlVerified = true
                log(CWL("Pair-Verify 已通过，已启用加密控制"))
                onVerified()
            })
    }

    func retireVerification() -> Bool {
        guard diagnosticControlVerified else { return false }
        diagnosticControlVerified = false
        return true
    }
    func stopMedia(retire: Bool = false) {
        nativeCornerMaskPNG = nil
        media?.stop()
        if retire { media = nil }
    }

    // The published type-110 SETUP trace includes one grayscale PNG. Capture
    // only bounded, decodable masks after successful stream setup. Rectangular
    // output deliberately does not apply it; the home clip stays local.
    private func observeNativeCornerMask(_ body: Data, log: (String) -> Void) {
        guard let values = (try? PropertyListSerialization.propertyList(from: body, format: nil)) as? [String: Any],
              let streams = values["streams"] as? [[String: Any]],
              let screen = streams.first(where: { $0["type"] as? Int == 110 }) else { return }
        nativeCornerMaskPNG = nil
        guard let data = screen["topLeftCornerMask"] as? Data else {
            log("CarPlay corner masks: main SETUP has no mask; full-bleed pixels still unverified")
            return
        }
        guard data.count <= 262_144, data.starts(with: [137,80,78,71,13,10,26,10]),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              w.intValue > 0, w.intValue <= 512, h.intValue == w.intValue,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            log("CarPlay corner masks: rejected invalid or oversized mask; not applied")
            return
        }
        nativeCornerMaskPNG = data
        log("CarPlay corner masks: received \(w.intValue)×\(h.intValue) PNG (\(data.count) bytes); not applied to rectangular output")
    }

    private func respond(_ request: RTSPRequest, identity: AccessoryIdentity,
                         makeInfo: () throws -> Data,
                         configureMedia: (any ReceiverMediaSession) -> Void,
                         onCommand: (String, String?) -> Void,
                         log: (String) -> Void) throws -> RTSPResponse {
        switch (request.method, request.target.components(separatedBy: "?")[0]) {
        case ("OPTIONS", _): return RTSPResponse()
        case ("SETUP", _):
            guard control.isEncrypted, authenticated, let secret = verify?.mediaSecret else {
                throw ProtocolError.malformed(CWL("在配件会话通过验证前收到 SETUP"))
            }
            let initialFeatures = allowsNativeCornerMasks ? NativeCornerMaskPolicy.initialFeatures(request.body) : nil
            var candidate: Data?
            if let initialFeatures {
                if let accepted = nativeCornerInfo {
                    // A re-SETUP on the same verified connection must keep its
                    // previous declaration, or use a fresh control connection.
                    guard initialFeatures.contains("cornerMasks") else {
                        log("CarPlay corner masks: re-SETUP missing prior offer; reconnect required")
                        return RTSPResponse(status: 455, reason: "Method Not Valid in This State")
                    }
                    candidate = accepted
                } else if allowsNativeCornerMasks && !hasVerifiedInfo && initialFeatures.contains("cornerMasks") {
                    candidate = try NativeCornerMaskPolicy.declaration(from: makeInfo())
                }
            }
            if self.media == nil {
                let media = CarPlayMediaSession(queue: queue, secret: secret, peerAddress: peerAddress,
                                                audioEnabled: audioEnabled, hevc: hevc, audioPolicy: audioPolicy,
                                                verifiedStreams: useVerifiedStreams ? verifiedStreams : nil, tracksOpeningPicture: tracksOpeningPicture, useUptimeClock: useUptimeClock)
                media.carLifeVoiceEvidenceEnabled = carLifeVoiceEvidenceEnabled
                configureMedia(media)
                if nativeAccessoryInputUnavailable != nil {
                    media.nativeAccessoryInputSuppressed = { [weak self] in
                        guard let self else { return true }
                        return self.nativeInputPolicy.suppressCapture(liveUnavailable: self.nativeAccessoryInputUnavailable?() == true)
                    }
                }
                self.media = media
            }
            do {
                let baseReply = try self.media!.setup(request.body)
                if let candidate {
                    let reply = try NativeCornerMaskPolicy.enable(in: baseReply)
                    nativeCornerInfo = candidate
                    log("CarPlay corner masks: experimental delegation accepted; full-bleed output expected, peer pixels unverified")
                    return RTSPResponse(body: reply, contentType: "application/x-apple-binary-plist")
                }
                if initialFeatures != nil && allowsNativeCornerMasks {
                    log("CarPlay corner masks: not negotiated (missing offer, existing declaration, or incompatible geometry); original output retained")
                }
                if nativeCornerInfo != nil { observeNativeCornerMask(request.body, log: log) }
                return RTSPResponse(body: baseReply, contentType: "application/x-apple-binary-plist")
            } catch let refusal as CarPlayMediaSession.VerifiedMediaStreams.Refusal {
                log(refusal == .reusedID ? "CarPlay screen: retired stream ID; a fresh video SETUP is required"
                                         : "CarPlay screen: stream ID history full; a new verified control session is required")
                return RTSPResponse(status: 455, reason: "Method Not Valid in This State")
            }
        case ("RECORD", _):
            guard self.media != nil else { throw ProtocolError.malformed(CWL("在 SETUP 前收到 RECORD")) }
            onStartupMilestone?(.record)
            log(CWL("已接受 CarPlay RECORD，正在等待视频"))
            return RTSPResponse()
        case ("POST", "/pair-setup"):
            guard !control.isEncrypted, let setup = setup else { throw ProtocolError.malformed(CWL("pair-setup 不可用")) }
            let fields = try TLV8.decode(request.body)
            log(CWL("Pair-Setup 状态 {1}，方法 {2}", [String(describing: fields[6]?.first ?? 0), String(describing: fields[0]?.first.map(String.init) ?? CWL("缺失"))]))
            let pairingState = fields[6]?.first ?? 0
            if pairingState == 3 {
                let publicKeyLength = fields[3].map { String($0.count) } ?? "缺失"
                let proofLength = fields[4].map { String($0.count) } ?? "缺失"
                log("Pair-Setup SRP 字段长度：公钥 \(publicKeyLength) 字节，证明 \(proofLength) 字节")
            }
            let started = ProcessInfo.processInfo.systemUptime
            defer {
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                log("Pair-Setup 状态 \(pairingState) 处理耗时：\(elapsed) ms")
            }
            let body = try setup.handle(request.body)
            if setup.complete { log(CWL("Pair-Setup 已完成，已保存通过验证的控制端")) }
            return RTSPResponse(body: body, contentType: "application/pairing+tlv8")
        case ("POST", "/pair-verify"):
            guard !control.isEncrypted, let verify = verify else { throw ProtocolError.malformed(CWL("pair-verify 不可用")) }
            return RTSPResponse(body: try verify.handle(request.body), contentType: "application/pairing+tlv8")
        case ("GET", "/info"), ("POST", "/info"):
            let baseline = try (nativeCornerInfo ?? makeInfo())
            if control.isEncrypted { hasVerifiedInfo = true }
            let body: Data
            if let unavailable = nativeAccessoryInputUnavailable {
                let report = unavailable()
                let live = report == true
                let suppress = control.isEncrypted && authenticated ? nativeInputPolicy.declaration(liveUnavailable: live) : live
                body = suppress ? try NativeAccessoryInputPolicy.withoutInput(baseline) : baseline
                let profile = suppress ? "system-audio-fallback" : "normal-compatibility"
                log("CarPlay native input policy: profile=\(profile); frozenReport=\(suppress ? "unavailable" : "compatibility"); currentReport=\(report.map { $0 ? "unavailable" : "available" } ?? "unknown"); captureSuppressed=\(suppress || live); \(suppress ? "complete OS audio routing expected" : "compatible native audio retained"); actual OS route unverified; output masks unchanged")
                log("CarPlay actual input field evidence: " + CarPlayInfo.inputFieldEvidence(body))
            } else { body = baseline }
            log("DerPlay /info serialized geometry: " + CarPlayInfo.declarationEvidence(body) + "; " + CarPlayInfo.audioDeclarationEvidence(body) + "; peer presentation unverified")
            return RTSPResponse(body: body, contentType: "application/x-apple-binary-plist")
        case ("POST", "/auth-setup"):
            let body = try MFiSAP.respond(to: request.body, identity: identity)
            authenticated = true
            log(CWL("已生成 MFiSAP 响应，正在等待 iPhone 接受"))
            return RTSPResponse(body: body)
        case ("POST", "/feedback"):
            if let feedback = try self.media?.feedback() {
                return RTSPResponse(body: feedback, contentType: "application/x-apple-binary-plist")
            }
            return RTSPResponse()
        case ("POST", "/command"):
            guard control.isEncrypted else { throw ProtocolError.malformed(CWL("验证完成前收到 command")) }
            if let command = try PropertyListSerialization.propertyList(from: request.body, format: nil) as? [String: Any] {
                let type = command["type"] as? String ?? CWL("未知")
                log(CWL("CarPlay 命令：{1}；字段：{2}", [String(describing: type), String(describing: command.keys.sorted().joined(separator: ", "))]))
                let url = (command["params"] as? [String: Any])?["url"] as? String
                onCommand(type, url)
                if carLifeVoiceEvidenceEnabled, type == "updateVocoderInfo" {
                    let params = command["params"] as? [String: Any]
                    // Only structural counts; never record arbitrary command values.
                    let fields = params.map { $0.count } ?? 0
                    let numeric = params?.values.filter { $0 is NSNumber }.count ?? 0
                    log("CarLife voice evidence updateVocoderInfo paramsDictionary=\(params != nil) fields=\(fields) numericFields=\(numeric); observation only")
                }
                if type == "modesChanged", let params = command["params"] as? [String: Any] {
                    // Observe documented resource ownership and app-state transitions only.
                    // No invented changeModes request, route selection, or acknowledgement.
                    if audioEnabled || nativeAccessoryInputUnavailable != nil {
                        for state in params["appStates"] as? [[String: Any]] ?? [] {
                            let evidence = ["appStateID", "state", "speechMode", "entity"].compactMap { key -> String? in
                                guard let value = state[key] as? NSNumber else { return nil }
                                return "\(key)=\(value)"
                            }
                            if !evidence.isEmpty { log("CarPlay app state evidence: " + evidence.joined(separator: ", ")) }
                        }
                    }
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
            if nativeCornerInfo != nil {
                if let values = (try? PropertyListSerialization.propertyList(from: request.body, format: nil)) as? [String: Any],
                   let streams = values["streams"] as? [[String: Any]] {
                    if streams.contains(where: { $0["type"] as? Int == 110 }) { nativeCornerMaskPNG = nil }
                } else { nativeCornerMaskPNG = nil }
            }
            if try self.media?.teardown(request.body) == true {
                self.media = nil
                log("CarPlay TEARDOWN: all media stopped; control connection may remain open")
            }
            return RTSPResponse()
        default:
            log(CWL("尚未实现：{1} {2}；未占用会话", [String(describing: request.method), String(describing: request.target.prefix(80))]))
            return RTSPResponse(status: 501, reason: "Not Implemented")
        }
    }
}

/// All CarPlay wire-level HID encoding stays inside the concrete provider.
extension CarPlayMediaSession: ReceiverSecondaryDisplayMedia, ReceiverAACMediaSession, ReceiverCompatibleAACMediaSession, ReceiverVehicleVoiceSession, ReceiverVehicleCallPlaybackSession {
    func sendPixelContacts(_ contacts: [ProjectionPixelContact]) {
        touch(contacts.map { CarPlayInfo.TouchContact(slot: $0.slot, x: $0.x, y: $0.y, down: $0.down) })
    }
    func sendControl(_ command: ProjectionControlCommand) {
        let knobUp = CarPlayInfo.knobReport()
        switch command {
        case .home: pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(home: true), release: knobUp)
        case .back: pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(back: true), release: knobUp)
        case .select: pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(select: true), release: knobUp)
        case .knobPrevious: pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(wheel: -1), release: knobUp)
        case .knobNext: pressHID(CarPlayInfo.HID.knob, CarPlayInfo.knobReport(wheel: 1), release: knobUp)
        case .previous: pressHID(CarPlayInfo.HID.media, Data([CarPlayInfo.MediaKey.previous.rawValue]), release: Data([0]))
        case .playPause: pressHID(CarPlayInfo.HID.media, Data([CarPlayInfo.MediaKey.playPause.rawValue]), release: Data([0]))
        case .next: pressHID(CarPlayInfo.HID.media, Data([CarPlayInfo.MediaKey.next.rawValue]), release: Data([0]))
        case .siri: requestSiri()
        case .hookSwitch: pressHID(CarPlayInfo.HID.telephony, Data([CarPlayInfo.TelephonyKey.hookSwitch.rawValue]), release: Data([0]))
        @unknown default:
            // A future SDK command must never be translated into an arbitrary HID report.
            return
        }
    }
    func sendPlayback(_ action: ProjectionPlaybackAction) {
        let key: CarPlayInfo.MediaKey = action == .play ? .play : .pause
        pressHID(CarPlayInfo.HID.media, Data([key.rawValue]), release: Data([0]))
    }
}

extension CarPlayMediaSession: ReceiverVehicleCallMicrophoneSession {}
extension CarPlayMediaSession: ReceiverNativePCMFormatSession {}
extension CarPlayMediaSession: ReceiverAudioEvidenceSession {}

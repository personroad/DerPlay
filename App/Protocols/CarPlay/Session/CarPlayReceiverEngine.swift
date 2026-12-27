import Foundation
import Network
import DerPlayIntegrationContracts

/// Integrated CarPlay receiver. The existing protocol, pairing, codecs,
/// transport and per-control-session state remain intact. Core owns the active
/// source, admission, generation and cross-output lifecycle. All methods are
/// confined to the original receiver queue; no new queue or media relay.
final class CarPlayReceiverEngine: ReceiverProjectionEngine {
    // Version of this adapter contract, not a claim that the whole upstream pin is upgraded.
    let descriptor = ProviderDescriptor(id: "carplay", version: "1", sdkMajor: 1,
                                        capabilities: [.projectionSource])
    private let queue: DispatchQueue
    /// Immutable engine-facing values. Product geometry and vehicle configuration
    /// remain in the host's original /info serializer, evaluated at request time.
    struct Configuration {
        let name: String
        let deviceID: String
        let port: UInt16
        let discoveryType: String
        let features: UInt64
        let audioEnabled: Bool
        let width: Int
        let height: Int
        let maxFPS: Int
        let hevc: Bool
        let codecName: String
        let tracksOpeningPicture: Bool
        let useUptimeClock: Bool
        var carLifeVoiceEvidenceEnabled = false
        var nativeAccessoryInputUnavailable: (() -> Bool?)? = nil
        var nativeNoMicAudioProfile: NativeNoMicAudioProfile = .playbackCompatibility
        let makeInfo: () throws -> (body: Data, geometryEvidence: String)
    }
    private let configuration: Configuration
    private var airPlayIdentity: AirPlayCredentials?
    private var listener: CarPlayControlListener?

    init(queue: DispatchQueue, configuration: Configuration) {
        self.queue = queue
        self.configuration = configuration
    }

    func start(advertise: Bool, isCurrent: @escaping () -> Bool,
               log: @escaping (String) -> Void, mainLog: @escaping (String) -> Void,
               onReady: @escaping (UInt16) -> Void, onFailure: @escaping (String) -> Void,
               onConnection: @escaping (NWConnection) -> Void) {
        guard isCurrent() else { return }
        precondition(listener == nil)
        do { airPlayIdentity = advertise ? try AirPlayCredentials() : nil }
        catch { onFailure(CWL("AirPlay 身份创建失败：{1}", [String(describing: error.localizedDescription)])); return }
        if configuration.audioEnabled {
            do {
                for bits: UInt64 in [0x10000000, 0x20000000, 0x40000000] {
                    let format = try ReceiverAudioFormat(bits: bits)
                    _ = try NativeAudioDecoder(format: format)
                    _ = try NativeOpusEncoder(rate: format.sampleRate)
                }
                log(CWL("原生 Opus 语音编解码器可用（16/24/48 kHz）"))
            } catch { onFailure(CWL("无线音频编解码器不可用：{1}", [String(describing: error.localizedDescription)])); return }
        }
        log(CWL("请求 {1}×{2} @ {3} FPS，{4}；音频{5}", [String(describing: configuration.width), String(describing: configuration.height), String(describing: configuration.maxFPS), String(describing: configuration.codecName), String(describing: configuration.audioEnabled ? CWL("已启用（PCM/AAC/Opus）") : CWL("已关闭"))]))
        let advertisement: CarPlayControlListener.Advertisement?
        if let airPlayIdentity {
            let features = configuration.features
            let txt: [String: String] = ["deviceid": configuration.deviceID,
                "features": String(format: "0x%x,0x%x", UInt32(truncatingIfNeeded: features), UInt32(truncatingIfNeeded: features >> 32)),
                "flags": "0x4", "model": "DerPlay1,1", "srcvers": "509.11", "protovers": "1.1",
                "pi": airPlayIdentity.identifier, "pk": airPlayIdentity.signingKey.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()]
            advertisement = .init(name: configuration.name, deviceID: configuration.deviceID,
                discoveryType: configuration.discoveryType, airPlayTXT: txt)
        } else { advertisement = nil }
        let provider = CarPlayControlListener(queue: queue, advertisement: advertisement,
            isCurrent: isCurrent, localize: CWL, log: log, mainLog: mainLog,
            onReady: onReady, onFailure: onFailure, onConnection: onConnection)
        listener = provider
        provider.start(port: configuration.port)
    }

    func makeSession(audioPolicy: any ProjectionAudioPolicy, useVerifiedStreams: Bool) -> ReceiverControlSession {
        ReceiverControlSession(CarPlayControlSession(credentials: airPlayIdentity, queue: queue,
            audioEnabled: configuration.audioEnabled, hevc: configuration.hevc,
            audioPolicy: audioPolicy, useVerifiedStreams: useVerifiedStreams,
            tracksOpeningPicture: configuration.tracksOpeningPicture, useUptimeClock: configuration.useUptimeClock, carLifeVoiceEvidenceEnabled: configuration.carLifeVoiceEvidenceEnabled,
            nativeAccessoryInputUnavailable: configuration.nativeAccessoryInputUnavailable,
            nativeNoMicAudioProfile: configuration.nativeNoMicAudioProfile))
    }

    /// The host admits the session before calling this method. It retains the
    /// original retirement policy and receives only the business callbacks;
    /// the engine handles native control I/O and its own protocol requests.
    func attach(_ connection: NWConnection, state: ReceiverControlSession, identity: AccessoryIdentity?,
                isTransportCurrent: @escaping (NWConnection) -> Bool,
                isReceiving: @escaping (NWConnection) -> Bool,
                onReady: @escaping () -> Void,
                configureMedia: @escaping (any ReceiverMediaSession) -> Void,
                onCommand: @escaping (String, String?) -> Void,
                onVerified: @escaping () -> Void,
                onReadEnd: @escaping (NWConnection) -> Void,
                onTerminal: @escaping (NWConnection) -> Void,
                log: @escaping (String) -> Void) {
        // The shared port allows other engines to own their authentication.
        // The receiver never accepts a control connection without its MFi identity.
        guard let identity else {
            log(CWL("需要导入 MFi 证书"))
            connection.cancel()
            onTerminal(connection)
            return
        }
        let configuration = self.configuration
        CarPlayControlConnection.start(connection, queue: queue, isCurrent: isTransportCurrent,
            onReady: { connection in
                guard isReceiving(connection) else { return }
                log(CWL("收到控制连接"))
                onReady()
                CarPlayControlConnection.receive(connection, isCurrent: { isReceiving(connection) },
                    process: { data in
                        guard isReceiving(connection) else { return }
                        try state.implementation.receive(data, identity: identity, makeInfo: {
                            let info = try configuration.makeInfo()
                            // Control logs the actual serialized response after session-scoped input selection.
                            return info.body
                        }, configureMedia: configureMedia, onCommand: onCommand, send: { wire in
                            CarPlayControlConnection.send(wire, connection: connection, onFailure: { error in
                                log(CWL("控制通道写入失败：{1}", [String(describing: error.localizedDescription)]))
                            })
                        }, onVerified: onVerified, log: log)
                    }, finish: { onReadEnd(connection) }, reject: { error in
                        log(CWL("控制连接被拒绝：{1}", [String(describing: error)]))
                    })
            }, onTerminal: onTerminal)
    }

    func stop() {
        listener?.stop()
        listener = nil
        airPlayIdentity = nil
    }
}

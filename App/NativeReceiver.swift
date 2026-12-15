import Foundation
import Network
import CoreGraphics
import AVFoundation
import DerPlayIntegrationContracts
import DerPlayCore
import DerPlayCarWithinTransport
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif
#if canImport(DerPlayReceiverSupport)
import DerPlayReceiverSupport
#endif

/// All listener/session state is confined to queue. UI callbacks are always main-thread.
final class NativeReceiver {
    private let queue = DispatchQueue(label: "TDSCarKit.receiver")
    private var listenerResource: ListenerResource<CarWithinControlListener> { runtime.listener }
    private var sessionManager: SessionManager<NWConnection, SessionState> { runtime.sessions }
    private var previewFlow = LocalPreviewFlow()

    func setLocalVideoEnabled(_ enabled: Bool) {
        queue.async { [weak self] in self?.previewFlow.setEnabled(enabled) }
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
            diagnosticGap * 1000, diagnosticWork * 1000, previewFlow.inFlight,
            diagnosticMainDelay * 1000, diagnosticMainWork * 1000,
            (cpu - diagnosticCPU) / elapsed * 100, ProcessInfo.processInfo.thermalState.rawValue,
            ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0))
        diagnosticStarted = arrival; diagnosticCPU = cpu; diagnosticFrames = 0; diagnosticBytes = 0
        diagnosticGap = 0; diagnosticWork = 0; diagnosticMainDelay = 0; diagnosticMainWork = 0
    }
    #endif
    private var keyFrameRecovery = KeyFrameRecovery()
    private var inputState = ProjectionInputState(contactCount: CarPlayInfo.touchContacts)
    private var generation: UUID { runtime.generation }
    private var usesKoveVideoLifecycle = false
    private var airPlayIdentity: AirPlayCredentials?
    func readBrowserPlayerStats(_ completion: @escaping (String) -> Void) { videoOutput.readPlayerStats(completion) }
    private let videoOutput = VideoOutputServer(makeViewerFlow: { ViewerOutputFlow() })
    private let carLife = CarLifeOutput()
    private let zeeho = ZeehoOutput()
    private lazy var zeeho62 = Zeeho62Legacy.ReconnectingOutput(queue: queue)
    var onZeehoState: ((String) -> Void)?
    private let ninebot = NinebotOutput()
    typealias ReconnectingInstrument = DerPlayCore.ReconnectingInstrument
    var onStaleInstrumentSource: ((ReconnectingInstrument) -> Void)?
    var onFirstInstrumentVideo: (() -> Void)?
    private var instrumentRecovery = InstrumentRecoveryState()
    var onNinebotState: ((String) -> Void)?
    var onMotorcycleState: ((String) -> Void)?
    private let motorcycle = MotorcycleOutput(name: "motorcycle", makeInputFlow: { VideoOutputFlow() })
    private let kove24 = KoveOutput()
    private let kove800XEY = Kove800XEYOutput()
    private let koveVideoSource = ProjectionSourceLease()
    private let motorcyclePXC = CfmotoOutput(name: "motorcycle-pxc", makeInputFlow: { VideoOutputFlow() })
    private let cfmoto5 = CfmotoOutput(name: "cfmoto5", makeInputFlow: { VideoOutputFlow() })
    private let cfmoto62 = CfmotoOutput(name: "cfmoto62", makeInputFlow: { VideoOutputFlow() })
    var onCfmotoState: ((String) -> Void)?
    private let eylink = EylinkOutput()
    var onEylinkState: ((String) -> Void)?
    private let tailing = TailingOutput()
    private let tailingSeven = TailingSevenOutput()
    var onTailingState: ((String) -> Void)?
    private let zxmoto = ZxMotoOutput()
    var onZxMotoState: ((String) -> Void)?
    private lazy var carLinkDirect = CarLinkDirect(queue: queue)
    private lazy var carLink = CarLinkRelay(queue: queue)
    var onCarLifeState: ((String) -> Void)?
    var onCarLinkState: ((String) -> Void)?
    var onCarLinkPairing: ((CarLinkDirect.PairingRequest, UUID) -> Void)?
    var onCarLinkPairingEnded: (() -> Void)?
    /// Main thread: the primary browser's screen changed.
    var onBrowserDisplay: ((BrowserDisplay?, UUID?) -> Void)?
    /// Main thread: a browser keeps hitching.
    var onStaleBrowserSource: (() -> Void)?
    var onBrowserStruggling: ((String, String) -> Void)?
    /// Main thread: the CarPlay car button was tapped (requestUI).
    var onCarUIRequested: (() -> Void)?
    var onLog: ((String) -> Void)?
    var onListening: ((UInt16) -> Void)?
    var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)?
    var onControlVerified: (() -> Void)?
    var onControlRetired: (() -> Void)?
    var onVideo: ((Data, VideoCodec) -> Void)?
    var onProjectionVideoReady: (() -> Void)?
    var onAutomotiveState: ((AutomotiveEasyConnAdapter.ProjectionState) -> Void)?
    var onFirstBrowserVideo: (() -> Void)?
    private var receivedBrowserVideo = false
    var onAirPlayReady: ((UUID) -> Void)?
    var onVideoOutputState: ((String) -> Void)?
    var onFailure: (() -> Void)?
    var onInstrumentRecoveryExpired: ((ReconnectingInstrument) -> Void)?

    /// Reclaim only the non-legacy Zeeho render caches, on their existing owner queues.
    func discardZeehoRenderCaches() {
        queue.async { [weak self] in self?.zeeho.discardRenderCaches() }
    }

    /// BMS updates are serialized with output startup; CoreGraphics images are
    /// immutable and reused by the instrument encoder until the next update.
    private let declaredJPEG = DeclaredJPEGOutput()

    func setBMSOverlay(_ image: CGImage?, configuration: ANTBMSCardConfiguration) {
        queue.async { [weak self] in
            guard let self else { return }
            self.declaredJPEG.setBMSOverlay(image, configuration: configuration)
            self.ninebot.setBMSOverlay(image, configuration: configuration)
            self.zeeho.setBMSOverlay(image, configuration: configuration)
            self.zeeho62.setBMSOverlay(image, configuration: configuration)
        }
    }

    /// 手动重置 ZXMOTO EYLink 链路（设置页「重置 EYLink 连接」按钮）。
    func reconnectEylinkLink() {
        eylink.reconnectNow()
    }

    private func watchVideoAfterReconnect(_ instrument: ReconnectingInstrument, address: String, run: UUID) {
        queue.async { [weak self] in
            guard let self, self.generation == run else { return }
            let probe = self.instrumentRecovery.begin(instrument: instrument, address: address,
                generation: run, now: ProcessInfo.processInfo.systemUptime)
            if instrument != .ninebot {
                self.requestKeyFrameOnQueue(reason: "\(instrument.displayName)回连")
            }
            self.queue.asyncAfter(deadline: .now() + InstrumentRecoveryPolicy.staleVideoDelay) { [weak self] in
                guard let self, self.instrumentRecovery.reportStale(probe, generation: self.generation,
                    address: ReceiverConfiguration.wifiIPv4Address()) else { return }
                if instrument == .ninebot {
                    self.log(CWL("九号仪表已重新回应，但本机 CarPlay 未恢复新画面"))
                } else {
                    self.log("\(instrument.displayName)仪表已回连，但本机 CarPlay 未恢复新画面")
                }
                DispatchQueue.main.async { [weak self] in self?.onStaleInstrumentSource?(instrument) }
            }
        }
    }

    func ninebotNavigationConfirmed() {
        queue.async { [weak self] in self?.ninebot.navigationConfirmed() }
    }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity, advertise: Bool = true,
               preferredViewer: UUID? = nil, requestNinebotNavigation: (() -> Void)? = nil) {
        let listening = onListening
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            self.usesKoveVideoLifecycle = configuration.motorcycleProfile?.transport == .kove450RRH264
            self.videoOutput.onLog = { [weak self] in self?.log($0) }
            self.videoOutput.onAirPlayReady = { [weak self] id in
                DispatchQueue.main.async { [weak self] in self?.onAirPlayReady?(id) }
            }
            self.videoOutput.onState = { [weak self] in self?.onVideoOutputState?($0) }
            self.videoOutput.onKeyframeRequest = { [weak self] in self?.requestKeyFrame(reason: $0) }
            self.inputState.configure(width: configuration.width, height: configuration.height)
            self.videoOutput.onTouches = { [weak self] source, points in self?.touches(source: source, points) }
            self.videoOutput.onControl = { [weak self] in self?.press($0) }
            self.videoOutput.onDisplay = { [weak self] display, viewerID in
                DispatchQueue.main.async { self?.onBrowserDisplay?(display, viewerID) }
            }
            let browserSourceRun = self.generation
            self.videoOutput.onStaleBrowserSource = { [weak self] in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == browserSourceRun,
                          !self.sessionManager.sessionValues.contains(where: { $0.media?.hasEventChannel == true }) else { return }
                    DispatchQueue.main.async { self.onStaleBrowserSource?() }
                }
            }
            self.videoOutput.onStruggling = { [weak self] peer, reason in DispatchQueue.main.async { self?.onBrowserStruggling?(peer, reason) } }
            self.startOutputs(configuration: configuration, preferredViewer: preferredViewer,
                              requestNinebotNavigation: requestNinebotNavigation)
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
            self.listen(configuration: configuration, identity: identity, port: configuration.port, onReady: listening)
        }
    }
    private func makeAudioPolicy() -> DerPlayAudioPolicy {
        #if os(iOS)
        return DerPlayAudioPolicy(holdsBackgroundAudioSession: { BackgroundKeepAlive.holdsAudioSession })
        #else
        return DerPlayAudioPolicy()
        #endif
    }
    private func listen(configuration: ReceiverConfiguration, identity: AccessoryIdentity, port: UInt16?, onReady: ((UInt16) -> Void)?) {
        let generation = self.generation
        let advertisement: CarWithinControlListener.Advertisement?
        if let airPlayIdentity {
            let features = CarPlayInfo.features(audio: configuration.audioEnabled)
            let txt: [String: String] = ["deviceid": configuration.deviceID,
                "features": String(format: "0x%x,0x%x", UInt32(truncatingIfNeeded: features), UInt32(truncatingIfNeeded: features >> 32)),
                "flags": "0x4", "model": "TDSCarKit1,1", "srcvers": "509.11", "protovers": "1.1",
                "pi": airPlayIdentity.identifier, "pk": airPlayIdentity.signingKey.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined()]
            advertisement = .init(name: configuration.name, deviceID: configuration.deviceID,
                discoveryType: ReceiverConfiguration.discoveryType, airPlayTXT: txt)
        } else { advertisement = nil }
        let provider = CarWithinControlListener(queue: queue, advertisement: advertisement,
            isCurrent: { [weak self] in self?.generation == generation }, localize: CWL,
            log: { [weak self] in self?.log($0) }, mainLog: { [weak self] in self?.onLog?($0) },
            onReady: { [weak self] actualPort in guard self != nil else { return }; onReady?(actualPort) },
            onFailure: { [weak self] in self?.fail($0) }, onConnection: { [weak self] connection in
                guard let self, self.generation == generation else { connection.cancel(); return }
                let retirement: SessionManager<NWConnection, SessionState>.ControlRetirement = self.usesKoveVideoLifecycle ? .onReadEnd : .onTransportEnd
                guard let (ticket, state) = self.sessionManager.admitControl(connection: connection, retirement: retirement, makeSession: {
                    SessionState(credentials: self.airPlayIdentity, queue: self.queue,
                        audioEnabled: configuration.audioEnabled, hevc: configuration.videoCodec == .h265,
                        audioPolicy: self.makeAudioPolicy(), useVerifiedStreams: self.usesKoveVideoLifecycle,
                        tracksOpeningPicture: configuration.ninebotAddress != nil || configuration.tracksLocalOpeningPicture)
                }) else { connection.cancel(); return }
                if configuration.tracksLocalOpeningPicture {
                    state.onStartupMilestone = { [weak self, weak state, weak connection] milestone in
                        guard let self, let state, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state) else { return }
                        self.reportStartupMilestone(milestone)
                    }
                }
                if case .hostPort(let host, _) = connection.endpoint { state.peerAddress = "\(host)" }
                CarWithinControlConnection.start(connection, queue: self.queue, isCurrent: { [weak self] connection in
                    self?.sessionManager.isControlTransportCurrent(ticket, connection: connection, session: state) == true
                }, onReady: { [weak self] connection in
                    guard let self, self.sessionManager.isControlReceiving(ticket, connection: connection, session: state) else { return }
                    self.log(CWL("收到控制连接"))
                    if configuration.tracksLocalOpeningPicture { self.reportStartupMilestone(.controlTCP) }
                    self.receive(connection, ticket: ticket, state: state, configuration: configuration, identity: identity)
                }, onTerminal: { [weak self] connection in
                    guard let self else { return }
                    self.sessionManager.finishControlTransport(ticket, connection: connection, session: state,
                        retireVerification: self.retireDiagnosticControl, stop: { $0.stopMedia(retire: $1) })
                })
            })
        listenerResource.install(provider)
        provider.start(port: port)
    }
    private func reportStartupMilestone(_ milestone: ProjectionStartupMilestone) {
        let run = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == run else { return }
            self.onStartupMilestone?(milestone)
        }
    }
    private func expireInstrumentRecovery(_ instrument: ReconnectingInstrument, run: UUID) {
        queue.async { [weak self] in
            guard let self, self.generation == run else { return }
            self.log("\(instrument.displayName)仪表持续连接失败超过 3 分钟，停止当前投屏")
            self.stopOnQueue()
            DispatchQueue.main.async { [weak self] in self?.onInstrumentRecoveryExpired?(instrument) }
        }
    }

    private func fail(_ message: String) {
        log(message); stopOnQueue()
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }
    func replyToCarLinkPairing(_ value: String, request: UUID) {
        queue.async { [weak self] in self?.carLinkDirect.reply(value, to: request) }
    }

    /// Concrete output providers, invoked synchronously on the receiver queue.
    private lazy var runtime = DerPlayRuntime<NWConnection, SessionState, CarWithinControlListener, ReceiverOutputRegistry.Provider>(
        maximumConnections: 8, outputs: OutputLifecycle(
        startupOrder: ReceiverOutputRegistry.startupOrder,
        shutdownOrder: ReceiverOutputRegistry.shutdownOrder, shutdownActions: [
            .browser: { [weak self] in self?.videoOutput.stop() },
            .carLife: { [weak self] in self?.carLife.stop() },
            .zeeho: { [weak self] in self?.zeeho.stop() },
            .zeeho62: { [weak self] in self?.zeeho62.stop() },
            .ninebot: { [weak self] in self?.ninebot.stop() },
            .kove24: { [weak self] in self?.kove24.stop() },
            .kove800XEY: { [weak self] in self?.kove800XEY.stop() },
            .koveVideoLease: { [weak self] in self?.koveVideoSource.invalidate() },
            .motorcycle: { [weak self] in self?.motorcycle.stop() },
            .motorcyclePXC: { [weak self] in self?.motorcyclePXC.stop() },
            .cfmoto5: { [weak self] in self?.cfmoto5.stop() },
            .cfmoto62: { [weak self] in self?.cfmoto62.stop() },
            .eylink: { [weak self] in self?.eylink.stop() },
            .tailing: { [weak self] in self?.tailing.stop() },
            .tailingSeven: { [weak self] in self?.tailingSeven.stop() },
            .declaredJPEG: { [weak self] in self?.declaredJPEG.stop() },
            .zxmoto: { [weak self] in self?.zxmoto.stop() },
            .carLinkDirect: { [weak self] in self?.carLinkDirect.stop() },
            .carLinkRelay: { [weak self] in self?.carLink.stop() }
        ]))

    private func startOutputs(configuration: ReceiverConfiguration, preferredViewer: UUID?,
                              requestNinebotNavigation: (() -> Void)?) {
        var providers: [ReceiverOutputRegistry.Provider: () -> Void] = [:]
        providers[.zeeho] = {
            if let target = configuration.zeehoAddress {
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                    versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                    model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                    width: configuration.width, height: configuration.height, rotation: 1)
                if configuration.zeehoProfile == .zeeho62 {
                    let run = self.generation
                    let legacyPhone = Zeeho62Legacy.TailingPhoneInfo(package: phone.package, versionCode: phone.versionCode,
                        model: phone.model, systemVersion: phone.systemVersion, width: phone.width, height: phone.height, rotation: phone.rotation)
                    self.zeeho62.start(localAddress: configuration.address,
                        targetAddress: configuration.zeehoAutomaticAddress ? "" : target, phone: legacyPhone,
                        onState: { [weak self] in self?.onZeehoState?($0) },
                        onLog: { [weak self] in self?.log($0) },
                        requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: "极核 6.2 寸解码恢复") },
                        onReconnected: { [weak self] address in self?.watchVideoAfterReconnect(.zeeho62, address: address, run: run) },
                        onGiveUp: { [weak self] in self?.expireInstrumentRecovery(.zeeho62, run: run) })
                } else {
                    self.zeeho.start(localAddress: configuration.address,
                        targetAddress: configuration.zeehoAutomaticAddress ? "" : target,
                        profile: configuration.zeehoProfile, frameRate: configuration.zeehoFrameRate,
                        qianjiang: configuration.zeehoQianjiang,
                        bitrateOverride: configuration.zeehoBitrate.bitsPerSecond,
                        encodeProfile: configuration.zeehoEncodeProfile,
                        videoMode: configuration.zeehoVideoMode,
                        sourceSize: InstrumentFrameSize(width: configuration.width, height: configuration.height), phone: phone,
                        onState: { [weak self] in self?.onZeehoState?($0) },
                        onLog: { [weak self] in self?.log($0) },
                        onInput: configuration.zeehoHandlebarInput ? { [weak self, token = self.generation] event in
                            self?.handleZeehoInput(event, generation: token)
                        } : nil,
                        requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: CWL("极核解码恢复")) })
                }
            }
        }
        providers[.cfmoto] = {
            if let profile = configuration.cfmotoProfile,
               let target = configuration.cfmotoAddress.flatMap({ $0.isEmpty ? nil : $0 })
                   ?? PxcConnection.gateway(for: configuration.address) {
                let run = self.generation
                let output = profile == .sixInch ? self.cfmoto62 : self.cfmoto5
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                    versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                    model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                    width: configuration.width, height: configuration.height, rotation: 1)
                output.start(localAddress: configuration.address, targetAddress: target, phone: phone, profile: profile,
                             onState: { [weak self] in self?.onCfmotoState?($0) },
                             onLog: { [weak self] in self?.log($0) },
                             requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: "春风解码恢复") },
                             onGiveUp: { [weak self] in self?.expireInstrumentRecovery(.cfmoto, run: run) },
                             onReconnected: { [weak self] address in self?.watchVideoAfterReconnect(.cfmoto, address: address, run: run) })
            }
        }
        providers[.motorcycle] = {
            if let profile = configuration.motorcycleProfile {
                let address = configuration.motorcycleAddress ?? ""
                let state: (String) -> Void = { [weak self] in self?.onMotorcycleState?($0) }
                let log: (String) -> Void = { [weak self] in self?.log($0) }
                let keyframe: () -> Void = { [weak self] in self?.requestKeyFrame(reason: "摩托车仪表解码恢复") }
                if profile.transport == .kove800XEY {
                    self.kove800XEY.start(targetAddress: address.isEmpty ? profile.defaultAddress : address,
                                          width: profile.width, height: profile.height, onState: state, onLog: log, requestKeyframe: keyframe)
                } else if profile.transport == .kove24 {
                    self.kove24.start(localAddress: configuration.address, profile: Kove800XProfile(topPadding: 110),
                        onState: state, onLog: log, onControl: { [weak self] control in
                            self?.queue.async { [weak self] in self?.press(control) }
                        }, requestKeyframe: keyframe)
                } else if profile.transport == .easyConn {
                    let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                        versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                        model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                        width: configuration.width, height: configuration.height, rotation: 1)
                    let generation = self.generation
                    let onGiveUp: (() -> Void)?
                    if profile.isExperimentalEasyConn {
                        onGiveUp = { [weak self] in
                            self?.queue.async { [weak self] in
                                guard let self, self.generation == generation else { return }
                                self.fail("亿连实验连接失败，已停止。请查看日志或手动切换协议档。")
                            }
                        }
                    } else if profile == .ns150la || profile.pxcProfile.pxcVariant == .easyConnLegacy {
                        onGiveUp = { [weak self] in
                            self?.queue.async { [weak self] in
                                guard let self, self.generation == generation else { return }
                                self.fail(profile.pxcProfile.pxcVariant == .easyConnLegacy
                                    ? "\(profile.title) 未能建立或恢复仪表视频连接，已停止 CarPlay，请查看前面的日志"
                                    : "NS150LA 仪表持续连接失败超过 3 分钟，已停止 CarPlay")
                            }
                        }
                    } else if profile == .cfmoto800MTX {
                        onGiveUp = { [weak self] in
                            self?.queue.async { [weak self] in
                                guard let self, self.generation == generation else { return }
                                self.fail("春风 800MT-X 仪表持续连接失败超过 3 分钟，已停止 CarPlay")
                            }
                        }
                    } else {
                        onGiveUp = nil
                    }
                    let onReconnected: ((String) -> Void)? = profile == .cfmoto800MTX
                        ? { [weak self] address in self?.watchVideoAfterReconnect(.cfmoto, address: address, run: generation) }
                        : nil
                    var pxc = profile.pxcProfile
                    if profile == .easyConnGeneric || profile.isAutomotiveEasyConn {
                        pxc.negotiatedFPSLimit = configuration.genericEasyConnMaxFPS
                    }
                    let automotiveTouchBridge = self.makeProjectionTouchBridge(source: "automotive-easyconn", generation: generation)
                    let easyConnTouchBridge = self.makeProjectionTouchBridge(source: "easyconn-pxc", generation: generation)
                    self.motorcyclePXC.start(localAddress: configuration.address, targetAddress: address, ssid: configuration.ssid, phone: phone,
                        profile: pxc, onState: state, onLog: log, requestKeyframe: keyframe,
                        onGiveUp: onGiveUp, onReconnected: onReconnected,
                        onAutomotiveTouches: automotiveTouchBridge,
                        onEasyConnTouches: easyConnTouchBridge,
                        onAutomotiveButton: { [weak self] action, isCurrent in
                            self?.queue.async { [weak self] in
                                guard let self, self.generation == generation, isCurrent() else { return }
                                if let control = CarPlayControl(rawValue: action) { self.pressOnQueue(control) }
                                else if let action = ProjectionPlaybackAction(rawValue: action) {
                                    self.activeInput?.sendPlayback(action)
                                }
                            }
                        }, onAutomotiveState: self.onAutomotiveState)
                } else if profile.transport == .kove450RRH264 {
                    // Connect this push sender only when an authenticated video source exists.
                    let token = self.koveVideoSource.currentRevision
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.koveVideoSource.isCurrent(token) else { return }
                        self.onMotorcycleState?(CWL("等待 CarPlay 视频源连接…"))
                    }
                } else {
                    let target = address.isEmpty ? (PxcConnection.gateway(for: configuration.address) ?? profile.defaultAddress) : address
                    self.motorcycle.start(localAddress: configuration.address, targetAddress: target,
                        device: configuration.motorcycleBluetoothID, profile: profile,
                        eryaVideoPort: configuration.eryaVideoPort, eryaControlPort: configuration.eryaControlPort,
                        onState: state, onLog: log, requestKeyframe: keyframe)
                }
            }
        }
        providers[.eylink] = {
            if let profile = configuration.eylinkProfile {
                // 仪表 IP 默认取手机所在网段的网关（.1）：ZXMOTO 仪表热点常见 192.168.43.x，
                // 部分车机为 192.168.21.x。
                let target = configuration.eylinkAddress.flatMap({ $0.isEmpty ? nil : $0 })
                    ?? PxcConnection.gateway(for: configuration.address) ?? "192.168.43.1"
                self.eylink.start(localAddress: configuration.address, targetAddress: target, profile: profile,
                                  onState: { [weak self] in self?.onEylinkState?($0) },
                                  onLog: { [weak self] in self?.log($0) },
                                  requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: "ZXMOTO 解码恢复") })
            }
        }
        providers[.ninebot] = {
            if let target = configuration.ninebotAddress {
                let run = self.generation
                self.ninebot.start(localAddress: configuration.address, targetAddress: target, mode: configuration.ninebotMode,
                    onState: { [weak self] in self?.onNinebotState?($0) },
                    onLog: { [weak self] in self?.log($0) },
                    requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: CWL("九号解码恢复")) },
                    currentWiFiAddress: ReceiverConfiguration.wifiIPv4Address,
                    waitsForNavigationAfterLoss: requestNinebotNavigation != nil,
                    requestNavigation: {
                        DispatchQueue.main.async { requestNinebotNavigation?() }
                    },
                    onTransportRecovered: { [weak self] address in self?.watchVideoAfterReconnect(.ninebot, address: address, run: run) })
            }
        }
        providers[.declaredJPEG] = {
            if let preset = configuration.declaredProtocolOutput, preset.engine == .declaredJPEGV1 {
                self.declaredJPEG.start(local: configuration.address, preset: preset,
                    state: { [weak self] message in
                        self?.log(message)
                        self?.onTailingState?(message)
                    },
                    keyframe: { [weak self] in self?.requestKeyFrame(reason: CWL("自定义仪表协议")) })
            }
        }
        providers[.tailingSeven] = {
            if let target = configuration.tailingSevenAddress {
                self.tailingSeven.start(local: configuration.address, instrument: target, state: { [weak self] message in
                    DispatchQueue.main.async { [weak self] in self?.onTailingState?(message) }
                }, log: { [weak self] in self?.log($0) },
                requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: "台铃 7 寸视频连接") })
            }
        }
        providers[.tailing] = {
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
        }
        providers[.zxmoto] = {
            if let target = configuration.zxmotoAddress, !target.isEmpty {
                self.zxmoto.start(localAddress: configuration.address, targetAddress: target,
                    port: configuration.zxmotoPort, sourceWidth: configuration.width,
                    sourceHeight: configuration.height,
                    onState: { [weak self] in self?.onZxMotoState?($0) },
                    onLog: { [weak self] in self?.log($0) },
                    requestKeyframe: { [weak self] in self?.requestKeyFrame(reason: CWL("ZxMoto 解码恢复")) })
            }
        }
        providers[.carLife] = {
            if configuration.carLifeEnabled {
                self.carLife.onLog = { [weak self] in self?.log($0) }
                self.carLife.onState = { [weak self] in self?.onCarLifeState?($0) }
                self.carLife.onTouches = { [weak self] in self?.touches(source: "carlife", $0) }
                self.carLife.onControl = { [weak self] in self?.press($0) }
                self.carLife.onKeyframeRequest = { [weak self] in self?.requestKeyFrame(reason: $0) }
                self.carLife.start(targetAddress: configuration.carLifeAddress, width: configuration.width,
                                   height: configuration.height, fps: configuration.maxFPS)
            }
        }
        providers[.carLinkDirect] = {
            if let address = configuration.carLinkHeadUnitAddress, let localIP = ReceiverConfiguration.wifiIPv4Address() {
                self.carLinkDirect.onState = { [weak self] status in
                    self?.log(status)
                    DispatchQueue.main.async { [weak self] in self?.onCarLinkState?(status) }
                }
                self.carLinkDirect.onPairing = { [weak self] request, id in
                    DispatchQueue.main.async { [weak self] in self?.onCarLinkPairing?(request, id) }
                }
                self.carLinkDirect.onPairingEnded = { [weak self] in
                    DispatchQueue.main.async { [weak self] in self?.onCarLinkPairingEnded?() }
                }
                self.carLinkDirect.onTouches = { [weak self] in self?.touches(source: "carlink-direct", $0) }
                self.carLinkDirect.onControl = { [weak self] in self?.press($0) }
                self.carLinkDirect.onKeyframe = { [weak self] in self?.requestKeyFrame(reason: CWL("CarLink 直连")) }
                self.carLinkDirect.start(headUnit: address, localIP: localIP, fps: configuration.maxFPS)
            } else if configuration.carLinkHeadUnitAddress != nil {
                DispatchQueue.main.async { [weak self] in self?.onCarLinkState?(CWL("请先加入 CarLink 车机可访问的 Wi-Fi。")) }
            }
        }
        providers[.carLinkRelay] = {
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
        }
        providers[.browser] = {
            if let port = configuration.videoOutputPort {
                self.videoOutput.start(port: port, securePort: configuration.secureVideoOutputPort,
                                       width: configuration.width, height: configuration.height, fps: configuration.maxFPS,
                                       performance: configuration.browserPerformance, showTouches: configuration.showTouches,
                                       preferredViewer: preferredViewer, browserAudio: configuration.browserAudio,
                                       airPlayStreamID: configuration.airPlayStreamID, airPlayAddress: configuration.address)
            }
        }
        runtime.startOutputs(actions: providers)
    }

    func stop() { queue.async { [weak self] in self?.stopOnQueue() } }
    private var activeInput: ProjectionInputEndpoint? { sessionManager.sessionValues.first(where: { $0.media != nil })?.media }
    /// All fingers currently held by `source` (normalized 0…1); an empty list releases them.
    func touches(source: String, _ points: [TouchPoint], expectedGeneration: UUID? = nil) {
        queue.async { [weak self] in
            guard let self, expectedGeneration == nil || self.generation == expectedGeneration else { return }
            let reports = self.inputState.update(source: source, points: points, now: ProcessInfo.processInfo.systemUptime)
            ProjectionInputState.dispatch(reports, endpoint: { self.activeInput })
        }
    }
    private func makeProjectionTouchBridge(source: String, generation: UUID) -> ([TouchPoint]) -> Void {
        let bridge = ProjectionTouchSnapshotBridge { [weak self] contacts in
            self?.touches(source: source, contacts.map { TouchPoint(id: Int($0.contactID), x: $0.x, y: $0.y) },
                          expectedGeneration: generation)
        }
        // Close/release callbacks can also originate on the transport worker.
        let lock = NSLock()
        return { [weak self] points in
            lock.lock(); defer { lock.unlock() }
            let snapshot = points.compactMap { point -> ProjectionTouchContact? in
                guard let id = UInt32(exactly: point.id) else { return nil }
                return ProjectionTouchContact(contactID: id, x: point.x, y: point.y, phase: .moved)
            }
            // Maintain legacy snapshot semantics even for inputs outside the contract.
            guard snapshot.count == points.count, bridge.replaceSnapshot(snapshot) else {
                bridge.reset()
                self?.touches(source: source, points, expectedGeneration: generation)
                return
            }
        }
    }
    private var zeehoConfirmHeld = false

    private func handleZeehoInput(_ event: ZeehoInputEvent, generation: UUID) {
        queue.async { [weak self] in
            guard let self, self.generation == generation, self.activeInput != nil,
                  case let .button(code, type) = event else { return }
            let confirm = code == ZeehoButtonCode.dpadCenter
            if confirm, type == ZeehoKeyEventType.down {
                self.zeehoConfirmHeld = false
            }
            let control: CarPlayControl
            switch (code, type) {
            case (ZeehoButtonCode.dpadUp, ZeehoKeyEventType.click): control = .knobPrevious
            case (ZeehoButtonCode.dpadDown, ZeehoKeyEventType.click): control = .knobNext
            case (ZeehoButtonCode.dpadCenter, ZeehoKeyEventType.click) where !self.zeehoConfirmHeld:
                control = .select
            case (ZeehoButtonCode.dpadCenter, ZeehoKeyEventType.longPress) where !self.zeehoConfirmHeld:
                self.zeehoConfirmHeld = true
                control = .siri
            default: return
            }
            self.log("极核仪表按键 → " + control.title)
            self.pressOnQueue(control)
        }
    }

    func press(_ control: CarPlayControl) {
        queue.async { [weak self] in self?.pressOnQueue(control) }
    }

    private func pressOnQueue(_ control: CarPlayControl) {
        guard ProjectionInputState.press(control, endpoint: activeInput) else {
            log(CWL("CarPlay 尚未连接，无法发送「{1}」", [control.title]))
            return
        }
    }
    /// Day/night appearance for CarPlay. Remembered across sessions and sent once the event channel is up.
    func setNightMode(_ night: Bool) {
        queue.async { [weak self] in
            guard let self, self.inputState.changeAppearance(night) else { return }
            self.sessionManager.sessionValues.forEach { $0.media?.setNightMode(night) }
        }
    }
    /// Thread-safe entry for decoders (local display, browser viewers) that need a fresh keyframe.
    func requestKeyFrame(reason: String) {
        queue.async { [weak self] in self?.requestKeyFrameOnQueue(reason: reason) }
    }
    private func requestKeyFrameOnQueue(reason: String) {
        guard keyFrameRecovery.request(reason: reason, now: DispatchTime.now().uptimeNanoseconds) else { return }
        sendKeyFrameRequest()
    }
    private func sendKeyFrameRequest(to previous: CarPlayMediaSession? = nil) {
        guard usesKoveVideoLifecycle else { sendLegacyKeyFrameRequest(); return }
        guard let request = keyFrameRecovery.pendingSince else { return }
        let source = koveVideoSource.currentSource
        let available = sessionManager.sessionValues.compactMap(\.media).filter {
            $0.hasEventChannel && (source == nil || $0.videoSourceID == source)
        }
        // A browser can request an IDR before video SETUP. Prefer a live screen once
        // available; a scheduled retry belongs only to the original RTSP session.
        guard let media = previous ?? available.first(where: \.videoSourceActive) ?? available.first,
              available.contains(where: { $0 === media }) else { return }
        guard attemptKeyFrameRequest(to: media) else { return }
        let run = generation, screenID = media.videoSourceID
        queue.asyncAfter(deadline: .now() + 1) { [weak self, weak media] in
            guard let self, let media, media.videoSourceID == screenID,
                  self.generation == run, self.keyFrameRecovery.pendingSince == request,
                  self.koveVideoSource.currentSource == source else { return }
            self.sendKeyFrameRequest(to: media)
        }
    }
    private func sendLegacyKeyFrameRequest() {
        guard keyFrameRecovery.pendingSince != nil else { return }
        guard let media = sessionManager.sessionValues.first(where: { $0.media?.hasEventChannel == true })?.media else { return }
        guard attemptKeyFrameRequest(to: media) else { return }
        let run = generation
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.generation == run, self.keyFrameRecovery.pendingSince != nil else { return }
            self.sendLegacyKeyFrameRequest()
        }
    }
    private func attemptKeyFrameRequest(to media: CarPlayMediaSession) -> Bool {
        let attempt = keyFrameRecovery.recordAttempt(now: DispatchTime.now().uptimeNanoseconds)
        guard media.requestKeyFrame() else { return false }
        if attempt.number == 1 { log(CWL("已请求关键帧（{1}）", [String(describing: attempt.reason)])) }
        guard keyFrameRecovery.finishSuccessfulAttempt(attempt) else {
            log(CWL("iPhone 未响应关键帧请求（已重试 {1} 次），等待自然关键帧", [String(describing: attempt.number)]))
            return false
        }
        return true
    }
    private func keyframeArrived() {
        guard let completion = keyFrameRecovery.arrived(now: DispatchTime.now().uptimeNanoseconds) else { return }
        log(CWL("关键帧已到达（{1} ms，{2} 次请求）", [String(describing: completion.elapsedMilliseconds), String(describing: completion.attempts)]))
    }
    private func stopOnQueue() {
        zeehoConfirmHeld = false
        runtime.stop(cancelListener: { $0.stop() }, resetBeforeOutputs: {
            instrumentRecovery.reset()
            receivedBrowserVideo = false
        }, resetAfterOutputs: {
            #if DEBUG
            diagnosticStarted = ProcessInfo.processInfo.systemUptime
            diagnosticCPU = TailingPerformanceDiagnostics.cpuTime()
            diagnosticFrames = 0; diagnosticBytes = 0; diagnosticPreviousArrival = nil
            diagnosticGap = 0; diagnosticWork = 0; diagnosticMainDelay = 0; diagnosticMainWork = 0
            #endif
            previewFlow.resetRun(); keyFrameRecovery.resetRun()
            inputState.resetRun()
        }, cancelConnection: { $0.cancel() }, stopSession: { $0.stopMedia() })
    }
    private typealias SessionState = CarWithinControlSession
    private func receive(_ connection: NWConnection, ticket: SessionManager<NWConnection, SessionState>.ControlTicket, state: SessionState,
                         configuration: ReceiverConfiguration, identity: AccessoryIdentity) {
        CarWithinControlConnection.receive(connection, isCurrent: { [weak self] in
            self?.sessionManager.isControlReceiving(ticket, connection: connection, session: state) == true
        }, process: { [weak self] data in
            guard let self else { return }
            try state.receive(data, identity: identity,
                makeInfo: {
                    let info = CarPlayInfo.build(configuration)
                    let body = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
                    self.log("DerPlay /info serialized geometry: " + CarPlayInfo.declarationEvidence(body) + "; peer presentation unverified")
                    return body
                }, configureMedia: { media in
                    self.configureMedia(media, state: state, configuration: configuration)
                }, onCommand: { type, url in
                    self.handleCarWithinCommand(type: type, url: url, state: state)
                }, send: { wire in
                    CarWithinControlConnection.send(wire, connection: connection, onFailure: { [weak self] error in
                        self?.log(CWL("控制通道写入失败：{1}", [String(describing: error.localizedDescription)]))
                    })
                }, onVerified: {
                    let run = self.generation
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == run else { return }
                        self.onControlVerified?()
                    }
                }, log: { self.log($0) })
        }, finish: { [weak self] in
            guard let self else { return }
            self.sessionManager.finishControlRead(ticket, connection: connection, session: state,
                retireVerification: self.retireDiagnosticControl, stop: { $0.stopMedia(retire: $1) }, cancel: { $0.cancel() })
        }, reject: { [weak self] error in
            self?.log(CWL("控制连接被拒绝：{1}", [String(describing: error)]))
        })
    }
    // Called on the receiver queue; never retain a capture beyond a retired control.
    private func retireDiagnosticControl(_ state: SessionState) {
        guard state.retireVerification() else { return }
        let run = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == run else { return }
            self.onControlRetired?()
        }
    }
    /// Build one immutable ordered video route plan for each source session. The
    /// core owns dispatch; the host supplies the existing transport methods. No
    /// new buffer, queue, codec conversion, or source timestamp is introduced.
    private func makeProjectionRouter(configuration: ReceiverConfiguration, media: CarPlayMediaSession) -> MediaRouter {
        let router = MediaRouter()
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.1"
        func add(_ id: String, observer: Bool = false, _ receive: @escaping (NativeReceiver, Data, VideoCodec, Bool) -> Void) {
            let callback: (ProjectionVideoFrame) -> Void = { [weak self] frame in
                guard let self else { return }
                let codec: VideoCodec
                switch frame.codec {
                case .h264: codec = .h264
                case .hevc: codec = .h265
                case .jpeg: return // This CarPlay source never emits JPEG.
                }
                receive(self, frame.data, codec, frame.isKeyFrame)
            }
            if observer {
                let registered = router.register(id: id, receive: callback)
                precondition(registered, "Duplicate video observer")
            } else {
                let provider = DerPlayVideoOutputAdapter(id: id, appVersion: appVersion, receive: callback)
                do { try router.register(provider: provider) }
                catch { preconditionFailure("Invalid bundled video provider: \(id): \(error)") }
            }
        }
        // Browser append remains unconditional; its existing server handles disabled output.
        add("browser") { owner, data, codec, _ in owner.videoOutput.append(data, codec: codec) }
        if configuration.videoOutputPort != nil {
            add("browser-first-video", observer: true) { owner, _, _, keyframe in
                if keyframe, !owner.receivedBrowserVideo {
                    owner.receivedBrowserVideo = true
                    DispatchQueue.main.async { [weak owner] in owner?.onFirstBrowserVideo?() }
                }
            }
        }
        if configuration.zeehoAddress != nil {
            if configuration.zeehoProfile == .zeeho62 {
                add("zeeho62") { $0.zeeho62.append($1, codec: $2, keyframe: $3) }
            } else {
                add("zeeho") { $0.zeeho.append($1, codec: $2, keyframe: $3) }
            }
        }
        if configuration.ninebotAddress != nil || configuration.cfmotoProfile != nil ||
            configuration.motorcycleProfile == .cfmoto800MTX ||
            (configuration.zeehoAddress != nil && configuration.zeehoProfile == .zeeho62) {
            add("instrument-video-state", observer: true) { owner, _, _, keyframe in
                if owner.instrumentRecovery.observeVideo(isKeyFrame: keyframe, now: ProcessInfo.processInfo.systemUptime) {
                    DispatchQueue.main.async { [weak owner] in owner?.onFirstInstrumentVideo?() }
                }
            }
        }
        if configuration.ninebotAddress != nil {
            add("ninebot") { $0.ninebot.append($1, codec: $2, keyframe: $3) }
        }
        if let profile = configuration.motorcycleProfile {
            switch profile.transport {
            case .kove800XEY:
                add("kove800XEY") { $0.kove800XEY.append($1, codec: $2, keyframe: $3) }
            case .kove24:
                add("kove24") { $0.kove24.append($1, codec: $2, keyframe: $3) }
            case .easyConn:
                add("motorcyclePXC") { $0.motorcyclePXC.append($1, codec: $2, keyframe: $3) }
            case .kove450RRH264:
                add("motorcycle-kove450RR") { [weak media] owner, data, codec, keyframe in
                    guard let media, owner.koveVideoSource.accepts(media.videoSourceID) else { return }
                    owner.motorcycle.append(data, codec: codec, keyframe: keyframe)
                }
            default:
                add("motorcycle") { $0.motorcycle.append($1, codec: $2, keyframe: $3) }
            }
        }
        if let cfmoto = configuration.cfmotoProfile {
            add("cfmoto") { owner, data, codec, keyframe in
                let output = cfmoto == .sixInch ? owner.cfmoto62 : owner.cfmoto5
                output.append(data, codec: codec, keyframe: keyframe)
            }
        }
        if configuration.eylinkProfile != nil {
            add("eylink") { $0.eylink.append($1, codec: $2, keyframe: $3) }
        }
        if configuration.tailingAddress != nil {
            add("tailing") { owner, data, codec, _ in owner.tailing.append(data, codec: codec) }
        }
        if configuration.declaredProtocolOutput?.engine == .declaredJPEGV1 {
            add("declaredJPEG") { $0.declaredJPEG.append($1, codec: $2, keyframe: $3) }
        }
        if configuration.tailingSevenAddress != nil {
            add("tailingSeven") { owner, data, codec, _ in owner.tailingSeven.append(data, codec: codec) }
        }
        if configuration.zxmotoAddress != nil {
            add("zxmoto") { owner, data, codec, _ in owner.zxmoto.append(data, codec: codec) }
        }
        if configuration.carLifeEnabled {
            add("carLife") { owner, data, codec, _ in owner.carLife.append(data, codec: codec) }
        }
        if configuration.carLinkHeadUnitAddress != nil {
            add("carLinkDirect") { owner, data, codec, _ in owner.carLinkDirect.append(data, codec: codec) }
        }
        if configuration.carLinkRelayAddress != nil {
            add("carLinkRelay") { owner, data, codec, _ in owner.carLink.append(data, codec: codec) }
        }
        return router
    }

    private func configureMedia(_ media: CarPlayMediaSession, state: SessionState, configuration: ReceiverConfiguration) {
        media.onLog = { [weak self] in self?.log($0) }
        if configuration.tracksLocalOpeningPicture {
            let run = generation
            media.onStartupMilestone = { [weak self, weak media, weak state] milestone in
                guard let self, let media, let state, self.generation == run, state.media === media else { return }
                state.onStartupMilestone?(milestone)
            }
        }
        if configuration.motorcycleProfile?.transport == .kove450RRH264 {
            let run = generation
            media.onVideoSourceState = { [weak self, weak media, weak state] source, active in
                guard let self, let media, let state, self.generation == run, state.media === media else { return }
                if active {
                    self.keyFrameRecovery.resetSource()
                    let token = self.koveVideoSource.begin(source)
                    let address = configuration.motorcycleAddress ?? ""
                    let target = address.isEmpty ? MotorcycleProfile.kove450RRManIsland2.defaultAddress : address
                    self.motorcycle.start(localAddress: configuration.address, targetAddress: target,
                        device: nil, profile: .kove450RRManIsland2,
                        eryaVideoPort: configuration.eryaVideoPort, eryaControlPort: configuration.eryaControlPort,
                        koveContext: Kove450RRRecovery.context(local: configuration.address,
                            wifiAddress: ReceiverConfiguration.wifiIPv4Address,
                            sourceCurrent: { [lease = self.koveVideoSource] in lease.isCurrent(token) }),
                        onState: { [weak self] message in
                            guard let self, self.koveVideoSource.isCurrent(token) else { return }
                            self.onMotorcycleState?(message)
                        }, onLog: { [weak self] in self?.log($0) },
                        requestKeyframe: { [weak self] in
                            self?.queue.async { [weak self] in
                                guard let self, self.koveVideoSource.isCurrent(token) else { return }
                                self.requestKeyFrameOnQueue(reason: "KOVE450RR source recovery")
                            }
                        })
                } else if let token = self.koveVideoSource.end(source) {
                    self.keyFrameRecovery.resetSource()
                    self.motorcycle.stop(koveReason: "CarPlay source ended")
                    self.log("KOVE450RR source video ended; closed cluster sockets and discarded cached picture")
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.koveVideoSource.isCurrent(token) else { return }
                        self.onMotorcycleState?(CWL("CarPlay 视频源已断开，等待重新连接。"))
                    }
                }
            }
        }
        if configuration.browserAudio {
            let audioRouter = AudioRouter<AVAudioPCMBuffer>(outputs: [{ [weak self] packet in
                self?.videoOutput.appendAudio(packet.buffer, stream: packet.streamID, stamp: packet.browserClockMicroseconds)
            }])
            media.onBrowserAudio = { stream, buffer, stamp in
                audioRouter.publish(ProjectionDecodedAudioPacket(buffer: buffer, streamID: stream, browserClockMicroseconds: stamp))
            }
        }
        inputState.applyAppearance(to: media)
        let projectionFrames = makeProjectionRouter(configuration: configuration, media: media)
        var reportedProjectionVideo = false
        let projectionVideoReady = onProjectionVideoReady
        let source = CarWithinVideoSourceAdapter()
        source.onFrame = { [weak self, weak media, weak source] frame in
            guard let self, let media else { return }
            let data = frame.data
            let codec: VideoCodec = frame.codec == .h264 ? .h264 : .h265
            #if DEBUG
            let diagnosticArrival = source?.lastArrivalUptime ?? ProcessInfo.processInfo.systemUptime
            defer { self.recordPerformance(arrival: diagnosticArrival, bytes: data.count,
                work: ProcessInfo.processInfo.systemUptime - diagnosticArrival) }
            #endif
            let keyframe = frame.isKeyFrame
            if keyframe, !reportedProjectionVideo, let projectionVideoReady {
                reportedProjectionVideo = true
                DispatchQueue.main.async { projectionVideoReady() }
            }
            if keyframe, self.koveVideoSource.currentSource == nil || self.koveVideoSource.accepts(media.videoSourceID) {
                self.keyframeArrived()
            }
            projectionFrames.publish(frame)
            switch self.previewFlow.admit(isKeyFrame: keyframe) {
            case .skip: return
            case .requestKeyFrame:
                self.requestKeyFrameOnQueue(reason: CWL("本机显示积压")); return
            case .deliver: break
            }
            DispatchQueue.main.async { [weak self] in
                #if DEBUG
                let mainStarted = ProcessInfo.processInfo.systemUptime
                #endif
                self?.onVideo?(data, codec)
                #if DEBUG
                let mainElapsed = ProcessInfo.processInfo.systemUptime - mainStarted
                #endif
                self?.queue.async { [weak self] in
                    if let self {
                        self.previewFlow.consumed()
                        #if DEBUG
                        self.diagnosticMainDelay = max(self.diagnosticMainDelay, mainStarted - diagnosticArrival)
                        self.diagnosticMainWork = max(self.diagnosticMainWork, mainElapsed)
                        #endif
                    }
                }
            }
        }
        source.connect(to: media, accepting: { [weak self, weak media, weak state] in
            guard let self, let media else { return false }
            return !self.usesKoveVideoLifecycle || state?.media === media
        })
    }

    private func handleCarWithinCommand(type: String, url: String?, state: SessionState) {
        if CarPlayVehicleButtonPolicy.classify(commandType: type, url: url) == .vehicleButton {
            let pairedLocalTap = CarPlayVehicleButtonPolicy.hasRecentLocalPreviewTap(
                lastTouchUptime: inputState.consumeLocalTap(), now: ProcessInfo.processInfo.systemUptime)
            let activeMediaSessions = sessionManager.sessionValues.filter { $0.media != nil }
            if pairedLocalTap, activeMediaSessions.count == 1, activeMediaSessions.first === state {
                let run = generation
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == run else { return }
                    self.onCarUIRequested?()
                }
            }
        }
    }
    private func log(_ message: String) { DispatchQueue.main.async { [weak self] in self?.onLog?(message) } }
}

import Foundation
import Network
import CoreGraphics
import AVFoundation
import DerPlayIntegrationContracts
import DerPlayCore
import DerPlayKoveProtocol
#if canImport(DerPlayAutomotiveEasyConn)
import DerPlayAutomotiveEasyConn
#endif
#if canImport(DerPlayReceiverSupport)
import DerPlayReceiverSupport
#endif

/// All listener/session state is confined to queue. UI callbacks are always main-thread.
final class NativeReceiver {
    private let queue: DispatchQueue
    typealias SourceFactory = (DispatchQueue, ReceiverConfiguration) -> ReceiverProjectionSource
    private let sourceFactory: SourceFactory?
    var hasProjectionSource: Bool { sourceFactory != nil }
    /// Composition-time requirement for the selected source, checked again on
    /// actual provider construction before Core admits it.
    let requiresAccessoryIdentity: Bool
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
    private var inputState = ProjectionInputState(contactCount: ProjectionDisplayCompatibility.touchContacts)
    private var generation: UUID { runtime.generation }
    private var usesKoveVideoLifecycle = false
    func readBrowserPlayerStats(_ completion: @escaping (String) -> Void) { videoOutput.readPlayerStats(completion) }
    private var videoOutput: VideoOutputServer { runtime.outputResources.videoOutput }
    private var carLife: CarLifeOutput { runtime.outputResources.carLife }
    private var zeeho: ZeehoOutput { runtime.outputResources.zeeho }
    private var zeeho62: Zeeho62Legacy.ReconnectingOutput { runtime.outputResources.zeeho62 }
    var onZeehoState: ((String) -> Void)?
    private var ninebot: NinebotOutput { runtime.outputResources.ninebot }
    typealias ReconnectingInstrument = DerPlayCore.ReconnectingInstrument
    var onStaleInstrumentSource: ((ReconnectingInstrument) -> Void)?
    var onFirstInstrumentVideo: (() -> Void)?
    private var instrumentRecovery = InstrumentRecoveryState()
    var onNinebotState: ((String) -> Void)?
    var onMotorcycleState: ((String) -> Void)?
    private var motorcycle: MotorcycleOutput { runtime.outputResources.motorcycle }
    private var kove24: KoveOutput { runtime.outputResources.kove24 }
    private var kove800XEY: Kove800XEYOutput { runtime.outputResources.kove800XEY }
    private var koveVideoSource: ProjectionSourceLease { runtime.outputResources.koveVideoSource }
    private var motorcyclePXC: CfmotoOutput { runtime.outputResources.motorcyclePXC }
    private var cfmoto5: CfmotoOutput { runtime.outputResources.cfmoto5 }
    private var cfmoto62: CfmotoOutput { runtime.outputResources.cfmoto62 }
    var onCfmotoState: ((String) -> Void)?
    private var eylink: EylinkOutput { runtime.outputResources.eylink }
    var onEylinkState: ((String) -> Void)?
    private var tailing: TailingOutput { runtime.outputResources.tailing }
    private var tailingSeven: TailingSevenOutput { runtime.outputResources.tailingSeven }
    var onTailingState: ((String) -> Void)?
    private var zxmoto: ZxMotoOutput { runtime.outputResources.zxmoto }
    var onZxMotoState: ((String) -> Void)?
    private var carLinkDirect: CarLinkDirect { runtime.outputResources.carLinkDirect }
    private var carLink: CarLinkRelay { runtime.outputResources.carLink }
    var onCarLifeState: ((String) -> Void)?
    var onCarLinkState: ((String) -> Void)?
    var onCarLinkPairing: ((CarLinkDirect.PairingRequest, UUID) -> Void)?
    var onCarLinkPairingEnded: (() -> Void)?
    private var carLinkPairingRun: UUID? // main queue only
    /// Main thread: the primary browser's screen changed.
    var onBrowserDisplay: ((BrowserDisplay?, UUID?) -> Void)?
    var onBrowserAudioRenegotiationNeeded: ((Bool) -> Void)?
    private var browserPreflightRun: UUID?
    private var browserAudioNegotiation = BrowserAudioNegotiation()
    private var pendingBrowserSource: ((ReceiverConfiguration) -> Void)?
    private var browserAudioChange = UUID()
    private var externalAudioPreflightRun: UUID?
    private var externalAudioNegotiation = BrowserAudioNegotiation()
    private var pendingExternalAudioSource: ((ReceiverConfiguration) -> Void)?
    private var externalAudioChange = UUID()
    private var externalAudioUsesEasyConn = false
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
    private var declaredJPEG: DeclaredJPEGOutput { runtime.outputResources.declaredJPEG }

    func setBMSOverlay(_ image: CGImage?, configuration: ANTBMSCardConfiguration) {
        queue.async { [weak self] in
            guard let self else { return }
            self.videoOutput.updateMapCard(image, configuration: configuration)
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
                self.requestExternalKeyFrameOnQueue(reason: "\(instrument.displayName)回连")
            }
            self.queue.asyncAfter(deadline: .now() + InstrumentRecoveryPolicy.staleVideoDelay) { [weak self] in
                guard let self, self.instrumentRecovery.reportStale(probe, generation: self.generation,
                    address: ReceiverConfiguration.wifiIPv4Address()) else { return }
                if instrument == .ninebot {
                    self.log(CWL("九号仪表已重新回应，但本机 CarPlay 未恢复新画面"))
                } else {
                    self.log("\(instrument.displayName)仪表已回连，但本机 CarPlay 未恢复新画面")
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == run else { return }
                    self.onStaleInstrumentSource?(instrument)
                }
            }
        }
    }

    func ninebotNavigationConfirmed() {
        queue.async { [weak self] in self?.ninebot.navigationConfirmed() }
    }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity?, advertise: Bool = true,
               preferredViewer: UUID? = nil, requestNinebotNavigation: (() -> Void)? = nil) {
        let listening = onListening
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            guard let sourceFactory = self.sourceFactory else {
                self.reportFailure(CWL("当前构建未包含本机 CarPlay 接收引擎。"))
                return
            }
            guard !self.requiresAccessoryIdentity || identity != nil else {
                self.reportFailure(CWL("需要导入 MFi 证书"))
                return
            }
            let launch: (ReceiverConfiguration) -> Void = { [weak self] configuration in
                guard let self else { return }
                let run = self.generation
                let engine = sourceFactory(self.queue, configuration)
                guard self.generation == run else { engine.stop(); return }
                let actualRequirement = engine.implementation.requiresAccessoryIdentity
                guard self.generation == run else { engine.stop(); return }
                guard actualRequirement == self.requiresAccessoryIdentity else {
                    engine.stop()
                    guard self.generation == run else { return }
                    self.fail("Projection source authentication requirement does not match composition")
                    return
                }
                do {
                    try self.runtime.activateSource(engine, prepareOutputs: {
                        self.usesKoveVideoLifecycle = configuration.motorcycleProfile?.transport == .kove450RRH264
                        self.inputState.configure(width: configuration.width, height: configuration.height)
                        self.startOutputs(configuration: configuration, preferredViewer: preferredViewer,
                                          requestNinebotNavigation: requestNinebotNavigation)
                    }, start: {
                        self.startCarWithin(engine: engine, configuration: configuration, identity: identity, advertise: advertise, onReady: listening)
                    })
                } catch {
                    // Registration did not transfer ownership to Core. Retire the
                    // rejected candidate explicitly; do not start any outputs.
                    engine.stop()
                    guard self.generation == run else { return }
                    self.fail("Projection source registration: \(error)")
                }
            }
            if configuration.requiresBrowserAudioReadiness && configuration.audioEnabled {
                self.startBrowserAudioPreflight(configuration: configuration, preferredViewer: preferredViewer, launch: launch)
            } else if (configuration.requiresCarLifeAudioReadiness || configuration.requiresEasyConnAudioReadiness) && configuration.audioEnabled {
                self.startExternalAudioPreflight(configuration: configuration, launch: launch)
            } else {
                launch(configuration)
            }
        }
    }
    // Preflight opens only the browser handshake listener, not a source or a
    // media route. Core still registers the real provider before media startup
    // and unconditionally owns shutdown of this listener on failure/cancel.
    private func startBrowserAudioPreflight(configuration: ReceiverConfiguration, preferredViewer: UUID?,
                                            launch: @escaping (ReceiverConfiguration) -> Void) {
        guard let port = configuration.videoOutputPort else { launch(configuration); return }
        let run = generation
        browserPreflightRun = run
        pendingBrowserSource = launch
        log("F04: waiting for an audio-capable browser before declaring CarPlay audio")
        videoOutput.start(port: port, securePort: configuration.secureVideoOutputPort,
            width: configuration.width, height: configuration.height, fps: configuration.maxFPS,
            performance: configuration.browserPerformance, showTouches: configuration.showTouches,
            preferredViewer: preferredViewer, browserAudio: false, mapEnabled: configuration.externalMapEnabled,
            configureCallbacks: { [weak self] output in
                self?.configureBrowserCallbacks(output, run: run)
                output.beginAudioReadiness(run: run, requiresAudioCapability: configuration.browserAudio)
                output.onAudioSinkReadiness = { [weak self] in
                    self?.queue.async { [weak self] in
                        guard let self, self.generation == run else { return }
                        self.resolveBrowserAudioPreflight(configuration: configuration, timedOut: false)
                        self.scheduleBrowserAudioRenegotiation()
                    }
                }
            })
        // No viewer must not prevent local video startup indefinitely.
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.generation == run else { return }
            self.resolveBrowserAudioPreflight(configuration: configuration, timedOut: true)
        }
    }
    private func resolveBrowserAudioPreflight(configuration: ReceiverConfiguration, timedOut: Bool) {
        guard let launch = pendingBrowserSource,
              let enabled = browserAudioNegotiation.resolve(ready: videoOutput.currentAudioSinkReady(run: generation), timedOut: timedOut) else { return }
        pendingBrowserSource = nil
        var admitted = configuration
        admitted.audioEnabled = enabled
        videoOutput.setInitialAudioAdmission(enabled && configuration.browserAudio)
        log("F04: browser readiness frozen for source negotiation; audio=\(enabled)")
        launch(admitted)
    }
    private func scheduleBrowserAudioRenegotiation() {
        let change = UUID(); browserAudioChange = change
        let run = generation
        guard browserPreflightRun == run,
              browserAudioNegotiation.needsRenegotiation(ready: videoOutput.currentAudioSinkReady(run: run)) else { return }
        // Ignore brief page reloads and other viewers joining/leaving. Never
        // mutate /info or SETUP admission in the existing control session.
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.generation == run, self.browserAudioChange == change else { return }
            let ready = self.videoOutput.currentAudioSinkReady(run: run)
            guard self.browserAudioNegotiation.needsRenegotiation(ready: ready) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == run, self.videoOutput.currentAudioSinkReady(run: run) == ready else { return }
                self.onBrowserAudioRenegotiationNeeded?(ready)
            }
        }
    }
    func recheckBrowserAudioAdmission() {
        queue.async { [weak self] in
            self?.scheduleBrowserAudioRenegotiation()
            self?.scheduleExternalAudioRenegotiation()
        }
    }
    private func startExternalAudioPreflight(configuration: ReceiverConfiguration,
                                            launch: @escaping (ReceiverConfiguration) -> Void) {
        let run = generation
        externalAudioPreflightRun = run
        pendingExternalAudioSource = launch
        externalAudioUsesEasyConn = configuration.requiresEasyConnAudioReadiness
        let onReadiness: () -> Void = { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.resolveExternalAudioPreflight(configuration: configuration, timedOut: false)
                self.scheduleExternalAudioRenegotiation()
            }
        }
        if externalAudioUsesEasyConn, let profile = configuration.motorcycleProfile, profile.isAutomotiveEasyConn {
            startEasyConnOutput(configuration: configuration, profile: profile, outputRun: run, onReadiness: onReadiness)
        } else if configuration.requiresCarLifeAudioReadiness {
            startCarLifeOutput(configuration: configuration, run: run, onReadiness: onReadiness)
        }
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.generation == run else { return }
            self.resolveExternalAudioPreflight(configuration: configuration, timedOut: true)
        }
    }
    private func currentExternalAudioSinkReady(run: UUID) -> Bool {
        guard externalAudioPreflightRun == run else { return false }
        return externalAudioUsesEasyConn ? motorcyclePXC.projectionReady : carLife.currentProjectionReady(run: run)
    }
    private func resolveExternalAudioPreflight(configuration: ReceiverConfiguration, timedOut: Bool) {
        guard let launch = pendingExternalAudioSource,
              let enabled = externalAudioNegotiation.resolve(ready: currentExternalAudioSinkReady(run: generation), timedOut: timedOut) else { return }
        pendingExternalAudioSource = nil
        var admitted = configuration
        admitted.audioEnabled = enabled
        log("F04: external projection readiness frozen for source negotiation; audio=\(enabled)")
        launch(admitted)
    }
    private func scheduleExternalAudioRenegotiation() {
        let change = UUID(); externalAudioChange = change
        let run = generation
        guard externalAudioPreflightRun == run,
              externalAudioNegotiation.needsRenegotiation(ready: currentExternalAudioSinkReady(run: run)) else { return }
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.generation == run, self.externalAudioChange == change else { return }
            let ready = self.currentExternalAudioSinkReady(run: run)
            guard self.externalAudioNegotiation.needsRenegotiation(ready: ready) else { return }
            let check: () -> Bool
            if self.externalAudioUsesEasyConn { check = self.motorcyclePXC.projectionReadinessCheck() }
            else { check = { [weak self] in self?.carLife.currentProjectionReady(run: run) == true } }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == run, check() == ready else { return }
                self.onBrowserAudioRenegotiationNeeded?(ready)
            }
        }
    }
    private func startEasyConnOutput(configuration: ReceiverConfiguration, profile: MotorcycleProfile,
                                     outputRun: UUID, onReadiness: (() -> Void)? = nil) {
        let address = configuration.motorcycleAddress ?? ""
        let state: (String) -> Void = self.makeOutputStateCallback(run: outputRun) { $0.onMotorcycleState?($1) }
        let log: (String) -> Void = { [weak self] in self?.log($0) }
        let keyframe: () -> Void = { [weak self] in self?.requestExternalKeyFrame(reason: "摩托车仪表解码恢复", expectedGeneration: outputRun) }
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
        let onNegotiatedCanvas: ((ProjectionVideoFormat) -> Void)? = profile.motoplayInitialCanvas != nil ? { [weak self] size in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation else { return }
                profile.rememberMotoplayCanvas(width: size.width, height: size.height, ssid: configuration.ssid)
            }
        } : nil
        self.motorcyclePXC.start(localAddress: configuration.address, targetAddress: address, ssid: configuration.ssid, phone: phone,
            profile: pxc, onState: state, onLog: log, requestKeyframe: keyframe,
            onGiveUp: onGiveUp, onReconnected: onReconnected,
            onAutomotiveTouches: automotiveTouchBridge,
            onEasyConnTouches: profile.motoplayInitialCanvas == nil ? easyConnTouchBridge : nil,
            onAutomotiveButton: { [weak self] action, isCurrent in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == generation, isCurrent() else { return }
                    if let control = CarPlayControl(rawValue: action) { self.pressOnQueue(control) }
                    else if let action = ProjectionPlaybackAction(rawValue: action) {
                        self.activeInput?.sendPlayback(action)
                    }
                }
            }, onAutomotiveState: self.makeOutputStateCallback(run: outputRun) { receiver, state in
                    receiver.onAutomotiveState?(state)
                    onReadiness?()
                }, onNegotiatedCanvas: onNegotiatedCanvas)
    }
    private func startCarLifeOutput(configuration: ReceiverConfiguration, run: UUID, onReadiness: (() -> Void)? = nil) {
        let input = makeOutputInputCallbacks(source: "carlife", run: run)
        carLife.start(targetAddress: configuration.carLifeAddress, width: configuration.width,
            height: configuration.height, fps: configuration.maxFPS, readinessRun: run, callbacks: .init(
                onLog: { [weak self] in self?.log($0) },
                onState: makeOutputStateCallback(run: run) { $0.onCarLifeState?($1) },
                onTouches: input.touches, onControl: input.control,
                onKeyframeRequest: { [weak self] in self?.requestExternalKeyFrame(reason: $0, expectedGeneration: run) },
                onProjectionReadiness: onReadiness))
    }
    private func makeAudioPolicy() -> DerPlayAudioPolicy {
        #if os(iOS)
        return DerPlayAudioPolicy(holdsBackgroundAudioSession: { AuxiliaryAudioLease.isHeld })
        #else
        return DerPlayAudioPolicy()
        #endif
    }
    private func startCarWithin(engine: ReceiverProjectionSource, configuration: ReceiverConfiguration, identity: AccessoryIdentity?,
                                advertise: Bool, onReady: ((UInt16) -> Void)?) {
        // Output startup may synchronously retire the selected source.
        // Do not invoke a retired provider even if it ignores isCurrent.
        guard runtime.isSourceCurrent(engine) else { return }
        let generation = self.generation
        engine.implementation.start(advertise: advertise,
            isCurrent: { [weak self, weak engine] in
                guard let self, let engine else { return false }
                return self.generation == generation && self.runtime.isSourceCurrent(engine)
            }, log: { [weak self] in self?.log($0) }, mainLog: { [weak self] in self?.onLog?($0) },
            onReady: { [weak self] actualPort in
                guard let self, self.generation == generation else { return }
                onReady?(actualPort)
            }, onFailure: { [weak self, weak engine] message in
                guard let self, let engine, self.generation == generation, self.runtime.isSourceCurrent(engine) else { return }
                self.fail(message)
            }, onConnection: { [weak self, weak engine] connection in
                guard let self, let engine, self.generation == generation, self.runtime.isSourceCurrent(engine) else { connection.cancel(); return }
                let retirement: SessionManager<NWConnection, SessionState>.ControlRetirement = self.usesKoveVideoLifecycle ? .onReadEnd : .onTransportEnd
                guard let (ticket, state) = self.sessionManager.admitControl(connection: connection, retirement: retirement, makeSession: {
                    engine.implementation.makeSession(audioPolicy: self.makeAudioPolicy(), useVerifiedStreams: self.usesKoveVideoLifecycle || configuration.externalMapEnabled)
                }, discardSession: { $0.stopMedia(retire: true) }) else { connection.cancel(); return }
                if configuration.tracksLocalOpeningPicture {
                    state.onStartupMilestone = { [weak self, weak state, weak connection] milestone in
                        guard let self, let state, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state) else { return }
                        self.reportStartupMilestone(milestone)
                    }
                }
                if case .hostPort(let host, _) = connection.endpoint { state.peerAddress = "\(host)" }
                engine.implementation.attach(connection, state: state, identity: identity,
                    isTransportCurrent: { [weak self] connection in
                        guard let self, self.generation == generation else { return false }
                        return self.sessionManager.isControlTransportCurrent(ticket, connection: connection, session: state)
                    }, isReceiving: { [weak self] connection in
                        guard let self, self.generation == generation else { return false }
                        return self.sessionManager.isControlReceiving(ticket, connection: connection, session: state)
                    }, onReady: { [weak self, weak connection] in
                        guard let self, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state) else { return }
                        if configuration.tracksLocalOpeningPicture { self.reportStartupMilestone(.controlTCP) }
                    }, configureMedia: { [weak self, weak connection] media in
                        guard let self, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state) else { return }
                        self.configureMedia(media, state: state, sessionID: ticket.id, configuration: configuration)
                    }, onCommand: { [weak self, weak connection] type, url in
                        guard let self, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state) else { return }
                        self.handleCarWithinCommand(type: type, url: url, state: state)
                    }, onVerified: { [weak self, weak connection] in
                        guard let self, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state),
                              let delivery = self.sessionManager.deliveryLifetime(id: ticket.id) else { return }
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.generation == generation, delivery.isReceiving else { return }
                            self.onControlVerified?()
                        }
                    }, onReadEnd: { [weak self] connection in
                        // Core invalidates the run before invoking provider.stop(). A
                        // synchronous provider callback must not retire sessions ahead
                        // of Core's ordered output/transport shutdown.
                        guard let self, self.generation == generation else { return }
                        self.sessionManager.finishControlRead(ticket, connection: connection, session: state,
                            retireVerification: self.retireDiagnosticControl, stop: { $0.stopMedia(retire: $1) }, cancel: { $0.cancel() })
                    }, onTerminal: { [weak self] connection in
                        guard let self, self.generation == generation else { return }
                        self.sessionManager.finishControlTransport(ticket, connection: connection, session: state,
                            retireVerification: self.retireDiagnosticControl, stop: { $0.stopMedia(retire: $1) })
                    }, log: { [weak self] in self?.log($0) })
            })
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
            let retiredRun = self.generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == retiredRun else { return }
                self.onInstrumentRecoveryExpired?(instrument)
            }
        }
    }

    private func fail(_ message: String) {
        log(message)
        stopOnQueue()
        notifyFailure()
    }

    private func reportFailure(_ message: String) {
        log(message)
        notifyFailure()
    }

    private func notifyFailure() {
        let run = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == run else { return }
            self.onFailure?()
        }
    }
    func replyToCarLinkPairing(_ value: String, request: UUID) {
        queue.async { [weak self] in self?.carLinkDirect.reply(value, to: request) }
    }

    /// Core retains the actual output objects and their unconditional ordered shutdown plan.
    private let runtime: DerPlayRuntime<NWConnection, SessionState, ReceiverProjectionSource, ReceiverOutputRegistry.Provider, ReceiverOutputResources>

    init(sourceFactory: SourceFactory?, requiresAccessoryIdentity: Bool = true) {
        self.sourceFactory = sourceFactory
        self.requiresAccessoryIdentity = sourceFactory != nil && requiresAccessoryIdentity
        let ownerQueue = DispatchQueue(label: "TDSCarKit.receiver")
        queue = ownerQueue
        runtime = DerPlayRuntime(maximumConnections: 8,
            outputs: ReceiverOutputResources(queue: ownerQueue).makeLifecycle())
    }

    private func makeOutputStateCallback<Value>(run: UUID, deliver: @escaping (NativeReceiver, Value) -> Void) -> (Value) -> Void {
        { [weak self] value in
            let delivery = { [weak self] in
                guard let self, self.runtime.isCurrent(run) else { return }
                deliver(self, value)
            }
            if Thread.isMainThread { delivery() }
            else { DispatchQueue.main.async { delivery() } }
        }
    }

    private func retireCarLinkPairing(run: UUID) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.carLinkPairingRun == run else { return }
            self.carLinkPairingRun = nil
            self.onCarLinkPairingEnded?()
        }
    }

    /// Installed on the browser server's owner queue after the previous server
    /// has stopped. Old callbacks retain their original run, even across queues.
    private func configureBrowserCallbacks(_ output: VideoOutputServer, run: UUID) {
        output.onLog = { [weak self] in self?.log($0) }
        output.onAirPlayReady = { [weak self] id in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.onAirPlayReady?(id)
            }
        }
        output.onState = { [weak self] message in
            guard let self, self.generation == run else { return }
            self.onVideoOutputState?(message)
        }
        output.onKeyframeRequest = { [weak self] reason in
            self?.queue.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.requestExternalKeyFrameOnQueue(reason: reason)
            }
        }
        output.onTouches = { [weak self] source, points in self?.touches(source: source, points, expectedGeneration: run) }
        output.onControl = { [weak self] in self?.press($0, expectedGeneration: run) }
        output.onDisplay = { [weak self] display, viewerID in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.onBrowserDisplay?(display, viewerID)
            }
        }
        output.onStaleBrowserSource = { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, self.generation == run,
                      !self.sessionManager.sessionValues.contains(where: { $0.media?.hasEventChannel == true }) else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == run else { return }
                    self.onStaleBrowserSource?()
                }
            }
        }
        output.onStruggling = { [weak self] peer, reason in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.onBrowserStruggling?(peer, reason)
            }
        }
    }

    /// Bind external input to the run that installed its provider. Delivery
    /// is checked by the existing receiver queue, not just at enqueue.
    private func makeOutputInputCallbacks(source: String, run: UUID)
        -> (touches: ([TouchPoint]) -> Void, control: (CarPlayControl) -> Void) {
        (
            touches: makeProjectionTouchBridge(source: source, generation: run),
            control: { [weak self] control in self?.press(control, expectedGeneration: run) }
        )
    }

    private func startOutputs(configuration: ReceiverConfiguration, preferredViewer: UUID?,
                              requestNinebotNavigation: (() -> Void)?) {
        let outputRun = generation
        let resolvedCFMotoTarget = configuration.cfmotoAddress.flatMap { $0.isEmpty ? nil : $0 }
            ?? PxcConnection.gateway(for: configuration.address)
        let selection = ReceiverOutputRegistry.Selection(
            zeeho: configuration.zeehoAddress != nil,
            cfmoto: configuration.cfmotoProfile != nil && resolvedCFMotoTarget != nil,
            motorcycle: configuration.motorcycleProfile != nil,
            eylink: configuration.eylinkProfile != nil,
            ninebot: configuration.ninebotAddress != nil,
            declaredJPEG: configuration.declaredProtocolOutput?.engine == .declaredJPEGV1,
            tailingSeven: configuration.tailingSevenAddress != nil,
            tailing: configuration.tailingAddress != nil,
            zxmoto: configuration.zxmotoAddress.map { !$0.isEmpty } ?? false,
            carLife: configuration.carLifeEnabled,
            carLinkDirect: configuration.carLinkHeadUnitAddress != nil,
            carLinkRelay: configuration.carLinkRelayAddress != nil,
            browser: configuration.videoOutputPort != nil)
        let selectedProviders = selection.providers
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
                        onState: self.makeOutputStateCallback(run: outputRun) { $0.onZeehoState?($1) },
                        onLog: { [weak self] in self?.log($0) },
                        requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: "极核 6.2 寸解码恢复", expectedGeneration: outputRun) },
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
                        onState: self.makeOutputStateCallback(run: outputRun) { $0.onZeehoState?($1) },
                        onLog: { [weak self] in self?.log($0) },
                        onInput: configuration.zeehoHandlebarInput ? { [weak self, token = self.generation] event in
                            self?.handleZeehoInput(event, generation: token)
                        } : nil,
                        requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: CWL("极核解码恢复"), expectedGeneration: outputRun) })
                }
            }
        }
        providers[.cfmoto] = {
            if let profile = configuration.cfmotoProfile, let target = resolvedCFMotoTarget {
                let run = self.generation
                let output = profile == .sixInch ? self.cfmoto62 : self.cfmoto5
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "CarWithin",
                    versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
                    model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                    width: configuration.width, height: configuration.height, rotation: 1)
                output.start(localAddress: configuration.address, targetAddress: target, phone: phone, profile: profile,
                             onState: self.makeOutputStateCallback(run: outputRun) { $0.onCfmotoState?($1) },
                             onLog: { [weak self] in self?.log($0) },
                             requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: "春风解码恢复", expectedGeneration: outputRun) },
                             onGiveUp: { [weak self] in self?.expireInstrumentRecovery(.cfmoto, run: run) },
                             onReconnected: { [weak self] address in self?.watchVideoAfterReconnect(.cfmoto, address: address, run: run) })
            }
        }
        providers[.motorcycle] = {
            if let profile = configuration.motorcycleProfile {
                let address = configuration.motorcycleAddress ?? ""
                let state: (String) -> Void = self.makeOutputStateCallback(run: outputRun) { $0.onMotorcycleState?($1) }
                let log: (String) -> Void = { [weak self] in self?.log($0) }
                let keyframe: () -> Void = { [weak self] in self?.requestExternalKeyFrame(reason: "摩托车仪表解码恢复", expectedGeneration: outputRun) }
                if profile.transport == .kove800XEY {
                    self.kove800XEY.start(targetAddress: address.isEmpty ? profile.defaultAddress : address,
                                          width: profile.width, height: profile.height, onState: state, onLog: log, requestKeyframe: keyframe)
                } else if profile.transport == .kove24 {
                    self.kove24.start(localAddress: configuration.address, profile: Kove800XProfile(topPadding: 110),
                        onState: state, onLog: log, onControl: self.makeOutputInputCallbacks(source: "kove24", run: outputRun).control,
                        requestKeyframe: keyframe)
                } else if profile.transport == .easyConn {
                    guard self.externalAudioPreflightRun != self.generation || !self.externalAudioUsesEasyConn else { return }
                    self.startEasyConnOutput(configuration: configuration, profile: profile, outputRun: outputRun)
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
                                  onState: self.makeOutputStateCallback(run: outputRun) { $0.onEylinkState?($1) },
                                  onLog: { [weak self] in self?.log($0) },
                                  requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: "ZXMOTO 解码恢复", expectedGeneration: outputRun) })
            }
        }
        providers[.ninebot] = {
            if let target = configuration.ninebotAddress {
                let run = self.generation
                self.ninebot.start(localAddress: configuration.address, targetAddress: target, mode: configuration.ninebotMode,
                    onState: self.makeOutputStateCallback(run: outputRun) { $0.onNinebotState?($1) },
                    onLog: { [weak self] in self?.log($0) },
                    requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: CWL("九号解码恢复"), expectedGeneration: outputRun) },
                    currentWiFiAddress: ReceiverConfiguration.wifiIPv4Address,
                    waitsForNavigationAfterLoss: requestNinebotNavigation != nil,
                    requestNavigation: { [weak self] in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.runtime.isCurrent(outputRun) else { return }
                            requestNinebotNavigation?()
                        }
                    },
                    onTransportRecovered: { [weak self] address in self?.watchVideoAfterReconnect(.ninebot, address: address, run: run) })
            }
        }
        providers[.declaredJPEG] = {
            if let preset = configuration.declaredProtocolOutput, preset.engine == .declaredJPEGV1 {
                self.declaredJPEG.start(local: configuration.address, preset: preset,
                    state: self.makeOutputStateCallback(run: outputRun) { receiver, message in
                        receiver.log(message)
                        receiver.onTailingState?(message)
                    },
                    keyframe: { [weak self] in self?.requestExternalKeyFrame(reason: CWL("自定义仪表协议"), expectedGeneration: outputRun) })
            }
        }
        providers[.tailingSeven] = {
            if let target = configuration.tailingSevenAddress {
                self.tailingSeven.start(local: configuration.address, instrument: target, state: self.makeOutputStateCallback(run: outputRun) { $0.onTailingState?($1) }, log: { [weak self] in self?.log($0) },
                requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: "台铃 7 寸视频连接", expectedGeneration: outputRun) })
            }
        }
        providers[.tailing] = {
            if let target = configuration.tailingAddress {
                self.tailing.onLog = { [weak self] in self?.log($0) }
                self.tailing.onState = self.makeOutputStateCallback(run: outputRun) { $0.onTailingState?($1) }
                self.tailing.onKeyframeRequest = { [weak self] in self?.requestExternalKeyFrame(reason: CWL("台铃解码恢复"), expectedGeneration: outputRun) }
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
                    onState: self.makeOutputStateCallback(run: outputRun) { $0.onZxMotoState?($1) },
                    onLog: { [weak self] in self?.log($0) },
                    requestKeyframe: { [weak self] in self?.requestExternalKeyFrame(reason: CWL("ZxMoto 解码恢复"), expectedGeneration: outputRun) })
            }
        }
        providers[.carLife] = {
            guard self.externalAudioPreflightRun != self.generation else { return }
            if configuration.carLifeEnabled {
                self.startCarLifeOutput(configuration: configuration, run: outputRun)
            }
        }
        providers[.carLinkDirect] = {
            if let address = configuration.carLinkHeadUnitAddress, let localIP = ReceiverConfiguration.wifiIPv4Address() {
                self.carLinkDirect.onState = { [weak self] status in
                    self?.log(status)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(outputRun) else { return }
                        self.onCarLinkState?(status)
                    }
                }
                self.carLinkDirect.onPairing = { [weak self] request, id in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(outputRun) else { return }
                        self.carLinkPairingRun = outputRun
                        self.onCarLinkPairing?(request, id)
                    }
                }
                self.carLinkDirect.onPairingEnded = { [weak self] in
                    self?.retireCarLinkPairing(run: outputRun)
                }
                let input = self.makeOutputInputCallbacks(source: "carlink-direct", run: outputRun)
                self.carLinkDirect.onTouches = input.touches
                self.carLinkDirect.onControl = input.control
                self.carLinkDirect.onKeyframe = { [weak self] in self?.requestExternalKeyFrame(reason: CWL("CarLink 直连"), expectedGeneration: outputRun) }
                self.carLinkDirect.start(headUnit: address, localIP: localIP, fps: configuration.maxFPS)
            } else if configuration.carLinkHeadUnitAddress != nil {
                self.makeOutputStateCallback(run: outputRun) { (receiver: NativeReceiver, status: String) in
                    receiver.onCarLinkState?(status)
                }(CWL("请先加入 CarLink 车机可访问的 Wi-Fi。"))
            }
        }
        providers[.carLinkRelay] = {
            if let address = configuration.carLinkRelayAddress {
                self.carLink.onState = { [weak self] status in
                    self?.log(status)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(outputRun) else { return }
                        self.onCarLinkState?(status)
                    }
                }
                let input = self.makeOutputInputCallbacks(source: "carlink-relay", run: outputRun)
                self.carLink.onTouches = input.touches
                self.carLink.onControl = input.control
                self.carLink.onKeyframe = { [weak self] in self?.requestExternalKeyFrame(reason: CWL("CarLink 中继"), expectedGeneration: outputRun) }
                self.carLink.start(host: address, port: ReceiverConfiguration.carLinkRelayPort, fps: configuration.maxFPS)
            }
        }
        providers[.browser] = {
            guard self.browserPreflightRun != self.generation else { return }
            if let port = configuration.videoOutputPort {
                let run = self.generation
                self.videoOutput.start(port: port, securePort: configuration.secureVideoOutputPort,
                                       width: configuration.width, height: configuration.height, fps: configuration.maxFPS,
                                       performance: configuration.browserPerformance, showTouches: configuration.showTouches,
                                       preferredViewer: preferredViewer, browserAudio: configuration.effectiveBrowserAudio, mapEnabled: configuration.externalMapEnabled,
                                       airPlayStreamID: configuration.airPlayStreamID, airPlayAddress: configuration.address,
                                       configureCallbacks: { [weak self] output in self?.configureBrowserCallbacks(output, run: run) })
            }
        }
        let selectedActions = providers.filter { selectedProviders.contains($0.key) }
        runtime.startSelectedOutputs(actions: selectedActions, selected: selectedProviders)
    }

    func requestHondaMirrorPage(completion: @escaping (Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { DispatchQueue.main.async { completion(false) }; return }
            let run = self.generation
            self.motorcyclePXC.requestMirrorPage { [weak self] sent in
                guard let self else { DispatchQueue.main.async { completion(false) }; return }
                self.queue.async {
                    let current = sent && self.generation == run
                    DispatchQueue.main.async { completion(current) }
                }
            }
        }
    }

    func stop() { queue.async { [weak self] in self?.stopOnQueue() } }
    private var activeInput: ProjectionInputEndpoint? { sessionManager.sessionValues.first(where: { $0.media != nil })?.media }
    /// All fingers currently held by `source` (normalized 0…1); an empty list releases them.
    func touches(source: String, _ points: [TouchPoint], expectedGeneration: UUID? = nil) {
        queue.async { [weak self] in
            guard let self, expectedGeneration == nil || self.generation == expectedGeneration else { return }
            // A secondary display has no HID target. Keep the main local surface interactive.
            guard source == "local" || points.isEmpty || !self.sessionManager.sessionValues.contains(where: {
                ($0.media as? any ReceiverSecondaryDisplayMedia)?.externalMapEnabled == true
            }) else { return }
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

    func press(_ control: CarPlayControl, expectedGeneration: UUID? = nil) {
        queue.async { [weak self] in
            guard let self, expectedGeneration == nil || self.generation == expectedGeneration else { return }
            self.pressOnQueue(control)
        }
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
    /// Local decoder recovery always targets the interactive primary display.
    func requestKeyFrame(reason: String, expectedGeneration: UUID? = nil) {
        queue.async { [weak self] in
            guard let self, expectedGeneration == nil || self.generation == expectedGeneration else { return }
            self.requestKeyFrameOnQueue(reason: reason)
        }
    }
    /// Output decoders request the picture that the external route currently carries.
    /// Bind the request to the run that installed the output callbacks.
    private func requestExternalKeyFrame(reason: String, expectedGeneration: UUID) {
        queue.async { [weak self] in
            guard let self, self.generation == expectedGeneration else { return }
            self.requestExternalKeyFrameOnQueue(reason: reason)
        }
    }
    private func requestExternalKeyFrameOnQueue(reason: String) {
        let maps = sessionManager.sessionValues.compactMap { $0.media as? any ReceiverSecondaryDisplayMedia }
        if let map = maps.first(where: { $0.showingExternalMap }) { map.requestMapKeyFrame() }
        else { requestKeyFrameOnQueue(reason: reason) }
    }
    private func requestKeyFrameOnQueue(reason: String) {
        guard keyFrameRecovery.request(reason: reason, now: DispatchTime.now().uptimeNanoseconds) else { return }
        sendKeyFrameRequest()
    }
    private func sendKeyFrameRequest(to previous: (any ReceiverMediaSession)? = nil) {
        guard usesKoveVideoLifecycle else { sendLegacyKeyFrameRequest(); return }
        guard let request = keyFrameRecovery.pendingSince else { return }
        let source = koveVideoSource.currentSource
        let available = sessionManager.sessionValues.compactMap(\.media).filter {
            $0.hasEventChannel && (source == nil || $0.outputVideoSourceID == source)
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
                  ((media as? any ReceiverSecondaryDisplayMedia)?.externalMapEnabled == true ||
                   self.koveVideoSource.currentSource == source) else { return }
            self.sendKeyFrameRequest(to: media)
        }
    }
    private func sendLegacyKeyFrameRequest() {
        guard keyFrameRecovery.pendingSince != nil else { return }
        guard let media = sessionManager.sessionValues.first(where: { $0.media?.hasEventChannel == true })?.media else { return }
        guard attemptKeyFrameRequest(to: media) else { return }
        let run = generation, request = keyFrameRecovery.pendingSince, sent = keyFrameRecovery.lastAttemptUptime
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.generation == run, self.keyFrameRecovery.pendingSince == request,
                  self.keyFrameRecovery.lastAttemptUptime == sent else { return }
            self.sendLegacyKeyFrameRequest()
        }
    }
    private func attemptKeyFrameRequest(to media: any ReceiverMediaSession) -> Bool {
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
        let retiringRun = generation
        pendingBrowserSource = nil; browserPreflightRun = nil
        browserAudioNegotiation = BrowserAudioNegotiation(); browserAudioChange = UUID()
        pendingExternalAudioSource = nil; externalAudioPreflightRun = nil
        externalAudioNegotiation = BrowserAudioNegotiation(); externalAudioChange = UUID(); externalAudioUsesEasyConn = false
        runtime.stop(cancelListener: { $0.stop() }, resetBeforeOutputs: {
            instrumentRecovery.reset()
            receivedBrowserVideo = false
            retireCarLinkPairing(run: retiringRun)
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
    private typealias SessionState = ReceiverControlSession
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
    private func makeProjectionRouter(configuration: ReceiverConfiguration, media: any ReceiverMediaSession,
                                      isMediaCurrent: @escaping () -> Bool) -> MediaRouter {
        let router = runtime.makeMediaRouter()
        guard !router.isRetired else { return router }
        let routeRun = generation
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.1"
        func add(_ id: String, observer: Bool = false, _ receive: @escaping (NativeReceiver, Data, VideoCodec, Bool) -> Void) {
            let callback: (ProjectionVideoFrame) -> Void = { [weak self] frame in
                guard let self else { return }
                let codec: VideoCodec
                switch frame.codec {
                case .h264: codec = .h264
                case .hevc: codec = .h265
                case .jpeg: return // This CarPlay source never emits JPEG.
                @unknown default: return // Do not route an unknown SDK codec as H.264/HEVC.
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
        // Disabled browser/AirPlay output must not parse or cache every frame.
        if configuration.videoOutputPort != nil {
            add("browser") { owner, data, codec, _ in owner.videoOutput.append(data, codec: codec, isCurrent: isMediaCurrent) }
            add("browser-first-video", observer: true) { owner, _, _, keyframe in
                if keyframe, !owner.receivedBrowserVideo {
                    owner.receivedBrowserVideo = true
                    DispatchQueue.main.async { [weak owner] in
                        guard let owner, owner.generation == routeRun else { return }
                        owner.onFirstBrowserVideo?()
                    }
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
                    DispatchQueue.main.async { [weak owner] in
                        guard let owner, owner.generation == routeRun else { return }
                        owner.onFirstInstrumentVideo?()
                    }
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
                    guard let media, owner.koveVideoSource.accepts(media.outputVideoSourceID) else { return }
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
            add("zxmoto") { owner, data, codec, keyframe in owner.zxmoto.append(data, codec: codec, keyframe: keyframe) }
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

    private func configureMedia(_ media: any ReceiverMediaSession, state: SessionState, sessionID: UUID, configuration: ReceiverConfiguration) {
        guard let delivery = sessionManager.deliveryLifetime(id: sessionID) else { return }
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
            let outputState: (UUID, Bool) -> Void = { [weak self, weak media, weak state] source, active in
                guard let self, let media, let state, self.generation == run, state.media === media else { return }
                if active {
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
                                self.requestExternalKeyFrameOnQueue(reason: "KOVE450RR source recovery")
                            }
                        })
                } else if let token = self.koveVideoSource.end(source) {
                    self.motorcycle.stop(koveReason: "CarPlay source ended")
                    self.log("KOVE450RR source video ended; closed cluster sockets and discarded cached picture")
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.koveVideoSource.isCurrent(token) else { return }
                        self.onMotorcycleState?(CWL("CarPlay 视频源已断开，等待重新连接。"))
                    }
                }
            }
            // Primary decoder recovery is independent of the selected external picture.
            media.onVideoSourceState = { [weak self, weak media, weak state] source, active in
                guard let self, let media, let state, self.generation == run, state.media === media else { return }
                if active || self.koveVideoSource.currentSource == nil ||
                    self.koveVideoSource.accepts(media.outputVideoSourceID) || self.koveVideoSource.accepts(source) {
                    self.keyFrameRecovery.resetSource()
                }
                if (media as? any ReceiverSecondaryDisplayMedia)?.externalMapEnabled != true {
                    outputState(source, active)
                }
            }
            (media as? any ReceiverSecondaryDisplayMedia)?.onExternalVideoSourceState = outputState
        }
        let run = generation
        let isCurrent = { [weak self] in self?.runtime.isCurrent(run) == true && delivery.isMediaCurrent }
        if configuration.effectiveBrowserAudio {
            // Audio renders on a separate owner queue. The same run check is
            // evaluated again after the browser queue receives the wire packet.
            let audioRouter = AudioRouter<AVAudioPCMBuffer>(outputs: [{ [weak self] packet in
                self?.videoOutput.appendAudio(packet.buffer, stream: packet.streamID,
                    stamp: packet.browserClockMicroseconds, isCurrent: isCurrent)
            }])
            media.onBrowserAudio = { stream, buffer, stamp in
                audioRouter.publish(ProjectionDecodedAudioPacket(buffer: buffer, streamID: stream, browserClockMicroseconds: stamp))
            }
        }
        inputState.applyAppearance(to: media)
        let projectionFrames = makeProjectionRouter(configuration: configuration, media: media, isMediaCurrent: isCurrent)
        let previewRun = generation
        let routesExternalSeparately = configureExternalProjection(media, state: state, sessionID: sessionID,
            configuration: configuration, projectionFrames: projectionFrames, previewRun: previewRun)
        var reportedProjectionVideo = false
        let projectionVideoReady = onProjectionVideoReady
        let source = ReceiverVideoSourceAdapter()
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
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.runtime.isCurrent(previewRun), delivery.isMediaCurrent else { return }
                    projectionVideoReady()
                }
            }
            if keyframe, self.koveVideoSource.currentSource == nil || self.koveVideoSource.accepts(media.outputVideoSourceID) {
                self.keyframeArrived()
            }
            if !routesExternalSeparately { projectionFrames.publish(frame) }
            guard !projectionFrames.isRetired else { return }
            switch self.previewFlow.admit(isKeyFrame: keyframe) {
            case .skip: return
            case .requestKeyFrame:
                self.requestKeyFrameOnQueue(reason: CWL("本机显示积压")); return
            case .deliver: break
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let current = self.runtime.isCurrent(previewRun) && delivery.isMediaCurrent
                #if DEBUG
                let mainStarted = ProcessInfo.processInfo.systemUptime
                #endif
                if current { self.onVideo?(data, codec) }
                #if DEBUG
                let mainElapsed = ProcessInfo.processInfo.systemUptime - mainStarted
                #endif
                self.queue.async { [weak self] in
                    guard let self else { return }
                    // The existing backlog counts every queued delivery across run
                    // resets. Retired frames must still release their admission.
                    self.previewFlow.consumed()
                    #if DEBUG
                    guard current, self.runtime.isCurrent(previewRun) else { return }
                    self.diagnosticMainDelay = max(self.diagnosticMainDelay, mainStarted - diagnosticArrival)
                    self.diagnosticMainWork = max(self.diagnosticMainWork, mainElapsed)
                    #endif
                }
            }
        }
        source.connect(to: media, accepting: { [weak self, weak media, weak state] in
            guard let self, let media, let state, self.runtime.isCurrent(previewRun) else { return false }
            // Video callbacks are on the receiver owner queue. Legacy EOF
            // deliberately retains the session until terminal; fully retired
            // sessions and replaced media must not publish in the same run.
            return self.sessionManager.session(id: sessionID) === state && state.media === media
        })
    }

    private func configureExternalProjection(_ media: any ReceiverMediaSession, state: SessionState, sessionID: UUID,
                                             configuration: ReceiverConfiguration, projectionFrames: MediaRouter, previewRun: UUID) -> Bool {
        // Only the opted-in, admitted native media session selects the external picture.
        // Both main fallback and map traverse the existing Core output route plan.
        let secondary = configuration.externalMapEnabled ? media as? any ReceiverSecondaryDisplayMedia : nil
        if let secondary, configuration.videoOutputPort != nil {
            let previousState = secondary.onExternalVideoSourceState
            secondary.onExternalVideoSourceState = { [weak self] source, active in
                previousState?(source, active)
                // Session retirement removes the registry entry before calling stopMedia.
                // The browser owns the selected picture ID, so retire only that ID,
                // including on EOF. An old session cannot clear a replacement picture.
                guard !active, let self, self.runtime.isCurrent(previewRun) else { return }
                self.videoOutput.retireExternalPicture(sourceID: source)
            }
        }
        secondary?.enableExternalMap(output: { [weak self, weak media, weak state] data, codec, map, changed in
            guard let self, let media, let state, self.runtime.isCurrent(previewRun),
                  self.sessionManager.session(id: sessionID) === state, state.media === media else { return }
            if changed {
                self.log(map ? "外接画面切换到副屏地图" : "外接画面切换到主屏")
                if configuration.videoOutputPort != nil {
                    self.videoOutput.switchBrowserScreen(codec: codec, map: map, sourceID: media.outputVideoSourceID)
                }
            }
            let keyframe = changed || ((try? AnnexB.unitRanges(in: data))?.contains {
                codec.isRandomAccess(firstByte: data[$0.lowerBound])
            } ?? false)
            projectionFrames.publish(ProjectionVideoFrame(data: data, codec: codec == .h264 ? .h264 : .hevc,
                presentationTimeNanoseconds: nil, isKeyFrame: keyframe))
        }, resumeMain: { [weak self, weak media, weak state] in
            guard let self, let media, let state, self.runtime.isCurrent(previewRun),
                  self.sessionManager.session(id: sessionID) === state, state.media === media else { return }
            self.requestKeyFrameOnQueue(reason: "副屏切回主屏")
        })
        return secondary?.externalMapEnabled == true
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

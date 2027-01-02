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
    // Reuse the old performance window in release builds. Source FPS/bytes/gaps
    // already belong to ProjectionVideoDiagnostics; do not sample CPU per window here.
    private var diagnosticStarted = ProcessInfo.processInfo.systemUptime
    private var diagnosticWork = 0.0, diagnosticMainDelay = 0.0, diagnosticMainWork = 0.0
    private var diagnosticPreviewPeak = 0, diagnosticPreviewSubmitted = 0
    private func resetPerformance(now: TimeInterval) {
        diagnosticStarted = now
        diagnosticWork = 0; diagnosticMainDelay = 0; diagnosticMainWork = 0
        diagnosticPreviewPeak = 0; diagnosticPreviewSubmitted = 0
    }
    private func recordPerformance(now: TimeInterval, work: Double) {
        diagnosticWork = max(diagnosticWork, work)
        diagnosticPreviewPeak = max(diagnosticPreviewPeak, previewFlow.inFlight)
        guard now - diagnosticStarted >= 5 else { return }
        log(String(format: "DerPlay video preview receiverWorkMaxMs=%.1f previewQueuePeak=%d previewSubmitted=%d mainQueueMaxMs=%.1f mainSubmitMaxMs=%.1f",
            diagnosticWork * 1000, diagnosticPreviewPeak, diagnosticPreviewSubmitted,
            diagnosticMainDelay * 1000, diagnosticMainWork * 1000))
        resetPerformance(now: now)
    }
    private var keyFrameRecovery = KeyFrameRecovery()
    private var touchDiagnostics = ProjectionTouchDiagnostics()
    private var inputState = ProjectionInputState(contactCount: ProjectionDisplayCompatibility.touchContacts)
    private var generation: UUID { runtime.generation }
    private var usesKoveVideoLifecycle = false
    // Confined to NativeReceiver.queue. A newer dashboard poll supersedes any older
    // provider read that is still waiting on a protocol-specific queue.
    private var outputPictureReadID: UUID?
    func readBrowserPlayerStats(_ completion: @escaping (String) -> Void) { videoOutput.readPlayerStats(completion) }
    enum OutputPictureMode { case browser, carLife, carLinkDirect, easyConn, cfmoto5, cfmoto62, tailing, tailingSeven, ninebot, zeeho, zeeho62, kove24, kove800XEY, eylink, zxmoto, motorcycle, declared, unavailable }
    func readOutputPicture(mode: OutputPictureMode, completion: @escaping (OutputPictureSnapshot?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let run = self.generation
            let readID = UUID()
            self.outputPictureReadID = readID
            let deliver: (OutputPictureSnapshot?) -> Void = { [weak self] value in
                guard let self else { return }
                self.queue.async { [weak self] in
                    guard let self, self.outputPictureReadID == readID, self.runtime.isCurrent(run) else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(run) else { completion(nil); return }
                        completion(value)
                    }
                }
            }
            switch mode {
            case .browser: self.videoOutput.readOutputPicture(deliver)
            case .carLife: self.carLife.readOutputPicture(deliver)
            case .carLinkDirect: deliver(self.carLinkDirect.outputPictureSnapshot())
            case .easyConn: deliver(self.motorcyclePXC.outputPictureSnapshot())
            case .cfmoto5: deliver(self.cfmoto5.outputPictureSnapshot())
            case .cfmoto62: deliver(self.cfmoto62.outputPictureSnapshot())
            case .tailing: deliver(self.tailing.outputPictureSnapshot())
            case .tailingSeven: deliver(self.tailingSeven.outputPictureSnapshot())
            case .ninebot: self.ninebot.readOutputPicture(deliver)
            case .zeeho: deliver(self.zeeho.outputPictureSnapshot())
            case .zeeho62: deliver(self.zeeho62.outputPictureSnapshot())
            case .kove24: deliver(self.kove24.outputPictureSnapshot())
            case .kove800XEY: self.kove800XEY.readOutputPicture(deliver)
            case .eylink: deliver(self.eylink.outputPictureSnapshot())
            case .zxmoto: self.zxmoto.readOutputPicture(deliver)
            case .motorcycle: deliver(self.motorcycle.outputPictureSnapshot())
            case .declared: deliver(self.declaredJPEG.outputPictureSnapshot())
            case .unavailable: deliver(nil)
            }
        }
    }
    enum AudioEvidenceMode { case browser, carLife, genericEasyConn }
    func readAudioEvidence(mode: AudioEvidenceMode,
                           completion: @escaping ([ReceiverAudioStreamEvidence], [Int: Int]) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let run = self.generation
            let streamEvidence = { [weak self] () -> [ReceiverAudioStreamEvidence] in
                guard let self, let id = self.verifiedControlSessionID,
                      let media = self.sessionManager.session(id: id)?.media as? any ReceiverAudioEvidenceSession,
                      media.audioEvidenceEnabled else { return [] }
                return media.acceptedAudioEvidence
            }
            let deliver: ([ReceiverAudioStreamEvidence], [Int: Int]) -> Void = { [weak self] streams, channels in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.runtime.isCurrent(run) else { return }
                    completion(streams, channels)
                }
            }
            switch mode {
            case .browser: deliver(streamEvidence(), [:])
            case .genericEasyConn: deliver(streamEvidence(), self.motorcyclePXC.confirmedGenericAudioChannels())
            case .carLife:
                self.carLife.readAudioChannels(run: run) { [weak self] channels in
                    self?.queue.async { [weak self] in
                        guard let self, self.runtime.isCurrent(run) else { return }
                        deliver(streamEvidence(), channels)
                    }
                }
            }
        }
    }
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
    struct NativePCMFormatSnapshot: Equatable, Sendable {
        let formatID: UInt32
        let formatFlags: UInt32
        let commonFormat: UInt
        let bitsPerChannel: UInt32
        let isInterleaved: Bool
        init(_ format: AVAudioFormat) {
            let description = format.streamDescription.pointee
            formatID = description.mFormatID
            formatFlags = description.mFormatFlags
            commonFormat = UInt(format.commonFormat.rawValue)
            bitsPerChannel = description.mBitsPerChannel
            isInterleaved = format.isInterleaved
        }
    }
    var onNativePCMFormat: ((NativePCMFormatSnapshot) -> Void)?
    var onCarLifeH264Request: ((Bool) -> Void)?
    var onGenericH264Request: ((Bool?) -> Void)?
    var onCarLifePreparedConfiguration: ((ReceiverConfiguration) -> Void)?
    var onEasyConnPreparedConfiguration: ((ReceiverConfiguration, ProjectionVideoFormat?) -> Void)?
    var onNativeInputRenegotiationNeeded: ((Bool) -> Void)?
    var onCarLifeVideoNegotiation: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)?
    var onGenericEasyConnVideoNegotiation: ((ProjectionVideoFormat) -> Void)?
    var onCarLifeState: ((String) -> Void)?
    var onCarLinkState: ((String) -> Void)?
    var onCarLinkPairing: ((CarLinkDirect.PairingRequest, UUID) -> Void)?
    var onCarLinkPairingEnded: (() -> Void)?
    private var carLinkPairingRun: UUID? // main queue only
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
    var onSourceVideoClosed: (() -> Void)?
    var onVideo: ((Data, VideoCodec, [Range<Int>]?) -> Void)?
    var onProjectionVideoReady: (() -> Void)?
    // Receiver queue only.
    private var lastProjectionPictureAt: UInt64?
    private var checkingVideoRecovery = false
    private var verifiedControlSessionID: UUID?
    var onAutomotiveState: ((AutomotiveEasyConnAdapter.ProjectionState) -> Void)?
    var onFirstBrowserVideo: (() -> Void)?
    private var receivedBrowserVideo = false
    var onVideoOutputState: ((String) -> Void)?
    var onFailure: (() -> Void)?
    var onInstrumentRecoveryExpired: ((ReconnectingInstrument) -> Void)?

    /// Reclaim only the non-legacy Zeeho render caches, on their existing owner queues.
    func discardZeehoRenderCaches() {
        queue.async { [weak self] in self?.zeeho.discardRenderCaches() }
    }

    private var declaredJPEG: DeclaredJPEGOutput { runtime.outputResources.declaredJPEG }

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
                    self.log(CWL("九号车机已重新回应，但本机 CarPlay 未恢复新画面"))
                } else {
                    self.log("\(instrument.displayName)车机已回连，但本机 CarPlay 未恢复新画面")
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

    private var browserPreflightFinish: (() -> Void)?

    private func finishBrowserPreflight(run: UUID) {
        guard runtime.isCurrent(run), let finish = browserPreflightFinish else { return }
        browserPreflightFinish = nil
        finish()
    }

    func start(configuration: ReceiverConfiguration, identity: AccessoryIdentity?, advertise: Bool = true,
               preferredViewer: UUID? = nil, requestNinebotNavigation: (() -> Void)? = nil,
               prepareBrowserConfiguration: ((ReceiverConfiguration) -> ReceiverConfiguration?)? = nil) {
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
            let startupRun = self.generation
            var launched = false
            var carLifeStarted = false
            var easyConnStarted = false
            var browserStarted = false
            let scopedInput = configuration.audioEnabled && !configuration.usesCarLinkAAC &&
                ((configuration.carLifeEnabled && configuration.motorcycleProfile == nil) || configuration.usesGenericEasyConnAudio)
            let launch: (ReceiverConfiguration) -> Void = { [weak self] requestedConfiguration in
                guard let self, self.runtime.isCurrent(startupRun), !launched else { return }
                launched = true
                let run = self.generation
                var resolved = requestedConfiguration
                if resolved.audioEnabled && !resolved.usesCarLinkAAC &&
                    ((resolved.carLifeEnabled && resolved.motorcycleProfile == nil) || resolved.usesGenericEasyConnAudio) {
                    let carLife = resolved.carLifeEnabled
                    resolved.nativeAccessoryInputUnavailable = { [weak self] in
                        self?.currentNativeInputReport(run: run, carLife: carLife)
                    }
                }
                let configuration = resolved
                // The peer AAC capability remains owned by CarLifeOutput and
                // VideoOutputServer. It selects compressed forwarding vs PCM,
                // not the native receiver's ability to decode AAC.
                if configuration.nativeMusicAACMask(rates: configuration.nativeMusicSampleRates,
                                                    channels: configuration.nativeMusicChannels) == 0xc00000 {
                    self.log("Native AAC-LC media receive compatibility enabled; external output uses its existing AAC/PCM admission")
                }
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
                                          requestNinebotNavigation: requestNinebotNavigation, carLifeAlreadyStarted: carLifeStarted,
                                          easyConnAlreadyStarted: easyConnStarted, browserAlreadyStarted: browserStarted)
                    }, start: {
                        self.startCarPlay(engine: engine, configuration: configuration, identity: identity, advertise: advertise, onReady: listening)
                        if scopedInput && configuration.nativeInputPreflightEnabled {
                            self.watchNativeInputSynchronization(run: run, carLife: configuration.carLifeEnabled)
                        }
                    })
                } catch {
                    // Registration did not transfer ownership to Core. Retire the
                    // rejected candidate explicitly; do not start any outputs.
                    engine.stop()
                    guard self.generation == run else { return }
                    self.fail("Projection source registration: \(error)")
                }
            }
            // The user-selected capability is frozen for this source run.
            if let rates = configuration.fixedProtocolMusicSampleRates {
                self.log("Fixed protocol music rates (not peer reports): \(rates) Hz")
            }
            if let prepareBrowserConfiguration, configuration.browserAudio, configuration.videoOutputPort != nil {
                // The page reports capabilities without waiting for native media. Keep the
                // listener and clients alive across the one-shot initial configuration commit.
                browserStarted = true
                self.browserPreflightFinish = { [weak self] in
                    guard let self, self.runtime.isCurrent(startupRun) else { return }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(startupRun),
                              let prepared = prepareBrowserConfiguration(configuration) else { return }
                        self.queue.async { [weak self] in
                            guard let self, self.runtime.isCurrent(startupRun) else { return }
                            self.videoOutput.commitInitialConfiguration(width: prepared.width, height: prepared.height,
                                fps: prepared.maxFPS, browserAudio: prepared.effectiveBrowserAudio) { [weak self] committed in
                                    self?.queue.async { [weak self] in
                                        guard let self, self.runtime.isCurrent(startupRun) else { return }
                                        guard committed else { self.fail("Browser initial configuration commit failed"); return }
                                        launch(prepared)
                                    }
                                }
                        }
                    }
                }
                self.startBrowserOutput(configuration: configuration, preferredViewer: preferredViewer, run: startupRun,
                    onInitialDisplay: { [weak self] in
                        self?.queue.async { [weak self] in self?.finishBrowserPreflight(run: startupRun) }
                    })
                // A missing/disconnected viewer must never block the native source indefinitely.
                self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in self?.finishBrowserPreflight(run: startupRun) }
            } else if configuration.carLifePreflightEnabled && configuration.carLifeEnabled {
                let run = self.generation
                let preparedCallback = self.onCarLifePreparedConfiguration
                self.log("CarLife: waiting for authenticated video INIT before native source startup")
                carLifeStarted = true
                self.startCarLifeOutput(configuration: configuration, run: run,
                    prepareInitialVideo: { request in
                        let chosen = configuration.applyingCarLifeRequest(request)
                        return ProjectionVideoFormat(width: chosen.width, height: chosen.height, fps: chosen.maxFPS)
                    }, onInitialVideoCommitted: { [weak self] request, _ in
                        guard let self else { return }
                        let chosen = configuration.applyingCarLifeRequest(request)
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.runtime.isCurrent(run) else { return }
                            preparedCallback?(chosen)
                        }
                        self.queue.async { [weak self] in
                            guard let self, self.runtime.isCurrent(run) else { return }
                            if scopedInput && configuration.nativeInputPreflightEnabled {
                                self.awaitNativeInputReport(run: run, carLife: true, timeout: 2.0) { launch(chosen) }
                            } else { launch(chosen) }
                        }
                    })
            } else if scopedInput && configuration.nativeInputPreflightEnabled && configuration.carLifeEnabled {
                // Fixed manual geometry must not be replaced by a peer INIT.
                carLifeStarted = true
                self.startCarLifeOutput(configuration: configuration, run: startupRun)
                self.awaitNativeInputReport(run: startupRun, carLife: true, timeout: 4.0) { launch(configuration) }
            } else if configuration.easyConnCanvasPreflightEnabled,
                      let profile = configuration.motorcycleProfile {
                // Both EasyConn profiles share the PXC capture negotiation, but retain
                // separate UI/profile configuration. Auto-match waits for the acknowledged
                // capture canvas before the first native /info.
                easyConnStarted = true
                let selection = EasyConnNativeCanvasSelection(configuration)
                self.startEasyConnOutput(configuration: configuration, profile: profile, outputRun: startupRun, nativeCanvasSelection: selection)
                self.awaitEasyConnCanvasPreflight(run: startupRun, selection: selection,
                    timeout: 4.0, waitForInput: scopedInput && configuration.nativeInputPreflightEnabled) { launch($0) }
            } else if scopedInput && configuration.nativeInputPreflightEnabled && configuration.usesGenericEasyConnAudio,
                      let profile = configuration.motorcycleProfile {
                // Non-auto-match settings preserve their explicitly selected canvas; only wait for CLIENT_INFO.
                easyConnStarted = true
                self.startEasyConnOutput(configuration: configuration, profile: profile, outputRun: startupRun)
                self.awaitNativeInputReport(run: startupRun, carLife: false, timeout: 4.0) { launch(configuration) }
            } else {
                launch(configuration)
            }
        }
    }

    private func currentNativeInputReport(run: UUID, carLife: Bool) -> Bool? {
        guard runtime.isCurrent(run) else { return nil }
        if carLife { return self.carLife.currentSystemAudioReport(run: run) }
        return motorcyclePXC.reportedGenericCarMicrophoneAdmission().map { !$0 }
    }

    private func awaitEasyConnCanvasPreflight(run: UUID,
                                               selection: EasyConnNativeCanvasSelection, timeout: TimeInterval, waitForInput: Bool,
                                               launch: @escaping (ReceiverConfiguration) -> Void) {
        let started = ProcessInfo.processInfo.systemUptime
        log("EasyConn auto-match preflight: waiting for acknowledged capture canvas (PXC REQ16)\(waitForInput ? " and CLIENT_INFO" : ""); timeout=\(timeout)s")
        pollEasyConnCanvasPreflight(run: run, selection: selection, started: started,
            timeout: timeout, waitForInput: waitForInput, launch: launch)
    }

    private func pollEasyConnCanvasPreflight(run: UUID,
                                              selection: EasyConnNativeCanvasSelection, started: TimeInterval, timeout: TimeInterval,
                                              waitForInput: Bool,
                                              launch: @escaping (ReceiverConfiguration) -> Void) {
        guard runtime.isCurrent(run) else { return }
        let peer = motorcyclePXC.peerGenericVideoReport()
        let validPeer = peer.flatMap { format -> ProjectionVideoFormat? in
            guard let raster = ProjectionConfigurationPolicy.automaticPeerRaster(width: format.width, height: format.height),
                  raster.width == format.width, raster.height == format.height else { return nil }
            return format
        }
        let inputReport = waitForInput ? currentNativeInputReport(run: run, carLife: false) : nil
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        let timedOut = elapsed >= timeout
        guard (validPeer != nil && (!waitForInput || inputReport != nil)) || timedOut else {
            queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.pollEasyConnCanvasPreflight(run: run, selection: selection, started: started,
                    timeout: timeout, waitForInput: waitForInput, launch: launch)
            }
            return
        }

        // RLY17 has already selected (or is selecting) this exact raster. Never
        // apply the resolution tier a second time; timeout freezes the existing selection.
        let prepared = selection.commit()
        if let validPeer {
            log("EasyConn auto-match preflight completed: peer reported=\(validPeer.width)x\(validPeer.height), native selected=\(prepared.width)x\(prepared.height), peerFPS=\(validPeer.fps > 0 ? String(validPeer.fps) : "unknown"); native source uses selected canvas before first /info")
        } else {
            log("EasyConn auto-match preflight timed out or received an unusable canvas after \(Int(elapsed * 1000)) ms; using committed native canvas \(prepared.width)x\(prepared.height)")
        }
        if waitForInput {
            log("EasyConn CLIENT_INFO preflight: \(inputReport.map { $0 ? "system-input fallback" : "vehicle-input available" } ?? "unknown (bounded wait expired)")")
        }
        let callback = onEasyConnPreparedConfiguration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.runtime.isCurrent(run) else { return }
            callback?(prepared, validPeer)
        }
        launch(prepared)
    }

    private func awaitNativeInputReport(run: UUID, carLife: Bool, timeout: TimeInterval, launch: @escaping () -> Void) {
        let started = ProcessInfo.processInfo.systemUptime
        log("CarPlay audio fallback preflight: waiting for current \(carLife ? "authenticated VOICE_MIC/audio transport" : "CLIENT_INFO") before native source; timeout=\(timeout)s")
        pollNativeInputReport(run: run, carLife: carLife, started: started, timeout: timeout, launch: launch)
    }

    private func pollNativeInputReport(run: UUID, carLife: Bool, started: TimeInterval, timeout: TimeInterval, launch: @escaping () -> Void) {
        guard runtime.isCurrent(run) else { return }
        let report = currentNativeInputReport(run: run, carLife: carLife)
        if NativeInputSynchronization.preflightReady(report: report, elapsed: ProcessInfo.processInfo.systemUptime - started, timeout: timeout) {
            log("CarPlay audio fallback preflight completed: report=\(report.map { $0 ? "unavailable" : "available" } ?? "unknown (bounded wait expired)"); native source starting")
            launch()
            return
        }
        queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.pollNativeInputReport(run: run, carLife: carLife, started: started, timeout: timeout, launch: launch)
        }
    }

    private func watchNativeInputSynchronization(run: UUID, carLife: Bool,
                                                  previousSession: UUID? = nil,
                                                  previousPolicy: NativeInputSynchronization = .init()) {
        guard runtime.isCurrent(run) else { return }
        let id = verifiedControlSessionID
        var policy = id == previousSession ? previousPolicy : NativeInputSynchronization()
        if let id, let control = sessionManager.session(id: id)?.implementation as? CarPlayControlSession,
           let requested = policy.observe(declared: control.declaredAccessoryInputUnavailable,
                report: currentNativeInputReport(run: run, carLife: carLife),
                voiceActive: control.hasActiveNativeVoice, now: ProcessInfo.processInfo.systemUptime) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.runtime.isCurrent(run) else { return }
                self.onNativeInputRenegotiationNeeded?(requested)
            }
        }
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.watchNativeInputSynchronization(run: run, carLife: carLife, previousSession: id, previousPolicy: policy)
        }
    }

    private func startEasyConnOutput(configuration: ReceiverConfiguration, profile: MotorcycleProfile,
                                     outputRun: UUID, onReadiness: (() -> Void)? = nil,
                                     nativeCanvasSelection: EasyConnNativeCanvasSelection? = nil) {
        let address = configuration.motorcycleAddress ?? ""
        let state: (String) -> Void = self.makeOutputStateCallback(run: outputRun) { $0.onMotorcycleState?($1) }
        let log: (String) -> Void = { [weak self] in self?.log($0) }
        let keyframe: () -> Void = { [weak self] in self?.requestExternalKeyFrame(reason: "摩托车车机解码恢复", expectedGeneration: outputRun) }
        let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "DerPlay",
            versionCode: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0,
            model: "iPhone", systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            width: configuration.width, height: configuration.height, rotation: 1)
        let generation = self.generation
        let onGiveUp: (() -> Void)?
        if profile.isExperimentalEasyConn {
            onGiveUp = { [weak self] in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == generation else { return }
                    if profile.isAutomotiveEasyConn, self.lastProjectionPictureAt != nil {
                        self.log("汽车亿连输出连接已结束，保留本机 CarPlay 源会话")
                        return
                    }
                    self.fail("亿连实验连接失败，已停止。请查看日志或手动切换协议档。")
                }
            }
        } else if profile == .ns150la || profile.pxcProfile.pxcVariant == .easyConnLegacy {
            onGiveUp = { [weak self] in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.fail(profile.pxcProfile.pxcVariant == .easyConnLegacy
                        ? "\(profile.title) 未能建立或恢复车机视频连接，已停止 CarPlay，请查看前面的日志"
                        : "NS150LA 车机持续连接失败超过 3 分钟，已停止 CarPlay")
                }
            }
        } else if profile == .cfmoto800MTX {
            onGiveUp = { [weak self] in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == generation else { return }
                    self.fail("春风 800MT-X 车机持续连接失败超过 3 分钟，已停止 CarPlay")
                }
            }
        } else {
            onGiveUp = nil
        }
        let onReconnected: ((String) -> Void)? = profile == .cfmoto800MTX
            ? { [weak self] address in self?.watchVideoAfterReconnect(.cfmoto, address: address, run: generation) }
            : nil
        var pxc = profile.pxcProfile
        if profile.usesGenericEasyConnMedia {
            pxc.negotiatedFPSLimit = configuration.genericEasyConnMaxFPS
            pxc.genericAutomaticFPS = configuration.genericEasyConnAutomaticFPS
        }
        let automotiveTouchBridge = self.makeTimedProjectionTouchBridge(source: "automotive-easyconn", generation: generation)
        let easyConnTouchBridge = self.makeTimedProjectionTouchBridge(source: "easyconn-pxc", generation: generation)
        let onNegotiatedCanvas: ((ProjectionVideoFormat) -> Void)? = profile.motoplayInitialCanvas != nil ? { [weak self] size in
            self?.queue.async { [weak self] in
                guard let self, self.generation == generation else { return }
                profile.rememberMotoplayCanvas(width: size.width, height: size.height, ssid: configuration.ssid)
            }
        } : nil
        let onGenericNegotiation: ((ProjectionVideoFormat, @escaping () -> Bool) -> Void)? = profile.usesGenericEasyConnMedia ? { [weak self] format, isCurrent in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.runtime.isCurrent(outputRun), isCurrent() else { return }
                self.onGenericEasyConnVideoNegotiation?(format)
            }
        } : nil
        // Explicit/manual and already-started source runs freeze their configured raster.
        // Named and legacy vehicle configurations keep the historical capture path.
        let selection = profile.usesGenericEasyConnMedia ? (nativeCanvasSelection ?? EasyConnNativeCanvasSelection(configuration)) : nil
        if nativeCanvasSelection == nil { _ = selection?.commit() }
        let selectNativeCanvas: (@Sendable (ProjectionVideoFormat) -> ProjectionVideoFormat)? = selection.map { choice in
            { request in choice.select(request) }
        }
        self.motorcyclePXC.start(localAddress: configuration.address, targetAddress: address, ssid: configuration.ssid, phone: phone,
            profile: pxc, onState: state, onLog: log, requestKeyframe: keyframe,
            nativeCanvasSelection: selectNativeCanvas, onGiveUp: onGiveUp, onReconnected: onReconnected,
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
                }, onNegotiatedCanvas: onNegotiatedCanvas, onGenericNegotiation: onGenericNegotiation,
                onGenericH264Request: profile.usesGenericEasyConnMedia ? { [weak self] value, isCurrent in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(outputRun), isCurrent() else { return }
                        self.onGenericH264Request?(value)
                    }
                } : nil)
    }
    private func startCarLifeOutput(configuration: ReceiverConfiguration, run: UUID, onReadiness: (() -> Void)? = nil,
                                    prepareInitialVideo: ((ProjectionVideoFormat) -> ProjectionVideoFormat)? = nil,
                                    onInitialVideoCommitted: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)? = nil) {
        let input = makeOutputInputCallbacks(source: "carlife", run: run)
        carLife.start(targetAddress: configuration.carLifeAddress, width: configuration.width,
            height: configuration.height, fps: configuration.maxFPS, readinessRun: run, callbacks: .init(
                onLog: { [weak self] in self?.log($0) },
                onState: makeOutputStateCallback(run: run) { $0.onCarLifeState?($1) },
                onTouches: input.touches, onControl: input.control,
                onKeyframeRequest: { [weak self] in self?.requestExternalKeyFrame(reason: $0, expectedGeneration: run) },
                onH264Request: { [weak self] value, isCurrent in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(run), isCurrent() else { return }
                        self.onCarLifeH264Request?(value)
                    }
                },
                onVideoNegotiation: { [weak self] requested, selected, isCurrent in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.runtime.isCurrent(run), isCurrent() else { return }
                        self.onCarLifeVideoNegotiation?(requested, selected)
                    }
                },
                onProjectionReadiness: onReadiness,
                onTimedTouches: makeTimedProjectionTouchBridge(source: "carlife", generation: run),
                prepareInitialVideo: prepareInitialVideo, onInitialVideoCommitted: onInitialVideoCommitted))
    }
    private func makeAudioPolicy() -> DerPlayAudioPolicy {
        #if os(iOS)
        return DerPlayAudioPolicy(holdsBackgroundAudioSession: { AuxiliaryAudioLease.isHeld })
        #else
        return DerPlayAudioPolicy()
        #endif
    }
    private func startCarPlay(engine: ReceiverProjectionSource, configuration: ReceiverConfiguration, identity: AccessoryIdentity?,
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
                        self.handleCarPlayCommand(type: type, url: url, state: state)
                    }, onVerified: { [weak self, weak connection] in
                        guard let self, let connection, self.generation == generation,
                              self.sessionManager.isControlReceiving(ticket, connection: connection, session: state),
                              let delivery = self.sessionManager.deliveryLifetime(id: ticket.id) else { return }
                        self.verifiedControlSessionID = ticket.id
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
                            retireVerification: { self.retireDiagnosticControl($0, sessionID: ticket.id) }, stop: { $0.stopMedia(retire: $1) }, cancel: { $0.cancel() })
                    }, onTerminal: { [weak self] connection in
                        guard let self, self.generation == generation else { return }
                        self.sessionManager.finishControlTransport(ticket, connection: connection, session: state,
                            retireVerification: { self.retireDiagnosticControl($0, sessionID: ticket.id) }, stop: { $0.stopMedia(retire: $1) })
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
            self.log("\(instrument.displayName)车机持续连接失败超过 3 分钟，停止当前投屏")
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
    private func configureBrowserCallbacks(_ output: VideoOutputServer, run: UUID,
                                           onInitialDisplay: (() -> Void)? = nil) {
        output.onLog = { [weak self] in self?.log($0) }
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
        output.onTimedTouches = { [weak self] source, points, capture in
            self?.touches(source: source, points, expectedGeneration: run, capture: capture, observedSource: .browser)
        }
        output.onControl = { [weak self] in self?.press($0, expectedGeneration: run) }
        output.onDisplay = { [weak self] display, viewerID in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == run else { return }
                self.onBrowserDisplay?(display, viewerID)
                if display != nil { onInitialDisplay?() }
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
                              requestNinebotNavigation: (() -> Void)?, carLifeAlreadyStarted: Bool = false,
                              easyConnAlreadyStarted: Bool = false, browserAlreadyStarted: Bool = false) {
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
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "DerPlay",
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
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "DerPlay",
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
                let keyframe: () -> Void = { [weak self] in self?.requestExternalKeyFrame(reason: "摩托车车机解码恢复", expectedGeneration: outputRun) }
                if profile.transport == .kove800XEY {
                    self.kove800XEY.start(targetAddress: address.isEmpty ? profile.defaultAddress : address,
                                          width: profile.width, height: profile.height, onState: state, onLog: log, requestKeyframe: keyframe)
                } else if profile.transport == .kove24 {
                    self.kove24.start(localAddress: configuration.address, profile: Kove800XProfile(topPadding: 110),
                        onState: state, onLog: log, onControl: self.makeOutputInputCallbacks(source: "kove24", run: outputRun).control,
                        requestKeyframe: keyframe)
                } else if profile.transport == .easyConn {

                    if !easyConnAlreadyStarted {
                        self.startEasyConnOutput(configuration: configuration, profile: profile, outputRun: outputRun)
                    }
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
                // 车机 IP 默认取手机所在网段的网关（.1）：ZXMOTO 车机热点常见 192.168.43.x，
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
                    keyframe: { [weak self] in self?.requestExternalKeyFrame(reason: CWL("自定义车机协议"), expectedGeneration: outputRun) })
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
                let phone = configuration.tailingPhoneInfo ?? TailingPhoneInfo(package: Bundle.main.bundleIdentifier ?? "DerPlay",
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

            if configuration.carLifeEnabled && !carLifeAlreadyStarted {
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
            if !browserAlreadyStarted {
                self.startBrowserOutput(configuration: configuration, preferredViewer: preferredViewer, run: outputRun)
            }
        }
        let selectedActions = providers.filter { selectedProviders.contains($0.key) }
        runtime.startSelectedOutputs(actions: selectedActions, selected: selectedProviders)
    }

    private func startBrowserOutput(configuration: ReceiverConfiguration, preferredViewer: UUID?, run: UUID,
                                    onInitialDisplay: (() -> Void)? = nil) {
        guard let port = configuration.videoOutputPort else { return }
        videoOutput.start(port: port, securePort: configuration.secureVideoOutputPort,
            width: configuration.width, height: configuration.height, fps: configuration.maxFPS,
            performance: configuration.browserPerformance, showTouches: configuration.showTouches,
            preferredViewer: preferredViewer, browserAudio: configuration.effectiveBrowserAudio,
            configureCallbacks: { [weak self] output in
                self?.configureBrowserCallbacks(output, run: run, onInitialDisplay: onInitialDisplay)
            })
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
    func touches(source: String, _ points: [TouchPoint], expectedGeneration: UUID? = nil,
                 capture: ProjectionTouchCapture? = nil, observedSource: ProjectionTouchDiagnostics.Source? = nil) {
        let effectiveCapture = capture ?? (source == "local" ? ProjectionTouchCapture() : nil)
        let effectiveSource = observedSource ?? (source == "local" ? .local : nil)
        let callbackAt = DispatchTime.now().uptimeNanoseconds
        var timing = effectiveCapture.flatMap { capture in
            effectiveSource.map { ProjectionTouchDiagnostics.Sample(source: $0, capture: capture,
                callbackAt: callbackAt, enqueuedAt: callbackAt) }
        }
        timing?.enqueuedAt = DispatchTime.now().uptimeNanoseconds
        let scheduledTiming = timing
        queue.async { [weak self] in
            self?.deliverTouchesOnQueue(source: source, points, expectedGeneration: expectedGeneration, timing: scheduledTiming)
        }
    }

    private func deliverTouchesOnQueue(source: String, _ points: [TouchPoint], expectedGeneration: UUID?,
                                       timing: ProjectionTouchDiagnostics.Sample? = nil) {
        guard expectedGeneration == nil || generation == expectedGeneration else { return }
        let dequeuedAt = timing == nil ? 0 : DispatchTime.now().uptimeNanoseconds
        var calls = 0
        var hasEventChannel = true
        var mapSuppressed = false
        defer {
            if let timing {
                touchDiagnostics.record(timing, dequeuedAt: dequeuedAt,
                    completedAt: DispatchTime.now().uptimeNanoseconds, hidCalls: calls,
                    hasEventChannel: hasEventChannel, mapSuppressed: mapSuppressed)
                if touchDiagnostics.startWindowTimer() {
                    let run = generation
                    queue.asyncAfter(deadline: .now() + .seconds(5)) { [weak self] in
                        guard let self, self.generation == run else { return }
                        self.touchDiagnostics.drain().forEach(self.log)
                    }
                }
            }
        }
        // A secondary display has no HID target. Keep the main local surface interactive.
        guard source == "local" || points.isEmpty || !sessionManager.sessionValues.contains(where: {
            ($0.media as? any ReceiverSecondaryDisplayMedia)?.externalMapEnabled == true
        }) else { mapSuppressed = true; return }
        let reports = inputState.update(source: source, points: points, now: ProcessInfo.processInfo.systemUptime)
        if timing != nil {
            let endpoint = activeInput
            hasEventChannel = (endpoint as? any ReceiverMediaSession)?.hasEventChannel ?? (endpoint != nil)
            calls = endpoint == nil ? 0 : reports.count
        }
        ProjectionInputState.dispatch(reports, endpoint: { self.activeInput })
    }

    private final class VehicleTouchBuffer: @unchecked Sendable {
        struct Move {
            let points: [TouchPoint]
            var timing: ProjectionTouchDiagnostics.Sample?
        }

        let lock = NSLock()
        var contactIDs: Set<Int> = []
        var pendingMove: Move?
        var moveTicket: UUID?
    }

    private func makeCoalescedVehicleTouches(source: String, generation: UUID) -> ([TouchPoint], ProjectionTouchCapture) -> Void {
        let buffer = VehicleTouchBuffer()
        let observedSource = ProjectionTouchDiagnostics.Source(rawValue: source)
        // Each instance belongs to one output generation. Movement can be replaced
        // only while the set of the held contacts stays the same.
        return { [weak self] points, capture in
            guard let self else { return }
            let callbackAt = DispatchTime.now().uptimeNanoseconds
            let timing = observedSource.map { ProjectionTouchDiagnostics.Sample(source: $0, capture: capture,
                callbackAt: callbackAt, enqueuedAt: callbackAt) }
            // Snapshot-local work does not need the shared buffer lock.
            let uniqueIDs = Set(points.lazy.map(\.id))
            let malformed = uniqueIDs.count != points.count
            buffer.lock.withLock {
                if malformed {
                    // A malformed snapshot is rejected by the shared HID slot
                    // boundary. Flush an earlier valid move first, but do not
                    // let duplicate IDs replace the last accepted contact set.
                    let lastMove = buffer.pendingMove
                    buffer.pendingMove = nil
                    buffer.moveTicket = nil
                    var queuedTiming = timing
                    queuedTiming?.enqueuedAt = DispatchTime.now().uptimeNanoseconds
                    let scheduledTiming = queuedTiming
                    self.queue.async { [weak self] in
                        if let lastMove {
                            self?.deliverTouchesOnQueue(source: source, lastMove.points, expectedGeneration: generation, timing: lastMove.timing)
                        }
                        self?.deliverTouchesOnQueue(source: source, points, expectedGeneration: generation, timing: scheduledTiming)
                    }
                } else if !uniqueIDs.isEmpty && uniqueIDs == buffer.contactIDs {
                    // TouchSlots assigns stable HID slots by source + contact ID;
                    // provider array order is not part of contact identity.
                    // Reordering the same fingers is still a move and can be
                    // coalesced without emitting an unnecessary intermediate HID report.
                    var latestTiming = timing
                    latestTiming?.enqueuedAt = DispatchTime.now().uptimeNanoseconds
                    var latest = VehicleTouchBuffer.Move(points: points, timing: latestTiming)
                    if let previous = buffer.pendingMove?.timing { latest.timing?.coalesced = previous.coalesced + 1 }
                    buffer.pendingMove = latest
                    guard buffer.moveTicket == nil else { return }
                    let ticket = UUID()
                    buffer.moveTicket = ticket
                    self.queue.async { [weak self] in
                        let move = buffer.lock.withLock { () -> VehicleTouchBuffer.Move? in
                            guard buffer.moveTicket == ticket else { return nil }
                            defer { buffer.pendingMove = nil; buffer.moveTicket = nil }
                            return buffer.pendingMove
                        }
                        if let move {
                            self?.deliverTouchesOnQueue(source: source, move.points, expectedGeneration: generation, timing: move.timing)
                        }
                    }
                } else {
                    let lastMove = buffer.pendingMove
                    buffer.pendingMove = nil
                    buffer.moveTicket = nil
                    buffer.contactIDs = uniqueIDs
                    var queuedTiming = timing
                    queuedTiming?.enqueuedAt = DispatchTime.now().uptimeNanoseconds
                    let scheduledTiming = queuedTiming
                    self.queue.async { [weak self] in
                        if let lastMove {
                            self?.deliverTouchesOnQueue(source: source, lastMove.points, expectedGeneration: generation, timing: lastMove.timing)
                        }
                        self?.deliverTouchesOnQueue(source: source, points, expectedGeneration: generation, timing: scheduledTiming)
                    }
                }
            }
        }
    }

    private func makeProjectionTouchBridge(source: String, generation: UUID) -> ([TouchPoint]) -> Void {
        let timed = makeTimedProjectionTouchBridge(source: source, generation: generation)
        return { timed($0, ProjectionTouchCapture()) }
    }

    private func makeTimedProjectionTouchBridge(source: String, generation: UUID) -> ([TouchPoint], ProjectionTouchCapture) -> Void {
        let deliver: ([TouchPoint], ProjectionTouchCapture) -> Void
        if source == "carlife" || source == "easyconn-pxc" {
            deliver = makeCoalescedVehicleTouches(source: source, generation: generation)
        } else {
            let observedSource = ProjectionTouchDiagnostics.Source(rawValue: source)
            deliver = { [weak self] points, capture in
                self?.touches(source: source, points, expectedGeneration: generation, capture: capture, observedSource: observedSource)
            }
        }
        // The snapshot bridge calls back synchronously under the ordering lock below.
        var inputCapture = ProjectionTouchCapture()
        let bridge = ProjectionTouchSnapshotBridge { contacts in
            deliver(contacts.map { TouchPoint(id: Int($0.contactID), x: $0.x, y: $0.y) }, inputCapture)
        }
        let lock = NSLock()
        return { points, capture in
            lock.lock(); defer { lock.unlock() }
            inputCapture = capture
            let snapshot = points.compactMap { point -> ProjectionTouchContact? in
                guard let id = UInt32(exactly: point.id) else { return nil }
                return ProjectionTouchContact(contactID: id, x: point.x, y: point.y, phase: .moved)
            }
            // Maintain legacy snapshot semantics even for inputs outside the contract.
            guard snapshot.count == points.count, bridge.replaceSnapshot(snapshot) else {
                bridge.reset()
                deliver(points, capture)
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
            self.log("极核车机按键 → " + control.title)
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
    /// Inspect incoming source frames independently of the phone preview or output socket.
    /// A stalled source is diagnostic evidence, not permission to replace the session.
    func checkVideoAfterInterruption(reason: String) {
        queue.async { [weak self] in
            guard let self, !self.checkingVideoRecovery else { return }
            let run = self.generation
            let started = DispatchTime.now().uptimeNanoseconds
            self.checkingVideoRecovery = true
            self.log("CarPlay 源视频恢复检查：\(reason)")
            self.requestKeyFrameOnQueue(reason: "CarPlay 控制恢复")
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, self.runtime.isCurrent(run) else { return }
                self.checkingVideoRecovery = false
                if let picture = self.lastProjectionPictureAt, picture >= started {
                    self.log("CarPlay 源视频已恢复，保留现有投屏和控制会话")
                    return
                }
                self.log("CarPlay 源视频暂未恢复，等待现有会话的视频通道")
            }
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
        let run = generation, screenID = media.videoSourceID, sent = keyFrameRecovery.lastAttemptUptime
        queue.asyncAfter(deadline: .now() + 1) { [weak self, weak media] in
            guard let self, let media, media.videoSourceID == screenID,
                  self.generation == run, self.keyFrameRecovery.pendingSince == request,
                  self.keyFrameRecovery.lastAttemptUptime == sent,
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
        browserPreflightFinish = nil
        outputPictureReadID = nil
        zeehoConfirmHeld = false
        let retiringRun = generation
        runtime.stop(cancelListener: { $0.stop() }, resetBeforeOutputs: {
            instrumentRecovery.reset()
            receivedBrowserVideo = false
            lastProjectionPictureAt = nil
            checkingVideoRecovery = false
            verifiedControlSessionID = nil
            retireCarLinkPairing(run: retiringRun)
        }, resetAfterOutputs: {
            resetPerformance(now: ProcessInfo.processInfo.systemUptime)
            previewFlow.resetRun(); keyFrameRecovery.resetRun()
            inputState.resetRun()
            touchDiagnostics.drain().forEach(log)
        }, cancelConnection: { $0.cancel() }, stopSession: { $0.stopMedia() })
    }
    private typealias SessionState = ReceiverControlSession
    // Only the latest verified control connection owns host recovery and evidence.
    private func retireDiagnosticControl(_ state: SessionState, sessionID: UUID) {
        guard state.retireVerification(), verifiedControlSessionID == sessionID else { return }
        verifiedControlSessionID = nil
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
        func addFrame(_ id: String, observer: Bool = false, _ receive: @escaping (NativeReceiver, ProjectionVideoFrame, VideoCodec) -> Void) {
            let callback: (ProjectionVideoFrame) -> Void = { [weak self] frame in
                guard let self else { return }
                let codec: VideoCodec
                switch frame.codec {
                case .h264: codec = .h264
                case .hevc: codec = .h265
                case .jpeg: return // This CarPlay source never emits JPEG.
                @unknown default: return // Do not route an unknown SDK codec as H.264/HEVC.
                }
                receive(self, frame, codec)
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
        // Dedicated/CarLink sinks keep their original data/codec/keyframe interface.
        func add(_ id: String, observer: Bool = false, _ receive: @escaping (NativeReceiver, Data, VideoCodec, Bool) -> Void) {
            addFrame(id, observer: observer) { owner, frame, codec in
                receive(owner, frame.data, codec, frame.isKeyFrame)
            }
        }
        // Disabled browser output must not parse or cache every frame.
        if configuration.videoOutputPort != nil {
            addFrame("browser") { owner, frame, codec in
                owner.videoOutput.append(frame.data, codec: codec, isCurrent: isMediaCurrent, nalRanges: frame.annexBUnitRanges)
            }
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
                if profile.usesGenericEasyConnMedia {
                    addFrame("motorcyclePXC") { owner, frame, codec in
                        owner.motorcyclePXC.append(frame.data, codec: codec, keyframe: frame.isKeyFrame, nalRanges: frame.annexBUnitRanges)
                    }
                } else {
                    add("motorcyclePXC") { $0.motorcyclePXC.append($1, codec: $2, keyframe: $3) }
                }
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
            addFrame("carLife") { owner, frame, codec in
                owner.carLife.append(frame.data, codec: codec, nalRanges: frame.annexBUnitRanges)
            }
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
        let videoRun = generation
        let reportVideoClosed: () -> Void = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.runtime.isCurrent(videoRun) else { return }
                self.onSourceVideoClosed?()
            }
        }
        media.onVideoSourceState = { [weak self, weak media, weak state] _, active in
            guard !active, let self, let media, let state,
                  self.generation == videoRun, state.media === media else { return }
            reportVideoClosed()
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
                if !active { reportVideoClosed() }
                if (media as? any ReceiverSecondaryDisplayMedia)?.externalMapEnabled != true {
                    outputState(source, active)
                }
            }
            (media as? any ReceiverSecondaryDisplayMedia)?.onExternalVideoSourceState = outputState
        }
        let run = generation
        let isCurrent: @Sendable () -> Bool = { [weak self] in self?.runtime.isCurrent(run) == true && delivery.isMediaCurrent }
        if let native = media as? any ReceiverNativePCMFormatSession {
            // Browser menu with no external output is the existing local playback mode.
            native.prefersNativePCM16 = configuration.audioEnabled && configuration.browserAudio &&
                configuration.videoOutputPort == nil && !configuration.carLifeEnabled &&
                configuration.motorcycleProfile == nil && !configuration.usesCarLinkAAC
        }
        if onNativePCMFormat != nil, let native = media as? any ReceiverNativePCMFormatSession {
            native.onNativePCMFormat = { [weak self] format in
                guard isCurrent() else { return }
                let snapshot = NativePCMFormatSnapshot(format)
                DispatchQueue.main.async { [weak self] in
                    guard isCurrent() else { return }
                    self?.onNativePCMFormat?(snapshot)
                }
            }
        }
        if configuration.audioEnabled, !configuration.usesCarLinkAAC,
           (configuration.effectiveBrowserAudio && configuration.motorcycleProfile == nil && !configuration.carLifeEnabled) ||
               configuration.fixedProtocolMusicSampleRates != nil ||
               (configuration.browserAudio && configuration.videoOutputPort == nil && configuration.motorcycleProfile == nil && !configuration.carLifeEnabled),
           let evidence = media as? any ReceiverAudioEvidenceSession {
            evidence.audioEvidenceEnabled = true
        }
        let genericSiri = configuration.audioEnabled && configuration.usesGenericEasyConnAudio
        let pxcAudio = configuration.audioEnabled && configuration.motorcycleProfile?.isExperimentalEasyConn == true
            ? motorcyclePXC.wifiAudioOutput(isCurrent: isCurrent) : nil
        let pxcCallAudio = configuration.audioEnabled && configuration.motorcycleProfile?.isExperimentalEasyConn == true
            ? motorcyclePXC.wifiCallOutput(isCurrent: isCurrent) : nil
        let sendsCarLifeAudio = configuration.audioEnabled && configuration.carLifeEnabled
        if configuration.effectiveBrowserAudio || sendsCarLifeAudio || pxcAudio != nil {
            // Audio renders on a separate owner queue. The same run check is
            // evaluated again after the browser queue receives the wire packet.
            let audioRouter = AudioRouter<AVAudioPCMBuffer>(outputs: [{ [weak self] packet in
                if sendsCarLifeAudio {
                    self?.carLife.appendAudio(packet.buffer, stream: packet.streamID, run: run, isCurrent: isCurrent)
                } else if let pxcAudio {
                    // Main media PCM uses the bounded EasyConn music lane.
                    if packet.streamID == 102 { pxcAudio(packet.buffer) }
                } else {
                    self?.videoOutput.appendAudio(packet.buffer, stream: packet.streamID,
                        stamp: packet.browserClockMicroseconds, isCurrent: isCurrent)
                }
            }])
            media.onBrowserAudio = { stream, buffer, stamp in
                audioRouter.publish(ProjectionDecodedAudioPacket(buffer: buffer, streamID: stream, browserClockMicroseconds: stamp))
            }
        }
        if configuration.audioEnabled, !configuration.usesCarLinkAAC, configuration.motorcycleProfile == nil,
           let source = media as? any ReceiverCompatibleAACMediaSession {
            if sendsCarLifeAudio {
                source.compatibleMediaAAC = { [weak self] bytes, _, rate in
                    self?.carLife.appendAAC(bytes, rate: rate, run: run, isCurrent: isCurrent) == true
                }
            } else if configuration.effectiveBrowserAudio {
                source.compatibleMediaAAC = { [weak self] bytes, stamp, rate in
                    self?.videoOutput.appendAAC(bytes, rate: rate, stamp: stamp, isCurrent: isCurrent) == true
                }
            }
        }
        if configuration.audioEnabled, !configuration.usesCarLinkAAC,
           let scoped = media as? any ReceiverScopedAudioMediaSession {
            if sendsCarLifeAudio && configuration.motorcycleProfile == nil {
                scoped.scopedAudioRetired = { [weak self] in self?.carLife.releaseRetiredAudio() }
                scoped.scopedDecodedAudio = { [weak self] lifetime, buffer, _ in
                    self?.carLife.appendAudio(buffer, stream: lifetime.stream, run: run, setupLifetime: lifetime,
                        isCurrent: { isCurrent() && lifetime.isCurrent })
                }
                scoped.scopedCompatibleAAC = { [weak self] lifetime, bytes, _, rate in
                    guard lifetime.isCurrent else { return true }
                    return self?.carLife.appendAAC(bytes, rate: rate, run: run, setupLifetime: lifetime,
                        isCurrent: { isCurrent() && lifetime.isCurrent }) == true
                }
                scoped.scopedVehicleVoiceSink = { [weak self] lifetime, type, owner in
                    guard lifetime.stream == 100 else { return nil }
                    if type == "telephony" {
                        return self?.carLife.callPlaybackSink(run: run, isCurrent: isCurrent, setupCurrent: { lifetime.isCurrent })
                    }
                    if type == "speechrecognition", let id = self?.carLife.voiceSessionID(run: run) {
                        return { [weak self] buffer, _ in
                            self?.carLife.forwardVoice(buffer, sessionID: id, owner: owner, scopeSession: true,
                                isCurrent: { isCurrent() && lifetime.isCurrent })
                        }
                    }
                    guard type == "alert" || type == "navigation" else { return nil }
                    return { [weak self] buffer, _ in
                        guard let buffer else { return }
                        self?.carLife.appendAudio(buffer, stream: 101, run: run, setupLifetime: lifetime,
                            isCurrent: { isCurrent() && lifetime.isCurrent })
                    }
                }
            } else if genericSiri, let program = motorcyclePXC.scopedGenericProgramAudioOutput(isCurrent: isCurrent) {
                scoped.scopedAudioRetired = motorcyclePXC.genericAudioRetirementSink()
                scoped.scopedDecodedAudio = { lifetime, buffer, _ in
                    if lifetime.stream == 102 { program(buffer, lifetime) }
                }
                scoped.scopedVehicleVoiceSink = { [weak self] lifetime, type, _ in
                    if lifetime.stream == 100, type == "media" {
                        return { buffer, _ in if let buffer { program(buffer, lifetime) } }
                    }
                    if lifetime.stream == 100, type == "telephony",
                       let call = self?.motorcyclePXC.wifiCallOutput(isCurrent: isCurrent, setupCurrent: { lifetime.isCurrent }) {
                        return { buffer, _ in call(buffer) }
                    }
                    let prompt = (lifetime.stream == 101 && ["", "default", "compatibility", "alert", "navigation"].contains(type)) ||
                        (lifetime.stream == 100 && ["alert", "navigation", "speechrecognition"].contains(type))
                    return prompt ? self?.motorcyclePXC.wifiNavigationOutput(isCurrent: isCurrent, setupCurrent: { lifetime.isCurrent }) : nil
                }
            }
        }
        if configuration.audioEnabled, configuration.usesCarLinkAAC,
           let source = media as? any ReceiverAACMediaSession {
            let relay = configuration.carLinkRelayAddress != nil
            let slots = DispatchSemaphore(value: 8)
            source.onMediaAAC48 = { [weak self] bytes, stamp in
                guard let self, isCurrent(), !bytes.isEmpty, bytes.count <= 8184,
                      slots.wait(timeout: .now()) == .success else { return }
                self.queue.async { [weak self] in
                    defer { slots.signal() }
                    guard let self, isCurrent() else { return }
                    if relay {
                        self.carLink.appendAAC(bytes, pts: stamp)
                    } else {
                        self.carLinkDirect.appendAAC(bytes, pts: stamp)
                    }
                }
            }
        }
        // Playback and microphone setup run in order on the provider's media queue.
        var browserCallRecipient: UUID?
        if let callSource = media as? any ReceiverVehicleCallPlaybackSession {
            if sendsCarLifeAudio {
                callSource.vehicleCallPlaybackSink = { [weak self] in
                    self?.carLife.callPlaybackSink(run: run, isCurrent: isCurrent)
                }
            } else if configuration.effectiveBrowserAudio {
                callSource.vehicleCallPlaybackSink = { [weak self] in
                    guard let server = self?.videoOutput, let recipient = server.callAudioRecipient() else {
                        browserCallRecipient = nil
                        return nil
                    }
                    browserCallRecipient = recipient
                    return { [weak server] buffer, stamp in
                        guard let buffer else { return }
                        server?.appendAudio(buffer, stream: 100, stamp: stamp, recipient: recipient, isCurrent: isCurrent)
                    }
                }
            } else if let pxcCallAudio {
                callSource.vehicleCallPlaybackSink = { { buffer, _ in pxcCallAudio(buffer) } }
            }
        }
        if let callSource = media as? any ReceiverVehicleCallMicrophoneSession {
            callSource.usesCallMicForSiri = genericSiri || (configuration.effectiveBrowserAudio && !sendsCarLifeAudio && !configuration.usesCarLinkAAC && configuration.motorcycleProfile == nil)
            callSource.prefersSystemVoiceFallback = genericSiri || (sendsCarLifeAudio && configuration.motorcycleProfile == nil && !configuration.usesCarLinkAAC)
            if sendsCarLifeAudio {
                callSource.vehicleMicAdmission = { [weak self] in
                    isCurrent() && self?.carLife.allowsVehicleMic(run: run) == true
                }
                callSource.vehicleCallMicSource = { [weak self] rate in
                    self?.carLife.callMicrophoneSource(run: run, rate: rate, isCurrent: isCurrent)
                }
            } else if configuration.effectiveBrowserAudio {
                callSource.vehicleCallMicSource = { [weak self] rate in
                    guard let server = self?.videoOutput, let recipient = browserCallRecipient,
                          server.supportsCallMicrophone(recipient: recipient) else { return nil }
                    return { [weak server] receive, unavailable in
                        guard let server else { unavailable(); return {} }
                        return server.startCallMicrophone(recipient: recipient, rate: rate, receive: receive,
                                                          unavailable: unavailable, isCurrent: isCurrent)
                    }
                }
            } else if pxcCallAudio != nil {
                callSource.vehicleCallMicSource = { [weak self] rate in
                    self?.motorcyclePXC.wifiCallMicrophone(rate: rate, isCurrent: isCurrent)
                }
            }
        }
        if configuration.audioEnabled, let voiceSource = media as? any ReceiverVehicleVoiceSession {
            let relay = configuration.carLinkRelayAddress != nil
            let carLinkEnabled = configuration.usesCarLinkAAC
            let owner = UUID()
            if carLinkEnabled {
                voiceSource.vehicleMicRequest = { [weak self] stream, rate, _, sink, _ in
                    guard let self, let streamID = UInt8(exactly: stream) else { return }
                    self.queue.async { [weak self] in
                        guard let self, self.runtime.isCurrent(run), sink == nil || isCurrent() else { return }
                        let checkedSink: ((Data) -> Void)? = sink.map { receive in
                            { bytes in if isCurrent() { receive(bytes) } }
                        }
                        if relay { self.carLink.requestMic(streamID, owner: owner, rate: rate, sink: checkedSink) }
                        else { self.carLinkDirect.requestMic(streamID, owner: owner, rate: rate, sink: checkedSink) }
                    }
                }
            }
            if sendsCarLifeAudio {
                voiceSource.vehicleMicRequest = { [weak self] stream, rate, voiceOwner, sink, unavailable in
                    guard stream == 100 else { return }
                    self?.carLife.requestVoiceMic(run: run, owner: voiceOwner, rate: rate,
                                                  sink: sink, unavailable: unavailable, isCurrent: isCurrent)
                }
            }
            let navigation = !genericSiri && pxcAudio != nil ? motorcyclePXC.wifiNavigationOutput(isCurrent: isCurrent) : nil
            voiceSource.vehicleVoiceSink = { [weak self] stream, type, voiceOwner in
                // Explicit non-private Type 100 media shares the existing generic
                // music lane. The engine's privacy gate still excludes input streams.
                if genericSiri, stream == 100, type == "media", let pxcAudio {
                    return { buffer, _ in if let buffer { pxcAudio(buffer) } }
                }
                let isCall = stream == 100 && type == "telephony"
                let isSiri = stream == 100 && type == "speechrecognition"
                if configuration.effectiveBrowserAudio, isCall || isSiri {
                    // Bind this stream to the current primary receiver at SETUP.
                    // A new browser must not inherit an in-progress private stream.
                    guard let server = self?.videoOutput, let recipient = server.callAudioRecipient() else { return nil }
                    if isSiri { browserCallRecipient = recipient }
                    return { [weak server] buffer, stamp in
                        guard let buffer else { return }
                        server?.appendAudio(buffer, stream: stream, stamp: stamp, recipient: recipient, isCurrent: isCurrent)
                    }
                }
                let isPrompt = (stream == 101 && ["", "default", "compatibility", "alert", "navigation"].contains(type)) ||
                    (stream == 100 && ["alert", "navigation", "speechrecognition"].contains(type))
                guard isCall || isPrompt else { return nil }
                if sendsCarLifeAudio {
                    if stream == 100, type == "speechrecognition",
                       let id = self?.carLife.voiceSessionID(run: run) {
                        return { [weak self] buffer, _ in
                            self?.carLife.forwardVoice(buffer, sessionID: id, owner: voiceOwner, isCurrent: isCurrent)
                        }
                    }
                    // Alternate stream 101 already uses the CarLife TTS channel via the
                    // decoded-output callback. Explicit main-stream prompts also belong
                    // on TTS, so they cannot reconfigure or interrupt the media channel.
                    guard stream == 100, type == "alert" || type == "navigation" else { return nil }
                    return { [weak self] buffer, _ in
                        guard let buffer else { return }
                        self?.carLife.appendAudio(buffer, stream: 101, run: run, isCurrent: isCurrent)
                    }
                }
                if isCall, let pxcCallAudio {
                    // EasyConn type 4 is the receiver's PCM playback lane. The
                    // telephony source gets its own generation and preempts queued music.
                    return { buffer, _ in pxcCallAudio(buffer) }
                }
                if !carLinkEnabled {
                    if genericSiri, isPrompt, pxcAudio != nil {
                        // A distinct existing TTS source per negotiated stream prevents
                        // an old Siri stop from retiring a newer navigation stream.
                        return self?.motorcyclePXC.wifiNavigationOutput(isCurrent: isCurrent)
                    }
                    return isPrompt && type != "speechrecognition" ? navigation : nil
                }
                guard let streamID = UInt8(exactly: stream) else { return nil }
                let slots = DispatchSemaphore(value: 8)
                return { [weak self] buffer, stamp in
                    guard let self else { return }
                    if let buffer {
                        guard isCurrent() else { return }
                        guard slots.wait(timeout: .now()) == .success else { return }
                        self.queue.async { [weak self] in
                            defer { slots.signal() }
                            guard let self, isCurrent(), let pcm = VehiclePCM16(buffer) else { return }
                            if relay {
                                self.carLink.appendVoice(pcm, stream: streamID, owner: owner, telephony: isCall, pts: stamp)
                            } else {
                                self.carLinkDirect.appendVoice(pcm, stream: streamID, owner: owner, telephony: isCall, pts: stamp)
                            }
                        }
                    } else {
                        self.queue.async { [weak self] in
                            guard let self, self.runtime.isCurrent(run) else { return }
                            if relay { self.carLink.stopVoice(streamID, owner: owner) }
                            else { self.carLinkDirect.stopVoice(streamID, owner: owner) }
                        }
                    }
                }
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
        if !routesExternalSeparately {
            let videoDiagnostics = ProjectionVideoDiagnostics()
            source.onTiming = { [weak self] bytes, codec, received, adaptation in
                guard let self else { return }
                videoDiagnostics.ingress(bytes: bytes, at: received)
                videoDiagnostics.record(.adaptation, seconds: adaptation)
                if let summary = videoDiagnostics.report(mode: "source-main", format: codec.displayName,
                    now: ProcessInfo.processInfo.systemUptime) { self.log(summary) }
            }
        }
        source.onFrame = { [weak self, weak media] frame in
            guard let self, let media, isCurrent() else { return }
            self.lastProjectionPictureAt = DispatchTime.now().uptimeNanoseconds
            let data = frame.data
            let codec: VideoCodec = frame.codec == .h264 ? .h264 : .h265
            let diagnosticArrival = ProcessInfo.processInfo.systemUptime
            defer {
                if self.runtime.isCurrent(previewRun), isCurrent() {
                    let now = ProcessInfo.processInfo.systemUptime
                    self.recordPerformance(now: now, work: now - diagnosticArrival)
                }
            }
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
            case .deliver: break
            }
            let mainQueuedAt = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let current = self.runtime.isCurrent(previewRun) && delivery.isMediaCurrent
                let mainStarted = ProcessInfo.processInfo.systemUptime
                let submit = current ? self.onVideo : nil
                submit?(data, codec, frame.annexBUnitRanges)
                let submitted = submit != nil
                let mainElapsed = ProcessInfo.processInfo.systemUptime - mainStarted
                self.queue.async { [weak self] in
                    guard let self else { return }
                    // The existing backlog counts every queued delivery across run
                    // resets. Retired frames must still release their admission.
                    if self.previewFlow.consumed() {
                        // Accounting is receiver-wide, including retired deliveries.
                        // The current run alone owns the deferred recovery request.
                        self.requestKeyFrameOnQueue(reason: CWL("本机显示积压"))
                    }
                    guard submitted, self.runtime.isCurrent(previewRun), delivery.isMediaCurrent else { return }
                    self.diagnosticMainDelay = max(self.diagnosticMainDelay, mainStarted - mainQueuedAt)
                    self.diagnosticMainWork = max(self.diagnosticMainWork, mainElapsed)
                    self.diagnosticPreviewSubmitted += 1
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
        let selectedSourceDiagnostics = ProjectionVideoDiagnostics()
        secondary?.enableExternalMap(output: { [weak self, weak media, weak state] data, codec, map, changed in
            guard let self, let media, let state, self.runtime.isCurrent(previewRun),
                  self.sessionManager.session(id: sessionID) === state, state.media === media else { return }
            let received = ProcessInfo.processInfo.systemUptime
            if changed {
                selectedSourceDiagnostics.reset()
                self.log(map ? "外接画面切换到副屏地图" : "外接画面切换到主屏")
                if configuration.videoOutputPort != nil {
                    self.videoOutput.switchBrowserScreen(codec: codec, map: map, sourceID: media.outputVideoSourceID)
                }
            }
            let ranges = try? AnnexB.unitRanges(in: data)
            let keyframe = changed || (ranges?.contains {
                codec.isRandomAccess(firstByte: data[$0.lowerBound])
            } ?? false)
            let adapted = ProcessInfo.processInfo.systemUptime
            selectedSourceDiagnostics.ingress(bytes: data.count, at: received)
            selectedSourceDiagnostics.record(.adaptation, seconds: adapted - received)
            if let summary = selectedSourceDiagnostics.report(mode: map ? "source-map" : "source-main",
                format: codec.displayName, now: adapted) { self.log(summary) }
            projectionFrames.publish(ProjectionVideoFrame(data: data, codec: codec == .h264 ? .h264 : .hevc,
                presentationTimeNanoseconds: nil, isKeyFrame: keyframe, annexBUnitRanges: ranges))
        }, resumeMain: { [weak self, weak media, weak state] in
            guard let self, let media, let state, self.runtime.isCurrent(previewRun),
                  self.sessionManager.session(id: sessionID) === state, state.media === media else { return }
            self.requestKeyFrameOnQueue(reason: "副屏切回主屏")
        })
        return secondary?.externalMapEnabled == true
    }

    private func handleCarPlayCommand(type: String, url: String?, state: SessionState) {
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

/// Run-local native canvas choice for the ordinary EasyConn profiles only.
/// The PXC worker may select before the receiver queue reaches its bounded preflight.
/// Once either side commits, later REQ16/reconnects must not change the live source raster.
final class EasyConnNativeCanvasSelection: @unchecked Sendable {
    private let lock = NSLock()
    private let initial: ReceiverConfiguration
    private var selected: ReceiverConfiguration?

    init(_ configuration: ReceiverConfiguration) { initial = configuration }

    func select(_ request: ProjectionVideoFormat) -> ProjectionVideoFormat {
        lock.lock(); defer { lock.unlock() }
        let chosen = selected ?? initial.applyingEasyConnNegotiatedCanvas(request)
        selected = chosen
        return .init(width: chosen.width, height: chosen.height, fps: chosen.maxFPS)
    }

    func commit() -> ReceiverConfiguration {
        lock.lock(); defer { lock.unlock() }
        let chosen = selected ?? initial
        selected = chosen
        return chosen
    }
}

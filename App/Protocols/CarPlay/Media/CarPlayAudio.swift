// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif
import AVFoundation
import CryptoKit

// One interruption state per media session, including gaps between RTP streams.
final class MediaAudioInterruptionGate {
    private let lock = NSLock()
    private var blocked = false
    private var interrupted = false
    private var resumeObservers: [UUID: () -> Void] = [:]
    func observePermittedResume(_ callback: @escaping () -> Void) -> UUID {
        lock.lock(); defer { lock.unlock() }
        let id = UUID(); resumeObservers[id] = callback; return id
    }
    func removeResumeObserver(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }; resumeObservers.removeValue(forKey: id)
    }
    #if os(iOS)
    private var observer: NSObjectProtocol?
    init() {
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            self?.update(began: type == .began, mayResume: options.contains(.shouldResume))
        }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    #endif
    func update(began: Bool, mayResume: Bool) {
        lock.lock()
        let wasBlocked = blocked
        if began { interrupted = true; blocked = true }
        else if interrupted { interrupted = false; blocked = !mayResume }
        let callbacks = wasBlocked && !blocked ? Array(resumeObservers.values) : []
        lock.unlock()
        callbacks.forEach { $0() }
    }
    var allowsActivation: Bool {
        lock.lock(); defer { lock.unlock() }; return !blocked
    }
    var activationState: String {
        lock.lock(); defer { lock.unlock() }
        return interrupted ? "interrupted" : (blocked ? "resumeDenied" : "allowed")
    }
}

// Local render backlog, not hardware output latency. No route identity inference.
struct NativeRenderBacklog {
    private var lastRecovery = -Double.infinity
    mutating func shouldRecover(queuedFrames: Int, incomingFrames: Int, sampleRate: Int, now: Double) -> Bool {
        guard sampleRate > 0, sampleRate <= Int.max / 3, incomingFrames > 0,
              incomingFrames <= sampleRate * 3 / 4, queuedFrames >= 0,
              queuedFrames > sampleRate * 3 / 4 - incomingFrames,
              now.isFinite, now - lastRecovery >= 1 else { return false }
        lastRecovery = now
        return true
    }
}

// Aggregate signal evidence only: never retain or log audio samples.
struct NativeSignalWindow {
    private(set) var peak: Float = 0
    private(set) var samples = 0
    private(set) var nonSilent = 0
    private(set) var invalid = 0
    mutating func observe(_ value: Float) {
        samples += 1
        guard value.isFinite else { invalid += 1; return }
        let magnitude = abs(value)
        peak = max(peak, magnitude)
        if magnitude > 0.0001 { nonSilent += 1 }
    }
}

// CarLife-only diagnostic windows: metadata and aggregate levels, never audio content.
// Preserve negotiated RTP clocks; observe actual wire timestamps without rewriting them.
struct CarLifeVoiceEvidence {
    private var previous: UInt32?
    private var count = 0
    private var minStep: UInt32?
    private var maxStep: UInt32 = 0
    private var first = true
    mutating func observe(timestamp: UInt32, frames: Int, opusTOC: UInt8?) -> String? {
        if let previous {
            let step = timestamp &- previous
            minStep = min(minStep ?? step, step)
            maxStep = max(maxStep, step)
        }
        previous = timestamp
        count += 1
        guard first || count >= 50 else { return nil }
        let step = minStep.map { "\($0)...\(maxStep)" } ?? "unobserved"
        let toc = opusTOC.map { "config=\($0 >> 3) stereo=\(($0 >> 2) & 1) countCode=\($0 & 3)" } ?? "n/a"
        let report = "packets=\(count) rtpStep=\(step) pcmFramesLast=\(frames) opusTOC=\(toc)"
        first = false; count = 0; minStep = nil; maxStep = 0
        return report
    }
}

struct CarLifePCMLevelEvidence {
    private var count = 0
    private var samples = 0
    private var peak = 0
    private var sumSquares: Double = 0
    private var clipped = 0
    private var first = true
    mutating func observe(_ pcm: Data) -> String? {
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { return nil }
        pcm.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in stride(from: 0, to: bytes.count, by: 2) {
                let value = Int(Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8))
                let magnitude = abs(value)
                peak = max(peak, magnitude); samples += 1
                sumSquares += Double(value) * Double(value)
                if value == -32768 || value == 32767 { clipped += 1 }
            }
        }
        count += 1
        guard first || count >= 50 else { return nil }
        let rms = Int((sumSquares / Double(samples)).squareRoot().rounded())
        let report = "packets=\(count) samples=\(samples) peak=\(peak) rms=\(rms) clipped=\(clipped)"
        first = false; count = 0; samples = 0; peak = 0; sumSquares = 0; clipped = 0
        return report
    }
}

// Per-stream, bounded aggregate diagnostics. No payload, identity or wall-clock data.
struct AudioIngressTiming {
    private var previousStart: UInt64?
    private var previousEnd: UInt64?
    private var windowStart: UInt64?
    private var count = 0
    private var gap: UInt64 = 0
    private var idle: UInt64 = 0
    private var decryptMax: UInt64 = 0
    private var decodeMax: UInt64 = 0
    private var processingMax: UInt64 = 0
    private var authenticated = 0
    private var decoded = 0

    mutating func observe(start: UInt64, end: UInt64, decrypted: UInt64?, decode: UInt64?) -> String? {
        if windowStart == nil { windowStart = start }
        if let previousStart { gap = max(gap, start - previousStart) }
        if let previousEnd { idle = max(idle, start - previousEnd) }
        previousStart = start
        previousEnd = end
        count += 1
        processingMax = max(processingMax, end - start)
        if let decrypted { authenticated += 1; decryptMax = max(decryptMax, decrypted) }
        if let decode { decoded += 1; decodeMax = max(decodeMax, decode) }
        guard let windowStart, end - windowStart >= 5_000_000_000 else { return nil }
        let report = "B02 audio ingress: stream=102 packets=\(count) authenticated=\(authenticated) decodeCalls=\(decoded) dequeueGapMaxUs=\(gap / 1000) betweenHandlersMaxUs=\(idle / 1000) decryptMaxUs=\(decryptMax / 1000) decodeMaxUs=\(decodeMax / 1000) handlerMaxUs=\(processingMax / 1000)"
        self.windowStart = end
        count = 0; authenticated = 0; decoded = 0
        gap = 0; idle = 0; decryptMax = 0; decodeMax = 0; processingMax = 0
        return report
    }
}

typealias CarPlayCallMicSource = (@escaping (Data) -> Void, @escaping () -> Void) -> () -> Void

final class CarPlayAudio {
    let dataPort: UInt16
    let controlPort: UInt16
    let format: ReceiverAudioFormat
    let connectionID: UInt64
    private let queue: DispatchQueue
    private let data: AudioDatagramPort
    private let control: AudioDatagramPort
    private let cipher: AudioStream
    // Construct the playback graph only when authenticated audio actually arrives. Creating
    // it during RTSP SETUP can block for seconds while iOS switches the CarPlay audio route.
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var decoder: NativeAudioDecoder?
    private let aacPassthrough: Bool
    private let prefersNativePCM16: Bool
    var carLifeVoiceRole: String?
    private var carLifeDownlinkEvidence = CarLifeVoiceEvidence()
    private var nativePCM16Rejected = false
    private var microphone: NativeMicrophone?
    private var nativeVoiceRoutingOnly = false
    private var playbackFlow: any ProjectionAudioPlaybackFlow
    private let interruptionGate: MediaAudioInterruptionGate
    private let holdsBackgroundAudioSession: () -> Bool
    private var active = true
    private let retirementLock = NSLock()
    private var retirementRequested = false
    var setupLifetime: ReceiverAudioSetupLifetime?
    private var isRetiring: Bool {
        retirementLock.lock(); defer { retirementLock.unlock() }
        return retirementRequested
    }
    private var renderBacklog = NativeRenderBacklog()
    private var signalWindow = NativeSignalWindow()
    private var renderedFrames: UInt64 = 0
    private var backlogRecoveries = 0
    private var playing = false
    private var playbackGeneration: UInt64 = 0
    #if os(iOS)
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var playbackInterrupted = false
    private var resumeDenied = false
    #endif
    private var microphoneStartRequested = false
    private var startMicrophoneWithoutDownlink = false
    private var sessionLease = false
    private var rejected = 0
    private var firstTimestamp: UInt32?
    private var lastTimestamp: UInt32?
    private let streamType: Int
    private var timing = AudioIngressTiming()
    private var packets = 0
    private var latePackets = 0
    private var overflowPackets = 0
    private var nextStatistics = 0.0
    private let feedbackLock = NSLock()
    private var renderedSampleTime: UInt32?
    private var storedAudioEvidence: ReceiverAudioStreamEvidence?
    // Set during SETUP before start queues the render work; output observations
    // are owned by the render queue. Publish only format transitions.
    private var collectsOutputEvidence = false
    private var lastObservedOutput: ReceiverAudioOutputEvidence?
    var audioEvidence: ReceiverAudioStreamEvidence? {
        feedbackLock.lock(); defer { feedbackLock.unlock() }
        return storedAudioEvidence
    }
    func setAudioEvidence(_ value: ReceiverAudioStreamEvidence) {
        feedbackLock.lock(); defer { feedbackLock.unlock() }
        storedAudioEvidence = value
        collectsOutputEvidence = true
    }
    private func noteOutput(_ value: ReceiverAudioOutputEvidence) {
        guard collectsOutputEvidence, value != lastObservedOutput else { return }
        lastObservedOutput = value
        feedbackLock.lock(); defer { feedbackLock.unlock() }
        storedAudioEvidence?.observedOutput = value
    }
    private func notePCMOutput(_ buffer: AVAudioPCMBuffer, stage: String) {
        guard collectsOutputEvidence else { return }
        let observed = buffer.format
        noteOutput(ReceiverAudioOutputEvidence(stage: stage, representation: "PCM",
            sampleRate: observed.sampleRate, channels: Int(observed.channelCount),
            bitsPerChannel: Int(observed.streamDescription.pointee.mBitsPerChannel), interleaved: observed.isInterleaved))
    }
    private func noteMicrophoneSubmission(_ source: String) {
        feedbackLock.lock(); defer { feedbackLock.unlock() }
        storedAudioEvidence?.submittedMicrophoneSource = source
    }
    private var browserClock: (rtp: UInt32, host: UInt64)?
    var onLog: ((String) -> Void)?
    var onNativePCMFormat: ((AVAudioFormat) -> Void)?
    private var cancelCallMic: (() -> Void)?
    private var reportedBlockedVoiceInput = false
    private var permittedResumeObserver: UUID?
    private var onVehicleVoice: ((AVAudioPCMBuffer?, UInt64) -> Void)?
    private var onMediaAAC: ((Data, UInt64) -> Void)?
    private var compatibleAAC: ((Data, UInt64, Int) -> Bool)?
    private var onBrowserAudio: ((AVAudioPCMBuffer, UInt64) -> Void)?
    init(secret: SymmetricKey, peerAddress: String, connectionID: UInt64, format: ReceiverAudioFormat, streamType: Int, microphonePort: UInt16? = nil, aacPassthrough: Bool = false, compatibleAAC: Bool = false, prefersNativePCM16: Bool = false, playbackFlow: any ProjectionAudioPlaybackFlow, interruptionGate: MediaAudioInterruptionGate, holdsBackgroundAudioSession: @escaping () -> Bool) throws {
        self.queue = ProjectionAudioSession.renderQueue; self.connectionID = connectionID; self.format = format
        self.streamType = streamType
        self.playbackFlow = playbackFlow
        self.interruptionGate = interruptionGate
        self.holdsBackgroundAudioSession = holdsBackgroundAudioSession
        guard !aacPassthrough || (format.isAAC && format.sampleRate == 48000 && format.channels == 2 && microphonePort == nil) else {
            throw ProtocolError.malformed(CWL("{1} 解码器不可用", [String(describing: format.name)]))
        }
        self.aacPassthrough = aacPassthrough
        self.prefersNativePCM16 = prefersNativePCM16
        decoder = (aacPassthrough || compatibleAAC) ? nil : try NativeAudioDecoder(format: format)
        cipher = AudioStream(secret: secret, connectionID: connectionID)
        data = try AudioDatagramPort(queue: ProjectionAudioSession.renderQueue, peerAddress: peerAddress,
            malformedPeer: { ProtocolError.malformed(CWL("音频对端地址")) })
        control = try AudioDatagramPort(queue: ProjectionAudioSession.renderQueue, peerAddress: peerAddress,
            malformedPeer: { ProtocolError.malformed(CWL("音频对端地址")) })
        dataPort = data.port; controlPort = control.port
        if let microphonePort, !format.isAAC, format.channels == 1 {
            microphone = NativeMicrophone(secret: secret, connectionID: connectionID, address: peerAddress, port: microphonePort, format: format, interruptionGate: interruptionGate)
        }
    }

    /// Arm the datagram receiver only after SETUP has committed its routing decision.
    func start(onBrowserAudio: ((AVAudioPCMBuffer, UInt64) -> Void)?) {
        start(onBrowserAudio: onBrowserAudio, onMediaAAC: nil)
    }

    func start(onBrowserAudio: ((AVAudioPCMBuffer, UInt64) -> Void)?, onMediaAAC: ((Data, UInt64) -> Void)?, compatibleAAC: ((Data, UInt64, Int) -> Bool)? = nil, onVehicleVoice: ((AVAudioPCMBuffer?, UInt64) -> Void)? = nil,
               vehicleMic: ((((Data) -> Void)?, (() -> Void)?) -> Void)? = nil, callMic: CarPlayCallMicSource? = nil,
               explicitVoiceInput: Bool = false, preferBuiltInVoiceFallback: Bool = false, retryPermittedVoiceResume: Bool = false,
               nativeVoiceRoutingOnly: Bool = false) {
        queue.async {
            guard self.active, !self.isRetiring else { return }
            guard self.aacPassthrough == (onMediaAAC != nil) else { return }
            self.onVehicleVoice = onVehicleVoice
            self.nativeVoiceRoutingOnly = nativeVoiceRoutingOnly
            if nativeVoiceRoutingOnly && callMic == nil && vehicleMic == nil {
                self.onLog?("CarPlay native voice input: no admitted accessory capture; application capture disabled; system route not established")
            }
            if let microphone = self.microphone {
                microphone.preferBuiltInVoiceFallback = preferBuiltInVoiceFallback && !nativeVoiceRoutingOnly
                if !nativeVoiceRoutingOnly && retryPermittedVoiceResume && explicitVoiceInput && self.permittedResumeObserver == nil {
                    self.permittedResumeObserver = self.interruptionGate.observePermittedResume { [weak self] in
                        self?.queue.async { [weak self] in
                            guard let self, self.active, !self.isRetiring, self.startMicrophoneWithoutDownlink,
                                  self.cancelCallMic == nil, !self.microphoneStartRequested else { return }
                            self.startSystemMicrophone()
                        }
                    }
                }
                microphone.reportVoiceSubmission = explicitVoiceInput
                microphone.carLifeVoiceRole = self.carLifeVoiceRole
                if self.audioEvidence != nil {
                    microphone.onPacketSubmitted = { [weak self] source in self?.noteMicrophoneSubmission(source) }
                }
                if let callMic {
                    self.startCallMic(callMic, microphone: microphone)
                } else if let vehicleMic {
                    self.startCallMic({ receive, unavailable in
                        vehicleMic(receive, unavailable)
                        return { vehicleMic(nil, nil) }
                    }, microphone: microphone)
                } else if explicitVoiceInput && !nativeVoiceRoutingOnly {
                    self.startMicrophoneWithoutDownlink = true
                    self.startSystemMicrophone()
                }
            }
            self.onMediaAAC = onMediaAAC
            self.compatibleAAC = compatibleAAC
            self.onBrowserAudio = onBrowserAudio
            guard onMediaAAC == nil else {
                self.data.onPacket = { [weak self] in self?.receive($0) }
                return
            }
            if onBrowserAudio == nil, !self.sessionLease {
                self.sessionLease = true
                ProjectionAudioSession.streamDidStart()
            }
            #if os(iOS)
            if self.routeObserver == nil {
                self.routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] note in
                    let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                    let reason = rawReason.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)).map { String(describing: $0) } ?? "unknown"
                    self?.queue.async { [weak self] in
                        guard let self, self.active else { return }
                        self.logAudioRouteSnapshot(event: "route-change/\(reason)")
                        if self.startMicrophoneWithoutDownlink && self.interruptionGate.allowsActivation {
                            self.startSystemMicrophone()
                        }
                        if self.onBrowserAudio == nil {
                            self.recoverStoppedPlaybackGraph()
                        }
                    }
                }
                self.logAudioRouteSnapshot(event: onBrowserAudio == nil ? "native-route-observer-installed" : "browser-forwarding-route-observer-installed")
            }
            if onBrowserAudio == nil, self.mediaResetObserver == nil {
                self.mediaResetObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
                    self?.queue.async { [weak self] in
                        guard let self, self.active else { return }
                        self.retirePlaybackGraph()
                        guard self.cancelCallMic == nil else { return }
                        self.retireVehicleMic()
                        if let microphone = self.microphone {
                            microphone.cancelPendingActivation()
                            DispatchQueue.main.async { microphone.stop() }
                        }
                    }
                }
            }
            if onBrowserAudio == nil, self.interruptionObserver == nil {
                self.interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
                    guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                          let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                    let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                    self?.queue.async { [weak self] in
                        guard let self, self.active else { return }
                        if self.nativeVoiceRoutingOnly {
                            let session = AVAudioSession.sharedInstance()
                            let inputs = session.currentRoute.inputs.map { $0.portType.rawValue }.joined(separator: ",")
                            let outputs = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
                            self.onLog?("CarPlay voice interruption evidence: type=\(type.rawValue) shouldResume=\(options.contains(.shouldResume)) gate=\(self.interruptionGate.activationState) inputs=\(inputs) outputs=\(outputs); app route only")
                        }
                        if type == .began {
                            self.playbackInterrupted = true
                            self.retirePlaybackGraph()
                            // Vehicle PCM uses the negotiated uplink independently of local audio.
                            guard self.cancelCallMic == nil else { return }
                            self.retireVehicleMic()
                            // Retire private capture on interruption; a fresh negotiated input
                            // stream is required before recording can restart.
                            if let microphone = self.microphone {
                                // A not-yet-started negotiated system fallback may wait for
                                // a permitted resume. Already-started/pending activations
                                // still retire and require a fresh stream.
                                if self.permittedResumeObserver != nil, self.startMicrophoneWithoutDownlink,
                                   !self.microphoneStartRequested { return }
                                microphone.cancelPendingActivation()
                                DispatchQueue.main.async { microphone.stop() }
                            }
                        } else if type == .ended {
                            self.playbackInterrupted = false
                            self.resumeDenied = !options.contains(.shouldResume)
                            if self.startMicrophoneWithoutDownlink && !self.resumeDenied {
                                self.startSystemMicrophone()
                            }
                        }
                    }
                }
            }
            #endif
            self.data.onPacket = { [weak self] in self?.receive($0) }
        }
    }

    private func startCallMic(_ source: CarPlayCallMicSource, microphone: NativeMicrophone) {
        microphoneStartRequested = true
        microphone.onLog = onLog
        let fallback: () -> Void = { [weak self, weak microphone] in
            self?.queue.async { [weak self, weak microphone] in
                guard let self, let microphone, self.active, !self.isRetiring, self.cancelCallMic != nil else { return }
                self.retireVehicleMic()
                DispatchQueue.main.async { [weak microphone] in microphone?.disableExternal() }
                if self.nativeVoiceRoutingOnly {
                    self.onLog?("CarPlay vehicle voice input unavailable: stopped accessory capture; native route renegotiation required, no application capture")
                    return
                }
                if self.interruptionGate.allowsActivation {
                    self.onLog?("车载麦克风不可用，尝试使用系统麦克风")
                } else {
                    self.onLog?("车载麦克风不可用，等待 iOS 允许系统采集")
                }
                self.microphoneStartRequested = false
                self.startMicrophoneWithoutDownlink = true
                self.startSystemMicrophone()
            }
        }
        DispatchQueue.main.async { [weak self, weak microphone] in
            guard let self, !self.isRetiring, let microphone else { return }
            if microphone.startExternal(duringLocalInterruption: true) {
                microphone.watchExternalInput(unavailable: fallback)
            } else {
                fallback()
            }
        }
        cancelCallMic = source(externalMicSink(microphone), fallback)
    }

    private func startSystemMicrophone() {
        guard !nativeVoiceRoutingOnly, let microphone, active, !isRetiring, !microphoneStartRequested else { return }
        guard interruptionGate.allowsActivation else {
            if startMicrophoneWithoutDownlink && !reportedBlockedVoiceInput {
                reportedBlockedVoiceInput = true
                onLog?("Voice system input deferred: iOS interruption gate denies activation; state=\(interruptionGate.activationState)")
            }
            return
        }
        reportedBlockedVoiceInput = false
        microphoneStartRequested = true
        microphone.onLog = onLog
        DispatchQueue.main.async { [weak self, weak microphone] in
            guard let self, !self.isRetiring, let microphone else { return }
            if self.interruptionGate.allowsActivation {
                microphone.start()
            } else {
                self.queue.async { [weak self] in self?.microphoneStartRequested = false }
            }
        }
    }

    private func externalMicSink(_ microphone: NativeMicrophone) -> (Data) -> Void {
        let slots = DispatchSemaphore(value: 4)
        return { [weak self, weak microphone] bytes in
            guard slots.wait(timeout: .now()) == .success else { return }
            let receivedAt = DispatchTime.now().uptimeNanoseconds
            DispatchQueue.main.async { [weak self, weak microphone] in
                defer { slots.signal() }
                guard let self, !self.isRetiring,
                      DispatchTime.now().uptimeNanoseconds - receivedAt <= 250_000_000 else { return }
                microphone?.receiveExternal(bytes)
            }
        }
    }

    private func receive(_ wire: Data) {
        guard active, !isRetiring else { return }
        // This is userspace dequeue time, not kernel/network arrival time.
        let measured = streamType == 102 && !aacPassthrough
        let began = measured ? DispatchTime.now().uptimeNanoseconds : 0
        var decrypted: UInt64? = nil
        var decodeDuration: UInt64? = nil
        defer {
            if measured {
                let ended = DispatchTime.now().uptimeNanoseconds
                if let report = timing.observe(start: began, end: ended, decrypted: decrypted, decode: decodeDuration) {
                    onLog?(report)
                }
            }
        }
        do {
            let packet = try cipher.receive(wire)
            if measured { decrypted = DispatchTime.now().uptimeNanoseconds - began }
            let arrival = DispatchTime.now().uptimeNanoseconds / 1000
            // Decode every accepted compressed packet to preserve the codec's overlap state.
            packets += 1
            if let lastTimestamp, Int32(bitPattern: packet.timestamp &- lastTimestamp) <= 0 { latePackets += 1; return }
            lastTimestamp = packet.timestamp
            if let onMediaAAC {
                onMediaAAC(packet.samples, browserTimestamp(packet.timestamp, arrival: arrival))
                if collectsOutputEvidence { noteOutput(.init(stage: "authenticated-compressed-submission", representation: "AAC-LC (SETUP)")) }
                return
            }
            if let compatibleAAC {
                if compatibleAAC(packet.samples, browserTimestamp(packet.timestamp, arrival: arrival), format.sampleRate) {
                    if collectsOutputEvidence { noteOutput(.init(stage: "authenticated-compressed-submission", representation: "AAC-LC (SETUP)")) }
                    return
                }
                // Fall back once for this stream; don't oscillate or decode every AAC packet.
                self.compatibleAAC = nil
            }
            if decoder == nil, !aacPassthrough { decoder = try NativeAudioDecoder(format: format) }
            guard let decoder else { return }
            // A negotiated private input must not depend on local speaker playback.
            // Browser output never starts a private microphone; preserve that ordering.
            if onBrowserAudio == nil { startSystemMicrophone() }
            if let forward = onBrowserAudio ?? onVehicleVoice {
                let decodeStart = measured ? DispatchTime.now().uptimeNanoseconds : 0
                let decoded = try decoder.decodeForBrowser(packet.samples)
                if measured { decodeDuration = DispatchTime.now().uptimeNanoseconds - decodeStart }
                guard let buffer = decoded else { return }
                if let role = carLifeVoiceRole,
                   let report = carLifeDownlinkEvidence.observe(timestamp: packet.timestamp, frames: Int(buffer.frameLength),
                       opusTOC: format.isOpus ? packet.samples.first : nil) {
                    onLog?("CarLife voice evidence role=\(role) downlink authenticated-decoded rate=\(format.sampleRate) \(report)")
                }
                forward(buffer, browserTimestamp(packet.timestamp, arrival: arrival))
                notePCMOutput(buffer, stage: "forwarded-buffer-submission")
                return
            }
            // SETUP admits exactly one sink. Native playback follows the system route;
            // the browser branch above never schedules the local player. A port type
            // cannot establish that the selected endpoint is our own receiver.
            let decodeStart = measured ? DispatchTime.now().uptimeNanoseconds : 0
            let tryPCM16 = prefersNativePCM16 && !nativePCM16Rejected && !format.isAAC && !format.isOpus
            let decoded = try tryPCM16 ? decoder.decodeForBrowser(packet.samples) : decoder.decode(packet.samples)
            if measured { decodeDuration = DispatchTime.now().uptimeNanoseconds - decodeStart }
            guard var buffer = decoded else { return }
            #if os(iOS)
            guard interruptionGate.allowsActivation, !playbackInterrupted, !resumeDenied else { return }
            #endif
            // AVAudioEngine may stop on a hardware format change without an interruption.
            // Retire its queued buffers before admission so a full stale queue cannot
            // prevent the next packet from rebuilding the graph.
            #if os(iOS)
            recoverStoppedPlaybackGraph()
            #endif
            let frames = Int(buffer.frameLength)
            let now = ProcessInfo.processInfo.systemUptime
            if let channels = buffer.floatChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<frames { signalWindow.observe(channels[channel][frame]) }
                }
            }
            if let channels = buffer.int16ChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<frames { signalWindow.observe(Float(channels[channel][frame * buffer.stride]) / 32768) }
                }
            }
            defer { logNativeStatistics(now: now) }
            // Recover to fresh audio instead of indefinitely rejecting new packets behind
            // stale buffers. Keep the decoder, engine and session; invalidate old callbacks.
            if playing, let player, renderBacklog.shouldRecover(queuedFrames: playbackFlow.queuedFrames,
                incomingFrames: frames, sampleRate: format.sampleRate, now: now) {
                playbackGeneration &+= 1
                player.stop()
                playbackFlow.clearQueue()
                firstTimestamp = packet.timestamp
                feedbackLock.lock(); renderedSampleTime = nil; feedbackLock.unlock()
                backlogRecoveries += 1
                onLog?("F04 native render backlog recovered; rebuffering fresh audio")
            }
            guard playbackFlow.canEnqueue(frames: frames, sampleRate: format.sampleRate) else { overflowPackets += 1; return }
            if !playing {
                guard playbackFlow.beginPlaybackAttempt(now: now) else { return }
                #if os(iOS)
                _ = try ProjectionAudioSession.prepareProjectionPlayback(
                    needsMicrophone: false,
                    holdsBackgroundAudioSession: holdsBackgroundAudioSession())
                logAudioRouteSnapshot(event: "projection-playback-activated")
                #endif
                let engine: AVAudioEngine
                if let existing = self.engine { engine = existing }
                else {
                    var graph = AVAudioEngine()
                    var node = AVAudioPlayerNode()
                    graph.attach(node)
                    if buffer.format.commonFormat == .pcmFormatInt16 {
                        // Ask the actual player/mixer buses to accept the source format;
                        // do not force an unsupported integer connection (Swift cannot catch NSException).
                        if Self.acceptsPCM16(buffer.format, player: node, mixer: graph.mainMixerNode) {
                            graph.connect(node, to: graph.mainMixerNode, format: buffer.format)
                        } else {
                            nativePCM16Rejected = true
                            guard let fallback = try decoder.decode(packet.samples) else { return }
                            buffer = fallback
                            graph = AVAudioEngine(); node = AVAudioPlayerNode(); graph.attach(node)
                            graph.connect(node, to: graph.mainMixerNode, format: decoder.output)
                        }
                    } else {
                        if tryPCM16 { nativePCM16Rejected = true }
                        graph.connect(node, to: graph.mainMixerNode, format: decoder.output)
                    }
                    engine = graph
                    self.engine = engine; self.player = node
                }
                do { try engine.start() } catch {
                    if buffer.format.commonFormat == .pcmFormatInt16 {
                        nativePCM16Rejected = true
                        self.player?.stop(); engine.stop(); self.player = nil; self.engine = nil
                        onLog?("Native PCM16 graph unavailable; using existing Float32 playback on next packet")
                    }
                    #if os(iOS)
                    ProjectionAudioSession.deactivateSessionIfIdle(holdsBackgroundAudioSession: holdsBackgroundAudioSession)
                    #endif
                    throw error
                }
                playing = true
                firstTimestamp = packet.timestamp
                onLog?(CWL("原生 {1} 播放已开始：{2} Hz，{3} 声道", [String(describing: format.name), String(describing: format.sampleRate), String(describing: format.channels)]))
                #if os(iOS)
                let session = AVAudioSession.sharedInstance()
                let mixer = engine.mainMixerNode.outputFormat(forBus: 0)
                onNativePCMFormat?(mixer)
                let ports = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ", ")
                onLog?(CWL("音频输出路由：{1}", [ports]))
                onLog?("CarPlay audio: mixer \(mixer.sampleRate) Hz / \(mixer.channelCount) ch; iOS session \(session.sampleRate) Hz / \(session.outputNumberOfChannels) ch")
                #endif
            }
            guard let player else { return }
            if prefersNativePCM16, !format.isAAC, !format.isOpus {
                let playerFormat = player.outputFormat(forBus: 0)
                if (buffer.format.commonFormat == .pcmFormatInt16 || playerFormat.commonFormat == .pcmFormatInt16),
                   !playerFormat.isEqual(buffer.format) {
                    // Never submit mismatched sample representation/layout to the player.
                    nativePCM16Rejected = true
                    player.stop(); engine?.stop(); self.player = nil; self.engine = nil
                    playbackGeneration &+= 1; playbackFlow.clearQueue(); playing = false
                    firstTimestamp = nil
                    feedbackLock.lock(); renderedSampleTime = nil; feedbackLock.unlock()
                    return
                }
            }
            playbackFlow.scheduled(frames: frames)
            let generation = playbackGeneration
            player.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
                self?.queue.async { [weak self] in
                    guard let self, self.active, !self.isRetiring, self.playbackGeneration == generation else { return }
                    self.renderedFrames &+= UInt64(frames)
                    if self.playbackFlow.played(frames: frames) { self.player?.pause() }
                }
            }
            notePCMOutput(buffer, stage: "native-player-buffer-submission")
            if playbackFlow.readyToResume(sampleRate: format.sampleRate, isAAC: format.isAAC) {
                player.play()
            }
            updateFeedback()
        } catch {
            rejected += 1
            if rejected <= 3 { onLog?(CWL("音频数据包被拒绝：{1}", [String(describing: error.localizedDescription)])) }
        }
    }
    private static func acceptsPCM16(_ format: AVAudioFormat, player: AVAudioPlayerNode, mixer: AVAudioMixerNode) -> Bool {
        guard format.commonFormat == .pcmFormatInt16,
              player.auAudioUnit.outputBusses.count > 0, mixer.auAudioUnit.inputBusses.count > 0 else { return false }
        let source = player.auAudioUnit.outputBusses[0], sink = mixer.auAudioUnit.inputBusses[0]
        do {
            try source.setFormat(format); try sink.setFormat(format)
            return source.format.isEqual(format) && sink.format.isEqual(format)
        } catch { return false }
    }

    private func logNativeStatistics(now: Double) {
        if now >= nextStatistics {
            nextStatistics = now + 5
            let position: AVAudioFramePosition?
            if let player, let time = player.lastRenderTime { position = player.playerTime(forNodeTime: time)?.sampleTime }
            else { position = nil }
            onLog?("F04 native render: decodedSamples=\(signalWindow.samples) nonSilent=\(signalWindow.nonSilent) invalid=\(signalWindow.invalid) peak=\(signalWindow.peak) renderedFrames=\(renderedFrames) playerSampleTime=\(String(describing: position)) engineRunning=\(engine?.isRunning == true) playerPlaying=\(player?.isPlaying == true) recoveries=\(backlogRecoveries)")
            signalWindow = NativeSignalWindow()
            onLog?(CWL("音频状态：数据包={1}，队列={2}ms，欠载={3}，延迟={4}，溢出={5}，拒绝={6}", [String(describing: packets), String(describing: playbackFlow.queuedFrames * 1000 / format.sampleRate), String(describing: playbackFlow.underruns), String(describing: latePackets), String(describing: overflowPackets), String(describing: rejected)]))
        }
    }
    #if os(iOS)
    private func logAudioRouteSnapshot(event: String) {
        let session = AVAudioSession.sharedInstance()
        // Record routing properties only; endpoint names and persistent IDs are
        // unnecessary for source/sink isolation and may identify a user's device.
        func describe(_ port: AVAudioSessionPortDescription) -> String {
            let channels = port.channels?.count ?? 0
            return "type=\(port.portType.rawValue);channels=\(channels)"
        }
        let inputs = session.currentRoute.inputs.map(describe).joined(separator: " | ")
        let outputs = session.currentRoute.outputs.map(describe).joined(separator: " | ")
        let available = (session.availableInputs ?? []).map(describe).joined(separator: " | ")
        onLog?("F04 route snapshot [\(event)]: category=\(session.category.rawValue) mode=\(session.mode.rawValue) options=\(session.categoryOptions.rawValue) inputs=[\(inputs)] outputs=[\(outputs)] availableInputs=[\(available)] rate=\(session.sampleRate) inputChannels=\(session.inputNumberOfChannels) outputChannels=\(session.outputNumberOfChannels)")
    }

    private func recoverStoppedPlaybackGraph() {
        guard playing, engine?.isRunning != true else { return }
        onLog?("F04 playback graph stopped by system; rebuilding on next admitted packet")
        retirePlaybackGraph()
    }
    private func retirePlaybackGraph() {
        guard engine != nil || playing else { return }
        playbackGeneration &+= 1
        player?.stop(); engine?.stop(); playbackFlow.clearQueue()
        player = nil; engine = nil
        playing = false
        firstTimestamp = nil
        feedbackLock.lock(); renderedSampleTime = nil; feedbackLock.unlock()
    }
    #endif

    private func browserTimestamp(_ rtp: UInt32, arrival: UInt64) -> UInt64 {
        if let anchor = browserClock {
            let samples = Int64(Int32(bitPattern: rtp &- anchor.rtp))
            let position = Int64(anchor.host) + samples * 1_000_000 / Int64(format.sampleRate)
            // Keep source timing through packet bursts, and re-anchor after a genuine clock reset.
            if samples >= 0, position >= 0, abs(position - Int64(arrival)) < 500_000 {
                return UInt64(position)
            }
        }
        browserClock = (rtp, arrival)
        return arrival
    }

    private func updateFeedback() {
        guard let firstTimestamp, let player, let render = player.lastRenderTime,
              let position = player.playerTime(forNodeTime: render) else { return }
        let rendered = firstTimestamp &+ UInt32(truncatingIfNeeded: max(0, position.sampleTime))
        feedbackLock.lock()
        renderedSampleTime = rendered
        feedbackLock.unlock()
    }

    func feedback(type: Int, ntp: UInt64) -> [String: Any] {
        // Never wait for AVAudioEngine or an iOS route transition on the RTSP/video queue.
        feedbackLock.lock()
        let rendered = renderedSampleTime
        feedbackLock.unlock()
        var info: [String: Any] = ["type": type, "sampleRate": format.sampleRate]
        if let rendered {
            info["sampleTime"] = NSNumber(value: rendered)
            info["timestamp"] = NSNumber(value: ntp)
            info["streamConnectionID"] = NSNumber(value: connectionID)
        }
        return info
    }

    func stop() {
        // Keep this stream alive until its queued teardown completes; a replacement stream may
        // negotiate immediately, but the render queue always observes the old stop first.
        setupLifetime?.retire()
        retirementLock.lock(); retirementRequested = true; retirementLock.unlock()
        queue.async { self.stopOnQueue() }
    }
    private func retireVehicleMic() {
        let cancel = cancelCallMic
        cancelCallMic = nil
        cancel?()
    }

    private func stopOnQueue() {
        guard active else { return }; active = false
        if let id = permittedResumeObserver { interruptionGate.removeResumeObserver(id); permittedResumeObserver = nil }
        retireVehicleMic()
        onVehicleVoice?(nil, 0)
        onVehicleVoice = nil
        playbackGeneration &+= 1
        #if os(iOS)
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver); self.routeObserver = nil }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver); self.interruptionObserver = nil }
        if let mediaResetObserver { NotificationCenter.default.removeObserver(mediaResetObserver); self.mediaResetObserver = nil }
        #endif
        if let microphone { microphone.cancelPendingActivation(); DispatchQueue.main.async { microphone.stop() } }; microphone = nil
        data.stop(); control.stop(); player?.stop(); engine?.stop(); playbackFlow.clearQueue()
        playing = false
        firstTimestamp = nil
        feedbackLock.lock(); renderedSampleTime = nil; feedbackLock.unlock()
        if sessionLease {
            sessionLease = false
            ProjectionAudioSession.streamDidStop()
            // Full media teardown owns deactivation; individual RTP replacement must not
            // deactivate the shared route between consecutive streams.
        }
    }

}

/// Converts one authenticated RTP payload to native Float32 PCM.
/// AAC payloads are raw access units, not ADTS containers.
final class NativeAudioDecoder {
    let output: AVAudioFormat
    private let format: ReceiverAudioFormat
    private var converter: AVAudioConverter?
    private var compressed: AVAudioFormat?
    // Lazily created on the render queue only for an admitted browser PCM16 stream.
    // AVAudioFormat supplies native-endian samples; network byte order is decoded below.
    private lazy var browserPCM16Format: AVAudioFormat? = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: Double(format.sampleRate),
        channels: AVAudioChannelCount(format.channels), interleaved: true)
    init(format: ReceiverAudioFormat) throws {
        self.format = format
        output = AVAudioFormat(standardFormatWithSampleRate: Double(format.sampleRate), channels: AVAudioChannelCount(format.channels))!
        if format.isAAC || format.isOpus {
            var description = AudioStreamBasicDescription(mSampleRate: Double(format.sampleRate), mFormatID: format.isOpus ? kAudioFormatOpus : kAudioFormatMPEG4AAC,
                mFormatFlags: format.isOpus ? 0 : 2, mBytesPerPacket: 0, mFramesPerPacket: format.isOpus ? UInt32(format.sampleRate / 50) : 1024, mBytesPerFrame: 0,
                mChannelsPerFrame: UInt32(format.channels), mBitsPerChannel: 0, mReserved: 0)
            guard let input = AVAudioFormat(streamDescription: &description), let codec = AVAudioConverter(from: input, to: output) else {
                throw ProtocolError.malformed(CWL("{1} 解码器不可用", [String(describing: format.name)]))
            }
            // Decoding changes the sample representation, not the negotiated rate.
            // Reject an unexpected converter format rather than silently resampling.
            guard codec.inputFormat.sampleRate == Double(format.sampleRate),
                  codec.outputFormat.sampleRate == Double(format.sampleRate) else {
                throw ProtocolError.malformed(CWL("音频格式"))
            }
            if format.isAAC { codec.magicCookie = Data(format.sampleRate == 44100 ? [0x12, 0x10] : [0x11, 0x90]) }
            codec.primeMethod = .none
            compressed = input; converter = codec
        }
    }
    func decode(_ payload: Data) throws -> AVAudioPCMBuffer? {
        try validatePayloadSize(payload)
        if let converter, let compressed {
            let input = AVAudioCompressedBuffer(format: compressed, packetCapacity: 1, maximumPacketSize: payload.count)
            input.packetCount = 1; input.byteLength = UInt32(payload.count)
            payload.withUnsafeBytes { input.data.copyMemory(from: $0.baseAddress!, byteCount: payload.count) }
            input.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: format.isOpus ? 0 : 1024, mDataByteSize: UInt32(payload.count))
            guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: format.isOpus ? AVAudioFrameCount(format.sampleRate * 120 / 1000) : 1024) else { throw ProtocolError.malformed(CWL("AAC 输出缓冲区")) }
            var supplied = false, error: NSError?
            let status = converter.convert(to: pcm, error: &error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return input
            }
            if status == .error { throw error ?? NSError(domain: "TDSAudio", code: 1) }
            return pcm.frameLength > 0 ? pcm : nil
        }
        let frames = try pcmFrameCount(payload)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(frames)), let planes = buffer.floatChannelData else {
            throw ProtocolError.malformed(CWL("PCM 输出缓冲区"))
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        payload.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for frame in 0..<frames {
                for channel in 0..<format.channels {
                    let index = (frame * format.channels + channel) * 2
                    let sample = Int16(bitPattern: UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]))
                    planes[channel][frame] = Float(sample) / 32768
                }
            }
        }
        return buffer
    }

    /// The browser wire already supports PCM16. For negotiated raw PCM only, avoid
    /// normalization into Float32 and subsequent browser re-quantization. Compressed
    /// AAC/Opus must still be decoded with the same stateful converter as native playback.
    func decodeForBrowser(_ payload: Data) throws -> AVAudioPCMBuffer? {
        if format.isAAC || format.isOpus { return try decode(payload) }
        try validatePayloadSize(payload)
        let frames = try pcmFrameCount(payload)
        guard let browserFormat = browserPCM16Format,
              let buffer = AVAudioPCMBuffer(pcmFormat: browserFormat, frameCapacity: AVAudioFrameCount(frames)) else {
            return try decode(payload)
        }
        buffer.frameLength = AVAudioFrameCount(frames)
        // Check the actual AVFoundation layout before using a contiguous sample view.
        // Fall back to the previous Float32 path if that layout is unavailable.
        guard buffer.format.commonFormat == .pcmFormatInt16,
              buffer.format.sampleRate == Double(format.sampleRate),
              buffer.format.channelCount == AVAudioChannelCount(format.channels),
              buffer.format.isInterleaved || format.channels == 1,
              buffer.stride == format.channels,
              let planes = buffer.int16ChannelData else { return try decode(payload) }
        let samples = UnsafeMutableBufferPointer(start: planes[0], count: frames * format.channels)
        guard BrowserPCM16Payload.copyBigEndian(payload, into: samples) else {
            throw ProtocolError.malformed(CWL("PCM 帧大小"))
        }
        return buffer
    }

    private func validatePayloadSize(_ payload: Data) throws {
        guard !payload.isEmpty, payload.count <= 65507 else { throw ProtocolError.malformed(CWL("音频载荷大小")) }
    }

    private func pcmFrameCount(_ payload: Data) throws -> Int {
        let frameBytes = format.channels * 2
        guard payload.count % frameBytes == 0 else { throw ProtocolError.malformed(CWL("PCM 帧大小")) }
        let frames = payload.count / frameBytes
        guard frames <= format.sampleRate / 4 else { throw ProtocolError.malformed(CWL("PCM 输出缓冲区")) }
        return frames
    }
}

/// Copies interleaved network-order signed PCM16 into an equally sized native
/// Int16 sample buffer. This is byte-order normalization, not a codec, resampler
/// or channel conversion. A mismatched destination is never written.
private enum BrowserPCM16Payload {
    static func copyBigEndian(_ payload: Data, into samples: UnsafeMutableBufferPointer<Int16>) -> Bool {
        guard !payload.isEmpty, payload.count % 2 == 0, payload.count / 2 == samples.count else { return false }
        payload.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in samples.indices {
                let offset = index * 2
                samples[index] = Int16(bitPattern: UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1]))
            }
        }
        return true
    }
}

/// On-demand mono PCM/Opus capture for a negotiated voice uplink. All state is main-thread.
/// Music streams never request microphone permission or activate recording.
// Cancellation is shared between the main permission callback and the render queue.
private final class MicrophoneActivationTicket {
    private let lock = NSLock()
    private var pending = true
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard pending else { return false }
        pending = false; return true
    }
    func cancel() { lock.lock(); pending = false; cancelled = true; lock.unlock() }
}

private final class NativeMicrophone {
    private let captureTicket = MicrophoneActivationTicket()
    private let interruptionGate: MediaAudioInterruptionGate
    func cancelPendingActivation() { captureTicket.cancel() }
    private var engine: AVAudioEngine?
    private let packetizer: MicrophonePacketizer
    private let connection: MicrophoneDatagramTransport
    private let rate: Int
    private let format: ReceiverAudioFormat
    private var opusEncoder: NativeOpusEncoder?
    private let slots = DispatchSemaphore(value: 4)
    private var converter: AVAudioConverter?
    private var active = true
    private var installedTap = false
    private var permissionRequested = false
    private var pending = Data()
    private var externalStarted = false
    private var externalDuringLocalInterruption = false
    private var externalDeadline = DispatchTime.distantFuture
    private var transportStarted = false
    private var failures = 0
    var onPacketSubmitted: ((String) -> Void)?
    private var lastSubmittedSource: String?
    var preferBuiltInVoiceFallback = false
    var reportVoiceSubmission = false
    var carLifeVoiceRole: String?
    private var carLifePCMLevel = CarLifePCMLevelEvidence()
    private var carLifeUplinkEvidence = CarLifeVoiceEvidence()
    private var reportedExternalPCM = false
    private var reportedNonzeroPCM = false
    private var reportedEmptyOpus = false
    private var reportedNonzeroExternalSubmission = false
    private var externalAccepted = 0
    private var externalSubmitted = 0
    private var externalNonzeroSubmitted = 0
    #if os(iOS)
    // All preference ownership mutations run on the existing session render queue.
    private static var inputPreference: (owner: UUID, previousUID: String?, selectedUID: String)?
    private let inputPreferenceOwner = UUID()
    private var captureDeadline: DispatchTime?
    #endif
    var onLog: ((String) -> Void)?
    init(secret: SymmetricKey, connectionID: UInt64, address: String, port: UInt16, format: ReceiverAudioFormat, interruptionGate: MediaAudioInterruptionGate) {
        self.interruptionGate = interruptionGate
        self.rate = format.sampleRate; self.format = format
        packetizer = MicrophonePacketizer(secret: secret, connectionID: connectionID)
        connection = MicrophoneDatagramTransport(address: address, port: port)
    }
    func start() {
        guard active, !permissionRequested, interruptionGate.allowsActivation else { return }
        permissionRequested = true
        #if os(iOS)
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.active else { return }
                self.onLog?("Voice application record permission: granted=\(granted)")
                guard granted else { self.onLog?(CWL("麦克风权限被拒绝，语音输入不可用")); return }
                // Serialize activation with playback; permission alone does not authorize
                // a retired stream to change the session.
                self.prepareCaptureSession()
            }
        }
        #else
        onLog?(CWL("麦克风采集需要使用 iPhone/iPad 目标"))
        #endif
    }
    #if os(iOS)
    private func prepareCaptureSession() {
        let ticket = captureTicket
        ProjectionAudioSession.renderQueue.async { [weak self] in
            guard let self, self.interruptionGate.allowsActivation, ticket.claim() else { return }
            // A system-input voice stream owns the duplex route independently
            // of any playback stream. Do not let downlink retirement demote it.
            if self.preferBuiltInVoiceFallback { ProjectionAudioSession.beginSystemCapture(owner: self.inputPreferenceOwner) }
            do {
                _ = try ProjectionAudioSession.prepareProjectionPlayback(needsMicrophone: true, holdsBackgroundAudioSession: false)
                if self.preferBuiltInVoiceFallback, !ticket.isCancelled, self.interruptionGate.allowsActivation {
                    self.preferUsableSystemInput()
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.active, !ticket.isCancelled, self.interruptionGate.allowsActivation else { return }
                    if self.preferBuiltInVoiceFallback { self.captureDeadline = .now() + .seconds(3) }
                    self.beginCapture()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.active else { return }
                    let failure = error as NSError
                    self.onLog?("F04 microphone session preparation failed: domain=\(failure.domain) code=\(failure.code) \(failure.localizedDescription)")
                    self.stop()
                }
            }
        }
    }
    private func preferUsableSystemInput() {
        let session = AVAudioSession.sharedInstance()
        let owner = inputPreferenceOwner
        // If a replacement input stream has already acquired our preference, transfer
        // the lease so a delayed retirement cannot clear the new stream's choice.
        if let lease = Self.inputPreference, session.preferredInput?.uid == lease.selectedUID {
            Self.inputPreference = (owner, lease.previousUID, lease.selectedUID)
            return
        }
        guard session.currentRoute.inputs.isEmpty || session.currentRoute.inputs.allSatisfy({ $0.portType == .carAudio }),
              session.preferredInput == nil || session.preferredInput?.portType == .carAudio,
              let builtIn = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        let previous = session.preferredInput?.uid
        do {
            try session.setPreferredInput(builtIn)
            Self.inputPreference = (owner, previous, builtIn.uid)
        } catch { onLog?("Recovery31 microphone input preference unavailable: \(error.localizedDescription)") }
    }

    private func releaseInputPreference() {
        let owner = inputPreferenceOwner
        ProjectionAudioSession.renderQueue.async {
            guard let lease = Self.inputPreference, lease.owner == owner else { return }
            Self.inputPreference = nil
            let session = AVAudioSession.sharedInstance()
            guard session.preferredInput?.uid == lease.selectedUID else { return }
            let previous = session.availableInputs?.first { $0.uid == lease.previousUID }
            try? session.setPreferredInput(previous)
        }
    }

    private func waitForUsableCapture() -> Bool {
        guard let deadline = captureDeadline else { return false }
        guard active, !captureTicket.isCancelled, interruptionGate.allowsActivation else { return false }
        guard DispatchTime.now() < deadline else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
            guard let self, self.active, !self.captureTicket.isCancelled, self.interruptionGate.allowsActivation else { return }
            // The real input can appear after activation/route notification. Retry only
            // within the negotiated stream's bounded activation window.
            ProjectionAudioSession.renderQueue.async { [weak self] in
                guard let self, !self.captureTicket.isCancelled, self.interruptionGate.allowsActivation else { return }
                self.preferUsableSystemInput()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.active, !self.captureTicket.isCancelled, self.interruptionGate.allowsActivation else { return }
                    self.beginCapture()
                }
            }
        }
        return true
    }
    #endif
    @discardableResult
    func startExternal(duringLocalInterruption: Bool = false) -> Bool {
        guard active, !externalStarted, !captureTicket.isCancelled,
              duringLocalInterruption || interruptionGate.allowsActivation else { return false }
        do {
            if format.isOpus { opusEncoder = try NativeOpusEncoder(rate: rate) }
            startTransport()
            externalDuringLocalInterruption = duringLocalInterruption
            externalStarted = true
            return true
        } catch {
            if !duringLocalInterruption { stop() }
            return false
        }
    }

    func watchExternalInput(unavailable: @escaping () -> Void) {
        // Allow browser permission and vehicle negotiation before the first frame.
        externalDeadline = .now() + .seconds(15)
        checkExternalInput(unavailable: unavailable)
    }

    private func checkExternalInput(unavailable: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: min(externalDeadline, .now() + .seconds(1))) { [weak self] in
            guard let self, self.active, self.externalStarted, !self.captureTicket.isCancelled else { return }
            if DispatchTime.now() >= self.externalDeadline {
                self.disableExternal()
                unavailable()
            } else {
                self.checkExternalInput(unavailable: unavailable)
            }
        }
    }

    func disableExternal() {
        externalStarted = false
        externalDuringLocalInterruption = false
        opusEncoder = nil
    }

    func receiveExternal(_ bytes: Data) {
        let frames = rate / 50
        let now = DispatchTime.now()
        guard now < externalDeadline, externalStarted, active, !captureTicket.isCancelled,
              externalDuringLocalInterruption || interruptionGate.allowsActivation,
              bytes.count == frames * 2 else { return }
        externalDeadline = now + .seconds(2)
        var nonZero = 0
        if reportVoiceSubmission {
            externalAccepted += 1
            nonZero = bytes.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: UInt8.self)
                return stride(from: 0, to: samples.count, by: 2).reduce(0) {
                    $0 + ((samples[$1] != 0 || samples[$1 + 1] != 0) ? 1 : 0)
                }
            }
            if !reportedExternalPCM || (!reportedNonzeroPCM && nonZero > 0) {
                onLog?("Voice uplink PCM accepted: rate=\(rate) frames=\(frames) nonzero=\(nonZero) codec=\(format.name)")
                reportedExternalPCM = true
                reportedNonzeroPCM = nonZero > 0
            }
        }
        if let role = carLifeVoiceRole, let report = carLifePCMLevel.observe(bytes) {
            onLog?("CarLife voice evidence role=\(role) external PCM after rate adaptation rate=\(rate) \(report)")
        }
        var bigEndian = Data(capacity: bytes.count)
        var index = bytes.startIndex
        while index < bytes.endIndex {
            bigEndian.append(bytes[index + 1])
            bigEndian.append(bytes[index])
            index += 2
        }
        do { try sendPCM(bigEndian, frames: frames, source: "external", externalNonzero: nonZero > 0) }
        catch {
            failures += 1
            if failures <= 3 { onLog?("Vehicle microphone packet could not be sent") }
        }
    }

    private func sendPCM(_ pcm: Data, frames: Int, source: String, externalNonzero: Bool = false) throws {
        let payload: Data
        if let opusEncoder {
            guard let encoded = try opusEncoder.encode(pcm) else {
                if reportVoiceSubmission && !reportedEmptyOpus {
                    reportedEmptyOpus = true
                    onLog?("Voice uplink: Opus converter returned no packet, rate=\(rate)")
                }
                return
            }
            payload = encoded
        } else { payload = pcm }
        let wire = try packetizer.seal(payload, frames: UInt32(frames))
        connection.send(wire, onError: { [weak self] in self?.stop() })
        if let role = carLifeVoiceRole, source == "external", wire.count >= 12,
           let report = carLifeUplinkEvidence.observe(timestamp: wire.be32(4), frames: frames,
               opusTOC: opusEncoder == nil ? nil : payload.first) {
            onLog?("CarLife voice evidence role=\(role) uplink local-submission rate=\(rate) \(report)")
        }
        // Local submission only; no delivery claim and no retention of microphone content.
        if reportVoiceSubmission && source == "external" {
            externalSubmitted += 1
            if externalNonzero {
                externalNonzeroSubmitted += 1
                if !reportedNonzeroExternalSubmission {
                    reportedNonzeroExternalSubmission = true
                    onLog?("Voice uplink first nonzero-input packet submitted: rate=\(rate) frames=\(frames) codec=\(format.name) payloadBytes=\(payload.count) (local submission only; codec may have delay)")
                }
            }
            if externalSubmitted.isMultiple(of: 50) {
                onLog?("Voice uplink external aggregate: accepted=\(externalAccepted) submitted=\(externalSubmitted) nonzeroInputSubmitted=\(externalNonzeroSubmitted) rate=\(rate)")
            }
        }
        if lastSubmittedSource != source {
            lastSubmittedSource = source
            if let onPacketSubmitted { onPacketSubmitted(source) }
            if reportVoiceSubmission || preferBuiltInVoiceFallback { onLog?("Voice uplink first packet submitted: source=\(source) rate=\(rate) frames=\(frames) codec=\(format.name) payloadBytes=\(payload.count) (local submission only)") }
        }
    }

    private func startTransport() {
        guard !transportStarted else { return }
        connection.start(queue: .main)
        transportStarted = true
    }

    private func beginCapture() {
        #if os(iOS)
        if preferBuiltInVoiceFallback {
            let session = AVAudioSession.sharedInstance()
            let inputs = session.currentRoute.inputs
            guard session.inputNumberOfChannels > 0, inputs.contains(where: { $0.portType != .carAudio }) else {
                if waitForUsableCapture() { return }
                onLog?("Recovery31 microphone: no usable non-virtual input route; capture not started")
                stop(); return
            }
        }
        #endif
        do {
            if format.isOpus { opusEncoder = try NativeOpusEncoder(rate: rate) }
            let engine = AVAudioEngine()
            let input = engine.inputNode.outputFormat(forBus: 0)
            if input.sampleRate <= 0 || input.channelCount == 0 {
                #if os(iOS)
                if waitForUsableCapture() { return }
                #endif
                throw ProtocolError.malformed(CWL("麦克风格式"))
            }
            guard let output = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
                  let converter = AVAudioConverter(from: input, to: output) else { throw ProtocolError.malformed(CWL("麦克风格式")) }
            // Only tune sample-rate conversion when the capture hardware and
            // negotiated voice rate differ. Keep one converter per capture so
            // its filter state survives successive input buffers.
            if input.sampleRate != output.sampleRate {
                converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            }
            self.converter = converter
            self.engine = engine
            startTransport()
            let slots = self.slots
            engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: input) { [weak self] buffer, _ in
                guard slots.wait(timeout: .now()) == .success else { return }
                guard let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { slots.signal(); return }
                copy.frameLength = buffer.frameLength
                let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
                let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
                for index in 0..<source.count {
                    if let src = source[index].mData, let dst = target[index].mData {
                        dst.copyMemory(from: src, byteCount: Int(source[index].mDataByteSize))
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    defer { slots.signal() }
                    guard let self, self.active, self.interruptionGate.allowsActivation, !self.captureTicket.isCancelled else { return }
                    self.send(copy)
                }
            }
            installedTap = true
            try engine.start()
            #if os(iOS)
            if preferBuiltInVoiceFallback {
                let session = AVAudioSession.sharedInstance()
                onLog?("Recovery31 microphone capture route: inputs=\(session.currentRoute.inputs.map { $0.portType.rawValue }) outputs=\(session.currentRoute.outputs.map { $0.portType.rawValue }) rate=\(input.sampleRate) channels=\(input.channelCount)")
            }
            #endif
            onLog?(CWL("{1} 麦克风已启动：{2} Hz 单声道", [String(describing: format.name), String(describing: rate)]))
        } catch { onLog?(CWL("无法启动麦克风：{1}", [String(describing: error.localizedDescription)])); stop() }
    }
    private func send(_ input: AVAudioPCMBuffer) {
        guard let converter else { return }
        // A hardware route change can invalidate the capture converter's input format.
        // Never feed mismatched buffers into AVAudioConverter or send stale partial PCM.
        guard input.format.isEqual(converter.inputFormat) else {
            onLog?("F04 microphone input format changed; retiring capture for renegotiation")
            stop()
            return
        }
        do {
            let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * Double(rate) / input.format.sampleRate)) + 32
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return }
            var supplied = false, error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                if supplied { state.pointee = .noDataNow; return nil }
                supplied = true; state.pointee = .haveData; return input
            }
            if status == .error { throw error ?? NSError(domain: "TDSMicrophone", code: 1) }
            guard let samples = output.floatChannelData?[0] else { return }
            for index in 0..<Int(output.frameLength) {
                let scaled = samples[index].isFinite ? max(-32768, min(32767, samples[index] * 32768)) : 0
                let sample = UInt16(bitPattern: Int16(scaled))
                pending.append(UInt8(truncatingIfNeeded: sample >> 8)); pending.append(UInt8(truncatingIfNeeded: sample))
            }
            let frames = rate / 50, bytes = frames * 2
            while pending.count >= bytes {
                let pcm = Data(pending.prefix(bytes))
                pending.removeFirst(bytes)
                try sendPCM(pcm, frames: frames, source: "system")
            }
        } catch {
            failures += 1
            if failures <= 3 { onLog?(CWL("麦克风转换失败：{1}", [String(describing: error.localizedDescription)])) }
        }
    }
    func stop() {
        captureTicket.cancel()
        guard active else { return }; active = false
        if installedTap { engine?.inputNode.removeTap(onBus: 0); installedTap = false }
        engine?.stop(); engine = nil
        connection.stop(); converter = nil; pending.removeAll()
        #if os(iOS)
        if preferBuiltInVoiceFallback {
            releaseInputPreference()
            let owner = inputPreferenceOwner
            ProjectionAudioSession.renderQueue.async { ProjectionAudioSession.endSystemCapture(owner: owner) }
        }
        #endif
    }
}

/// One 20-ms mono voice packet. Uses Apple's codec, with no Ogg/container header.
final class NativeOpusEncoder {
    private let converter: AVAudioConverter
    private let pcm: AVAudioFormat
    private let compressed: AVAudioFormat
    private let frames: Int
    init(rate: Int) throws {
        frames = rate / 50
        pcm = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        var description = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatOpus,
            mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: UInt32(frames), mBytesPerFrame: 0,
            mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        guard let format = AVAudioFormat(streamDescription: &description),
              let codec = AVAudioConverter(from: pcm, to: format) else { throw ProtocolError.malformed(CWL("Opus 编码器不可用")) }
        compressed = format; converter = codec
        converter.primeMethod = .none
        converter.bitRate = rate == 48000 ? 64000 : 32000
    }
    func encode(_ bigEndianPCM: Data) throws -> Data? {
        guard bigEndianPCM.count == frames * 2,
              let input = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(frames)) else {
            throw ProtocolError.malformed(CWL("Opus 麦克风帧大小"))
        }
        input.frameLength = AVAudioFrameCount(frames)
        bigEndianPCM.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in 0..<frames {
                input.floatChannelData![0][index] = Float(Int16(bitPattern: UInt16(bytes[index * 2]) << 8 | UInt16(bytes[index * 2 + 1]))) / 32768
            }
        }
        let packet = AVAudioCompressedBuffer(format: compressed, packetCapacity: 1, maximumPacketSize: 4096)
        var supplied = false, error: NSError?
        let status = converter.convert(to: packet, error: &error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        if status == .error { throw error ?? NSError(domain: "TDSOpus", code: 1) }
        guard packet.packetCount > 0, packet.byteLength > 0 else { return nil }
        return Data(bytes: packet.data, count: Int(packet.byteLength))
    }
}

// SPDX-FileCopyrightText: 2026 OpenXPlay.org
// SPDX-License-Identifier: AGPL-3.0-only
// Swift port of OpenXPlay-Stream kotlin/carlife (CarlifeFraming, Proto, CarlifeCrypto, CarlifeInput,
// CarlifeSession, CarlifeOutput, ReceiverProfile). Experimental; see THIRD_PARTY_NOTICES.txt.
import Foundation
import AVFoundation
import CoreMedia
import Network
import CryptoKit
import CommonCrypto
import Security
import Darwin
import DerPlayIntegrationContracts

/// Sends the CarPlay picture to a head unit's CarLife app and takes its touches and keys back.
///
/// The existing CarLife relay role listens on seven TCP ports (one per CarLife
/// channel), announces itself with a one-byte UDP datagram to port 7999, and the head unit
/// connects in. Video is H.264 Annex-B on channel 2. When enabled, decoded media and
/// navigation audio are sent on their separate CarLife channels.
final class CarLifeOutput {
    static let ports: [UInt16] = [7240, 8240, 9240, 9241, 9242, 9340, 9440]
    static let discoveryPort: UInt16 = 7999

    private let queue = DispatchQueue(label: "DerPlay.carlife", qos: .userInitiated)
    private var listeners: [NWListener] = []
    private var session: Session?
    private var generation = UUID()
    private var running = false
    private var targetAddress: String?
    private var videoWidth = 1280, videoHeight = 720, maxFPS = 30
    private var parameters = VideoParameterSets(codec: .h264)
    private var warnedCodec = false
    private var discoverySocket: Int32 = -1
    private var querySocket: Int32 = -1
    private var queryReplies = 0
    private var discoveryErrorLogged = false
    private var discoveryInterfaceLogged = false
    private var discoverySendReportLogged = false
    private var timer: DispatchSourceTimer?
    private let mediaQueue = CarLifePCMQueue<QueuedAudio>(limit: 750_000_000)
    private let navigationQueue = CarLifePCMQueue<QueuedAudio>(limit: 450_000_000)
    private let voiceQueueSlots = DispatchSemaphore(value: 4)
    private let audioDiagnostics = CarLifeAudioDiagnostics()
    private let videoDiagnostics = ProjectionVideoDiagnostics()

    func readOutputPicture(_ completion: @escaping (OutputPictureSnapshot?) -> Void) {
        queue.async { [weak self] in
            guard let session = self?.session, session.active else { completion(nil); return }
            // snapshot() includes an empty session marker before the first successful frame,
            // and retains the last confirmed format/FPS during temporary output pauses.
            completion(session.outputPictures.snapshot())
        }
    }
    private let videoIngressLock = NSLock()
    private var videoIngress: [QueuedVideo] = []
    private var videoIngressBytes = 0
    private var videoWorker: UUID?
    private var videoIngressDropped = false
    private let readinessLock = NSLock()
    private var readinessRun: UUID?
    private var negotiationSessionID: UUID?
    private var negotiationAACCapability: Bool?
    private var negotiationVoiceInputUnavailable: Bool?
    private var negotiationBluetoothAudio: Bool?

    // Owner queue publishes/retires IDs; main-thread delivery only reads the lock.
    private func setNegotiationSession(_ id: UUID?) {
        readinessLock.lock(); defer { readinessLock.unlock() }
        if negotiationSessionID != id { negotiationAACCapability = nil; negotiationVoiceInputUnavailable = nil; negotiationBluetoothAudio = nil }
        negotiationSessionID = id
    }

    private func recordAACCapability(_ value: Bool?, sessionID: UUID) {
        readinessLock.lock(); defer { readinessLock.unlock() }
        guard negotiationSessionID == sessionID else { return }
        negotiationAACCapability = value
    }

    private func recordVoiceInputUnavailable(_ value: Bool?, bluetoothAudio: Bool?, sessionID: UUID) {
        readinessLock.lock(); defer { readinessLock.unlock() }
        guard negotiationSessionID == sessionID else { return }
        negotiationVoiceInputUnavailable = value
        negotiationBluetoothAudio = bluetoothAudio
    }

    /// Read only evidence from the current run/session; retirement clears it.
    func currentAACCapability(run: UUID) -> Bool? {
        readinessLock.lock(); defer { readinessLock.unlock() }
        guard readinessRun == run, negotiationSessionID != nil else { return nil }
        return negotiationAACCapability
    }

    func currentVoiceInputReport(run: UUID) -> Bool? {
        readinessLock.lock(); defer { readinessLock.unlock() }
        guard readinessRun == run, negotiationSessionID != nil else { return nil }
        return negotiationVoiceInputUnavailable
    }

    // A positive Bluetooth selection is an explicit non-TCP route preference,
    // not proof of missing speakers. Unknown transport does not negate a mic report.
    func currentSystemAudioReport(run: UUID) -> Bool? {
        readinessLock.lock(); defer { readinessLock.unlock() }
        guard readinessRun == run, negotiationSessionID != nil else { return nil }
        return CarLifeCodecEvidence.systemAudioReport(micUnavailable: negotiationVoiceInputUnavailable, bluetoothAudio: negotiationBluetoothAudio)
    }

    func currentVoiceInputUnavailable(run: UUID) -> Bool {
        currentVoiceInputReport(run: run) == true
    }

    private func isNegotiationSessionCurrent(_ id: UUID) -> Bool {
        readinessLock.lock(); defer { readinessLock.unlock() }
        return negotiationSessionID == id
    }
    private var projectionReady = false
    private var readyMediaLinkID: UUID?
    private var readyNavigationLinkID: UUID?
    private var readyVoiceSessionID: UUID?
    private var peerAllowsCarMic = true
    private var readyCallSessionID: UUID?

    /// Owner queue snapshot; these are local queued format declarations, not peer hardware reports.
    func readAudioChannels(run: UUID, completion: @escaping ([Int: Int]) -> Void) {
        queue.async { [weak self] in
            guard let self, self.running, self.readinessRun == run else { completion([:]); return }
            completion(self.session?.declaredAudioChannels ?? [:])
        }
    }

    func currentProjectionReady(run: UUID) -> Bool {
        readinessLock.lock(); defer { readinessLock.unlock() }
        return readinessRun == run && projectionReady
    }
    private func refreshProjectionReadiness() {
        let ready = session?.projectionReady == true
        let programAudioReady = session?.programAudioReady == true
        readinessLock.lock()
        let changed = projectionReady != ready
        let oldMediaLink = readyMediaLinkID
        let oldNavigationLink = readyNavigationLinkID
        projectionReady = ready
        readyMediaLinkID = programAudioReady ? session?.audioLinkID(channel: 3) : nil
        readyNavigationLinkID = programAudioReady ? session?.audioLinkID(channel: 4) : nil
        readyVoiceSessionID = ready && session?.voiceReady == true ? session?.id : nil
        peerAllowsCarMic = session?.allowsCarMic ?? true
        readyCallSessionID = session?.callPlaybackReady == true ? session?.id : nil
        // Retire buffered PCM before producers can observe the replacement link.
        if oldMediaLink != readyMediaLinkID { clearAudio(mediaQueue, reason: "retired") }
        if oldNavigationLink != readyNavigationLinkID { clearAudio(navigationQueue, reason: "retired") }
        readinessLock.unlock()
        if changed { callbacks.onProjectionReadiness?() }
    }

    // A callback bundle belongs to one output run. Install it on the owner
    // queue only after the previous run's release callbacks have completed.
    struct Callbacks {
        var onLog: ((String) -> Void)? = nil
        var onState: ((String) -> Void)? = nil
        var onTouches: (([TouchPoint]) -> Void)? = nil
        var onControl: ((CarPlayControl) -> Void)? = nil
        var onKeyframeRequest: ((String) -> Void)? = nil
        var onH264Request: ((Bool, @escaping () -> Bool) -> Void)? = nil
        var onVideoNegotiation: ((ProjectionVideoFormat, ProjectionVideoFormat, @escaping () -> Bool) -> Void)? = nil
        var onProjectionReadiness: (() -> Void)? = nil
        var onTimedTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)? = nil
        var prepareInitialVideo: ((ProjectionVideoFormat) -> ProjectionVideoFormat)? = nil
        var onInitialVideoCommitted: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)? = nil
    }
    private var callbacks = Callbacks()

    func start(targetAddress: String?, width: Int, height: Int, fps: Int, readinessRun: UUID? = nil, callbacks: Callbacks = .init()) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            self.callbacks = callbacks
            self.readinessLock.lock(); self.readinessRun = readinessRun; self.readinessLock.unlock()
            self.running = true
            self.targetAddress = targetAddress.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
            self.videoWidth = width; self.videoHeight = height; self.maxFPS = max(1, min(60, fps))
            let run = self.generation
            self.listenForDiscoveryQueries()
            for (index, port) in Self.ports.enumerated() { self.listen(port: port, channel: index + 1, run: run) }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 0.2, repeating: 1)
            var ticks = 0
            timer.setEventHandler { [weak self] in
                guard let self, self.generation == run else { return }
                self.receiveDiscoveryQueries()
                self.session?.tick()
                self.audioDiagnostics.report().forEach(self.log)
                if let report = self.videoDiagnostics.report(mode: "CarLife",
                    format: "H.264 passthrough \(self.videoWidth)x\(self.videoHeight) targetFPS=\(self.maxFPS)",
                    now: ProcessInfo.processInfo.systemUptime) { self.log(report) }
                self.checkSession()
                if ticks == 15, self.session == nil {
                    self.log("CarLife: no TCP callback after 15 s; UDP 8999 ready replies: \(self.queryReplies). Verify receiver CarLife mode and hotspot connection.")
                }
                // Announce every 2 s until a head unit has authenticated.
                if ticks % 2 == 0, self.session?.authenticated != true { self.discover() }
                ticks += 1
            }
            timer.resume(); self.timer = timer
            self.state(CWL("CarLife：正在等待车机连接（端口 {1}）", [String(describing: Self.ports[0])]))
        }
    }

    private struct QueuedVideo {
        let data: Data
        let codec: VideoCodec
        let receivedAt: DispatchTime
        let nalRanges: [Range<Int>]?
    }

    func append(_ accessUnit: Data, codec: VideoCodec, nalRanges: [Range<Int>]? = nil) {
        let frame = QueuedVideo(data: accessUnit, codec: codec, receivedAt: .now(), nalRanges: nalRanges)
        let worker = videoIngressLock.withLock { () -> UUID? in
            videoDiagnostics.ingress(bytes: accessUnit.count,
                                     at: Double(frame.receivedAt.uptimeNanoseconds) / 1_000_000_000)
            if videoIngress.count >= 4 || videoIngressBytes + accessUnit.count > 2 * 1024 * 1024 {
                videoDiagnostics.drop(.inputBacklog, count: videoIngress.count)
                videoIngressDropped = videoIngressDropped || !videoIngress.isEmpty
                videoIngress.removeAll(keepingCapacity: true)
                videoIngressBytes = 0
            }
            if accessUnit.count <= 8 * 1024 * 1024 {
                videoIngress.append(frame)
                videoIngressBytes += accessUnit.count
            } else {
                videoDiagnostics.drop(.invalidInput)
                videoIngressDropped = true
            }
            videoDiagnostics.backlog(frames: videoIngress.count, bytes: videoIngressBytes)
            guard videoWorker == nil else { return nil }
            let id = UUID()
            videoWorker = id
            return id
        }
        if let worker { scheduleVideo(worker) }
    }

    private func scheduleVideo(_ worker: UUID) {
        queue.async { [weak self] in
            guard let self else { return }
            let job = self.videoIngressLock.withLock { () -> (QueuedVideo, Bool)? in
                guard self.videoWorker == worker else { return nil }
                guard !self.videoIngress.isEmpty else {
                    self.videoWorker = nil
                    return nil
                }
                let frame = self.videoIngress.removeFirst()
                self.videoIngressBytes -= frame.data.count
                let dropped = self.videoIngressDropped
                self.videoIngressDropped = false
                return (frame, dropped)
            }
            guard let (frame, dropped) = job else { return }
            if dropped { self.session?.retireVideoIngressBacklog() }
            self.appendOnQueue(frame.data, codec: frame.codec, receivedAt: frame.receivedAt, nalRanges: frame.nalRanges)
            // Give socket input, audio and lifecycle a turn between pictures, but
            // do not enqueue a redundant empty worker after the last picture.
            // Retire under the same producer lock: a concurrent append either
            // leaves work for this token or atomically creates its replacement.
            let hasMore = self.videoIngressLock.withLock { () -> Bool in
                guard self.videoWorker == worker else { return false }
                guard !self.videoIngress.isEmpty else {
                    self.videoWorker = nil
                    return false
                }
                return true
            }
            if hasMore { self.scheduleVideo(worker) }
        }
    }

    // Owner queue only: retire the old worker and its dependency group at a
    // transport/session boundary. Keep native parameter caching and discovery.
    private func retireQueuedVideo() {
        videoIngressLock.withLock {
            if !videoIngress.isEmpty { videoDiagnostics.drop(.retiredFrame, count: videoIngress.count) }
            videoWorker = nil
            videoIngress.removeAll(keepingCapacity: true)
            videoIngressBytes = 0
            videoIngressDropped = false
        }
    }

    private struct QueuedAudio {
        let buffer: AVAudioPCMBuffer?
        var aac: Data? = nil
        var aacRate: Int = 0
        let stream: Int
        let run: UUID
        let linkID: UUID
        let offeredAt: UInt64
        let duration: UInt64
        let isCurrent: () -> Bool
        var setupLifetime: ReceiverAudioSetupLifetime? = nil
        var frames: Int { buffer.map { Int($0.frameLength) } ?? 1024 }
    }

    func appendAudio(_ buffer: AVAudioPCMBuffer, stream: Int, run: UUID,
                     setupLifetime: ReceiverAudioSetupLifetime? = nil, isCurrent: @escaping () -> Bool) {
        guard isCurrent(), (100...102).contains(stream) else { return }
        let frames = Int(buffer.frameLength)
        let rate = buffer.format.sampleRate
        guard (1...4096).contains(frames), BrowserPCM16.supportsRate(rate),
              (1...2).contains(buffer.format.channelCount) else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        audioDiagnostics.receive(frames, stream: stream, run: run, now: now)
        readinessLock.lock()
        let linkID = readinessRun == run ? (stream == 101 ? readyNavigationLinkID : readyMediaLinkID) : nil
        guard let linkID else {
            readinessLock.unlock()
            audioDiagnostics.drop("notReady", frames: frames, stream: stream, run: run)
            return
        }
        let lane = stream == 101 ? navigationQueue : mediaQueue
        let duration = UInt64(frames) * 1_000_000_000 / UInt64(rate)
        let packet = QueuedAudio(buffer: buffer, stream: stream, run: run, linkID: linkID,
                                 offeredAt: now, duration: duration, isCurrent: isCurrent, setupLifetime: setupLifetime)
        let admission = lane.offer(packet, duration: duration, admit: { setupLifetime?.isCurrent != false })
        readinessLock.unlock()
        switch admission {
        case .retired:
            audioDiagnostics.drop("retired", frames: frames, stream: stream, run: run)
        case .full:
            audioDiagnostics.drop("queueFull", frames: frames, stream: stream, run: run)
        case .queued:
            break
        case .start(let worker):
            if let deadline = lane.resumeDeadline(worker: worker, now: .now()) {
                scheduleAudio(lane, worker: worker, at: deadline)
            }
        }
    }

    /// ADTS is the existing Android CarLife receiver's AAC media framing.
    static func adts(_ bytes: Data, rate: Int) -> Data? {
        guard (1...8184).contains(bytes.count), rate == 44100 || rate == 48000 else { return nil }
        let size = bytes.count + 7, frequency = rate == 44100 ? 4 : 3
        return Data([0xff, 0xf1, UInt8(0x40 | frequency << 2), UInt8(0x80 | size >> 11),
                     UInt8(truncatingIfNeeded: size >> 3), UInt8((size & 7) << 5 | 0x1f), 0xfc]) + bytes
    }

    func appendAAC(_ bytes: Data, rate: Int, run: UUID,
                   setupLifetime: ReceiverAudioSetupLifetime? = nil, isCurrent: @escaping () -> Bool) -> Bool {
        // Validate without allocating a wire buffer on the producer queue.
        guard isCurrent(), (1...8184).contains(bytes.count), rate == 44100 || rate == 48000 else { return false }
        let now = DispatchTime.now().uptimeNanoseconds
        readinessLock.lock()
        guard readinessRun == run, negotiationAACCapability == true else {
            readinessLock.unlock(); return false
        }
        guard let linkID = readyMediaLinkID else {
            readinessLock.unlock()
            audioDiagnostics.drop("notReady", frames: 1024, stream: 102, run: run)
            return true
        }
        let duration = UInt64(1024) * 1_000_000_000 / UInt64(rate)
        let packet = QueuedAudio(buffer: nil, aac: bytes, aacRate: rate, stream: 102, run: run, linkID: linkID,
                                 offeredAt: now, duration: duration, isCurrent: isCurrent, setupLifetime: setupLifetime)
        let admission = mediaQueue.offer(packet, duration: duration, admit: { setupLifetime?.isCurrent != false })
        readinessLock.unlock()
        audioDiagnostics.receive(1024, stream: 102, run: run, now: now)
        switch admission {
        case .retired: audioDiagnostics.drop("retired", frames: 1024, stream: 102, run: run)
        case .full: audioDiagnostics.drop("queueFull", frames: 1024, stream: 102, run: run)
        case .queued: break
        case .start(let worker):
            if let deadline = mediaQueue.resumeDeadline(worker: worker, now: .now()) {
                scheduleAudio(mediaQueue, worker: worker, at: deadline)
            }
        }
        return true
    }

    private func scheduleAudio(_ lane: CarLifePCMQueue<QueuedAudio>, worker: UUID, at deadline: DispatchTime) {
        queue.asyncAfter(deadline: deadline) { [weak self, weak lane] in
            guard let self, let lane else { return }
            self.drainAudio(lane, worker: worker)
        }
    }

    private func drainAudio(_ lane: CarLifePCMQueue<QueuedAudio>, worker: UUID) {
        // Work on one packet per turn so media bursts yield to control and video.
        guard let (packet, scheduledDeadline) = lane.headWithDeadline(worker: worker) else { return }
        let now = DispatchTime.now()
        let wait = now.uptimeNanoseconds - packet.offeredAt
        let reason: String?
        if let session, packet.isCurrent(),
           session.audioLinkID(channel: packet.stream == 101 ? 4 : 3) == packet.linkID {
            if wait <= lane.limit + 100_000_000 {
                let (frames, stream, run) = (packet.frames, packet.stream, packet.run)
                let onWrite: (Bool) -> Void = { [diagnostics = audioDiagnostics] success in
                    if success { diagnostics.written(frames, stream: stream, run: run) }
                    else { diagnostics.drop("writeError", frames: frames, stream: stream, run: run) }
                }
                if let buffer = packet.buffer {
                    reason = session.audio(buffer, stream: stream, queue: queue, onWrite: onWrite)
                } else if let aac = packet.aac, currentAACCapability(run: run) == true {
                    reason = session.audioAAC(aac, rate: packet.aacRate, onWrite: onWrite)
                } else { reason = "format" }
            } else { reason = "expired" }
        } else { reason = "retired" }
        if reason == "socketBacklog" {
            audioDiagnostics.backlog(stream: packet.stream, run: packet.run)
            // Wake on actual Network.framework send progress, or the existing
            // head expiry deadline. No periodic polling and no new media clock.
            let expiry = DispatchTime(uptimeNanoseconds: packet.offeredAt) + .nanoseconds(Int(lane.limit + 100_000_001))
            if session?.waitForAudioProgress(channel: packet.stream == 101 ? 4 : 3,
                                            linkID: packet.linkID, until: expiry, queue: queue,
                                            resume: { [weak self, weak lane] in
                guard let self, let lane else { return }
                self.scheduleAudio(lane, worker: worker, at: .now())
            }) == true { return }
            // A link with no outstanding writes cannot legitimately block here.
            // Retire this head rather than polling a missing/replaced socket.
        }
        guard lane.removeHead(worker: worker) else { return }
        // Distinguish time behind the current planned boundary from additional
        // delay. This is local scheduling evidence, not a receiver playback clock.
        let musicPCM = packet.stream == 102 && packet.buffer != nil
        let scheduledWait: UInt64? = musicPCM && reason == nil ? scheduledDeadline.map {
            min(wait, $0.uptimeNanoseconds > packet.offeredAt ? $0.uptimeNanoseconds - packet.offeredAt : 0)
        } : nil
        audioDiagnostics.queued(wait, stream: packet.stream, run: packet.run, scheduledWait: scheduledWait)
        if let reason {
            audioDiagnostics.drop(reason, frames: packet.frames, stream: packet.stream, run: packet.run)
            scheduleAudio(lane, worker: worker, at: now)
        } else {
            // All drained audio bursts can retire their worker without an empty
            // timer. Keep the existing sample boundary and pacing per format.
            let deadline = lane.nextWrite(worker: worker, after: now, duration: packet.duration,
                                          retireIfEmpty: true, preserveMusicClock: musicPCM)
            if let deadline { scheduleAudio(lane, worker: worker, at: deadline) }
        }
    }

    func callPlaybackSink(run: UUID, isCurrent: @escaping () -> Bool,
                          setupCurrent: @escaping () -> Bool = { true }) -> ((AVAudioPCMBuffer?, UInt64) -> Void)? {
        // CarPlay SETUP may arrive before CarLife channel 3 reaches ready. Keep the
        // sink and resolve the current channel for every packet instead of fixing
        // the call to the system route at SETUP time.
        guard isCurrent() else { return nil }
        let callID = UUID()
        let slots = voiceQueueSlots
        queue.async { [weak self] in
            guard let self, isCurrent() else { return }
            self.log("CarLife 通话下行已绑定延迟车机播放通道，等待 CarPlay 通话音频")
        }
        return { [weak self] buffer, _ in
            guard let self else { return }
            guard let buffer else {
                self.queue.async { [weak self] in
                    guard let self, isCurrent(),
                          let sessionID = self.currentCallSessionID(run: run),
                          let session = self.session, session.id == sessionID else { return }
                    session.endCallPlayback(callID)
                }
                return
            }
            guard isCurrent(), setupCurrent(), slots.wait(timeout: .now()) == .success else { return }
            let offeredAt = DispatchTime.now().uptimeNanoseconds
            self.queue.async { [weak self] in
                defer { slots.signal() }
                guard let self, isCurrent(), setupCurrent(),
                      let sessionID = self.currentCallSessionID(run: run),
                      let session = self.session, session.id == sessionID,
                      DispatchTime.now().uptimeNanoseconds - offeredAt <= 250_000_000 else { return }
                if !session.hasCallPlayback { self.clearAudio(self.mediaQueue, reason: "callOwnsPlayback") }
                _ = session.audio(buffer, stream: 100, queue: self.queue, callID: callID) { [weak session] sent in
                    if sent { session?.noteCallPlaybackWrite(callID) }
                }
            }
        }
    }

    private func currentCallSessionID(run: UUID) -> UUID? {
        readinessLock.lock(); defer { readinessLock.unlock() }
        guard readinessRun == run else { return nil }
        return readyCallSessionID
    }

    func callMicrophoneSource(run: UUID, rate: Int, isCurrent: @escaping () -> Bool) -> ReceiverVehicleCallMic? {
        guard isCurrent() else { return nil }
        let owner = UUID()
        return { [weak self] sink, unavailable in
            self?.queue.async { [weak self] in
                guard isCurrent() else { return }
                guard let self, let sessionID = self.currentCallSessionID(run: run),
                      let session = self.session, session.id == sessionID else {
                    unavailable()
                    return
                }
                session.startVoiceMic(owner: owner, rate: rate, sink: { data in
                    if isCurrent() { sink(data) }
                }, on: self.queue, callUnavailable: { [weak session] reason in
                    session?.log?("通话上行车机麦克风不可用：\(reason)")
                    unavailable()
                }, onUnavailable: {})
            }
            return { [weak self] in
                self?.queue.async { [weak self] in
                    guard let self, let sessionID = self.currentCallSessionID(run: run),
                          let session = self.session, session.id == sessionID else { return }
                    session.stopVoice(owner: owner)
                }
            }
        }
    }

    // Independent from channel 5 playback readiness. Only the current authenticated
    // session can publish a negative input selection; unknown retains existing admission.
    func allowsVehicleMic(run: UUID) -> Bool {
        readinessLock.lock(); defer { readinessLock.unlock() }
        return readinessRun == run && peerAllowsCarMic
    }

    func voiceSessionID(run: UUID) -> UUID? {
        readinessLock.lock(); defer { readinessLock.unlock() }
        return readinessRun == run ? readyVoiceSessionID : nil
    }

    func requestVoiceMic(run: UUID, owner: UUID, rate: Int, sink: ((Data) -> Void)?,
                         unavailable: (() -> Void)?, isCurrent: @escaping () -> Bool) {
        let sessionID = voiceSessionID(run: run)
        queue.async { [weak self] in
            guard let self, isCurrent() || sink == nil else { return }
            guard let session = self.session else { if sink != nil { unavailable?() }; return }
            if let sink {
                guard session.id == sessionID else { unavailable?(); return }
                session.startVoiceMic(owner: owner, rate: rate, sink: { data in
                    if isCurrent() { sink(data) }
                }, on: self.queue) { [weak self] in
                    self?.refreshProjectionReadiness()
                    if isCurrent() { unavailable?() }
                }
            } else {
                session.stopVoiceMic(owner: owner)
            }
        }
    }

    func forwardVoice(_ buffer: AVAudioPCMBuffer?, sessionID: UUID, owner: UUID,
                      scopeSession: Bool = false, isCurrent: @escaping () -> Bool) {
        guard let buffer else {
            queue.async { [weak self] in
                guard let session = self?.session, !scopeSession || session.id == sessionID else { return }
                session.stopVoice(owner: owner)
            }
            return
        }
        guard isCurrent(), voiceQueueSlots.wait(timeout: .now()) == .success else { return }
        let slots = voiceQueueSlots
        let offeredAt = DispatchTime.now().uptimeNanoseconds
        queue.async { [weak self] in
            defer { slots.signal() }
            guard let session = self?.session, session.id == sessionID, isCurrent(),
                  DispatchTime.now().uptimeNanoseconds - offeredAt <= 250_000_000,
                  let pcm = VehiclePCM16(buffer) else { return }
            session.playVoice(pcm, owner: owner)
        }
    }

    func stop() { queue.async { [weak self] in self?.stopOnQueue() } }

    // MARK: Listeners

    private func listen(port: UInt16, channel: Int, run: UUID) {
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true; tcp.enableKeepalive = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        guard let endpointPort = NWEndpoint.Port(rawValue: port),
              let listener = try? NWListener(using: parameters, on: endpointPort) else {
            log(CWL("CarLife 端口 {1} 无法监听", [String(describing: port)])); return
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, self.generation == run else { return }
            if case .failed(let error) = state { self.log(CWL("CarLife 端口 {1} 监听失败：{2}", [String(describing: port), String(describing: error.localizedDescription)])) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, self.generation == run else { connection.cancel(); return }
            self.accept(connection, channel: channel)
        }
        listener.start(queue: queue)
        listeners.append(listener)
    }

    private func accept(_ connection: NWConnection, channel: Int) {
        let peer: String
        if case .hostPort(let host, _) = connection.endpoint { peer = "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)" }
        else { peer = CWL("车机") }
        if let existing = session, existing.peer != peer {
            // One head unit at a time.
            connection.cancel(); return
        }
        log("CarLife TCP channel \(channel) connected from \(peer)")
        let link = Link(connection: connection, channel: channel)
        if session == nil || (channel == 1 && session?.ownsChannel(1) == true) {
            // A new control socket always starts a new authenticated lifetime.
            setNegotiationSession(nil)
            session?.close(reason: CWL("控制连接被替换"))
            retireQueuedVideo()
            parameters = VideoParameterSets(codec: .h264)
            session = makeSession(peer: peer)
            setNegotiationSession(session?.id)
        }
        guard let session else { connection.cancel(); return }
        session.attach(link)
        refreshProjectionReadiness()
        connection.stateUpdateHandler = { [weak self, weak session, weak link] state in
            guard let self, let session, let link else { return }
            switch state {
            case .ready:
                guard self.session === session, session.owns(link) else { return }
                session.linkReady(link)
                self.refreshProjectionReadiness()
                if link.channel == 5 { self.log("CarLife VR: channel 9242 connected; recording requires a negotiated voice input") }
                self.receive(link, session: session)
            case .failed(let error): self.ended(session, link: link, reason: error.localizedDescription)
            case .cancelled: self.ended(session, link: link, reason: CWL("连接已断开"))
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func makeSession(peer: String) -> Session {
        let session = Session(peer: peer, width: videoWidth, height: videoHeight, maxFPS: maxFPS)
        session.videoDiagnostics = videoDiagnostics
        session.log = { [weak self] in self?.log("CarLife \($0)") }
        session.onState = { [weak self] in self?.state($0) }
        session.onTouches = { [weak self] points, capture in
            guard let self else { return }
            if let callback = self.callbacks.onTimedTouches { callback(points, capture) }
            else { self.callbacks.onTouches?(points) }
        }
        session.onH264Request = { [weak self, weak session] in
            guard let self, let session, self.session === session, session.active else { return }
            let id = session.id
            self.callbacks.onH264Request?(true, { [weak self] in self?.isNegotiationSessionCurrent(id) == true })
        }
        session.onAACCapability = { [weak self, weak session] value in
            guard let self, let session, self.session === session, session.active else { return }
            let id = session.id
            self.recordAACCapability(value, sessionID: id)
            self.recordVoiceInputUnavailable(session.reportedVoiceInputUnavailable, bluetoothAudio: session.reportedBluetoothAudio, sessionID: id)
        }
        session.prepareInitialVideo = { [weak self, weak session] requested in
            guard let self, let session, self.session === session, session.active else { return nil }
            return self.callbacks.prepareInitialVideo?(requested)
        }
        session.onInitialVideoCommitted = { [weak self, weak session] requested, selected in
            guard let self, let session, self.session === session, session.active else { return }
            self.videoWidth = selected.width; self.videoHeight = selected.height; self.maxFPS = selected.fps
            let committed = self.callbacks.onInitialVideoCommitted
            self.callbacks.prepareInitialVideo = nil; self.callbacks.onInitialVideoCommitted = nil
            committed?(requested, selected)
        }
        session.onVideoNegotiation = { [weak self, weak session] requested, selected in
            guard let self, let session, self.session === session, session.active else { return }
            let id = session.id
            self.callbacks.onVideoNegotiation?(requested, selected, { [weak self] in
                self?.isNegotiationSessionCurrent(id) == true
            })
        }
        session.onControl = { [weak self] in self?.callbacks.onControl?($0) }
        session.onKeyframeRequest = { [weak self] in self?.callbacks.onKeyframeRequest?("CarLife：\($0)") }
        return session
    }

    private func receive(_ link: Link, session: Session) {
        link.connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self, weak session, weak link] data, _, complete, error in
            guard let self, let session, let link, self.session === session, session.owns(link) else { return }
            if let data { link.buffer.append(data) }
            do {
                while let message = try CarLifeFraming.take(from: &link.buffer, channel: link.channel) {
                    do { try session.receive(message) }
                    catch {
                        self.log("CarLife protocol failure: channel=\(message.channel) command=0x\(String(message.id, radix: 16)) authenticated=\(session.authenticated) error=\(error.localizedDescription)")
                        throw error
                    }
                    guard self.session === session else { return }
                    self.refreshProjectionReadiness()
                }
            } catch {
                self.setNegotiationSession(nil)
                session.close(reason: CWL("协议错误：{1}", [String(describing: error.localizedDescription)]))
                self.ended(session, link: link, reason: nil); return
            }
            if complete || error != nil {
                self.ended(session, link: link, reason: error?.localizedDescription ?? CWL("车机关闭了连接"))
                return
            }
            self.receive(link, session: session)
        }
    }

    private func ended(_ session: Session, link: Link, reason: String?) {
        guard self.session === session, session.owns(link) || !session.active else {
            link.connection.cancel()
            return
        }
        if session.detachAudioLink(link) {
            log("CarLife audio channel \(link.channel) disconnected: \(reason ?? CWL("连接已断开")); keeping control and video")
            refreshProjectionReadiness()
            return
        }
        if session.detachVideoLink(link) {
            retireQueuedVideo()
            log("CarLife video channel disconnected: \(reason ?? CWL("连接已断开")); keeping authenticated control")
            refreshProjectionReadiness()
            state(CWL("CarLife 视频通道暂不可用，保留车机控制会话"))
            return
        }
        link.connection.cancel()
        if let reason {
            log("CarLife channel \(link.channel) disconnected: \(reason)")
        }
        setNegotiationSession(nil)
        session.close(reason: reason ?? CWL("会话结束"))
        self.session = nil
        retireQueuedVideo()
        refreshProjectionReadiness()
        parameters = VideoParameterSets(codec: .h264)
        if running { state(CWL("CarLife：已断开，正在等待车机重新连接")) }
    }

    private func checkSession() {
        guard let session else { return }
        // An individual media socket can stall during a route change while
        // the authenticated control connection is still usable.
        let retiredChannels = session.retireStalledAuxiliaryChannels()
        for channel in retiredChannels {
            log("CarLife audio channel \(channel) stalled; keeping control and video")
        }
        // Detach has already removed ownership; the later cancelled callback
        // is ignored by ended(). Publish the retirement and clear old queues now.
        if !retiredChannels.isEmpty { refreshProjectionReadiness() }
        if let stalledVideo = session.stalledVideoLink {
            log("CarLife video write stalled: \(stalledVideo.stallEvidence)")
            ended(session, link: stalledVideo, reason: CWL("车机视频连接写入超时"))
            return
        }
        guard let failure = session.transportFailure() else {
            if session.needsVideoRediscovery(now: .now()) { discover(peer: session.peer) }
            return
        }
        setNegotiationSession(nil)
        session.close(reason: failure)
        self.session = nil
        retireQueuedVideo()
        refreshProjectionReadiness()
        parameters = VideoParameterSets(codec: .h264)
        state(CWL("CarLife：{1}，正在等待车机重新连接", [String(describing: failure)]))
    }

    // MARK: Video

    private func appendOnQueue(_ accessUnit: Data, codec: VideoCodec, receivedAt: DispatchTime, nalRanges: [Range<Int>]? = nil) {
        guard running else { return }
        let started = DispatchTime.now()
        videoDiagnostics.record(.queue, seconds: Double(started.uptimeNanoseconds - receivedAt.uptimeNanoseconds) / 1_000_000_000)
        guard codec == .h264 else {
            videoDiagnostics.drop(.unsupportedCodec)
            if !warnedCodec { warnedCodec = true; log(CWL("CarLife 只支持 H.264，当前 CarPlay 输出 {1}，已忽略画面", [String(describing: codec.displayName)])) }
            return
        }
        guard let ranges = try? AnnexB.unitRanges(in: accessUnit, reusing: nalRanges), !ranges.isEmpty else {
            videoDiagnostics.drop(.invalidInput)
            // A malformed access unit may contain a reference picture. Resume
            // only at a decoder entry point rather than forwarding dependent frames.
            session?.retireVideoIngressBacklog()
            return
        }
        let hadCompleteParameters = parameters.isComplete
        var picture: [Data] = []
        var keyframe = false
        var changed = false
        for range in ranges {
            let first = accessUnit[range.lowerBound]
            if codec.parameterSet(firstByte: first) != nil {
                // Stored SPS/PPS must not retain the full source AU.
                guard let unit = try? AnnexB.unit(range, in: accessUnit) else {
                    videoDiagnostics.drop(.invalidInput); session?.retireVideoIngressBacklog(); return
                }
                if parameters.absorb(unit) { changed = true }
                continue
            }
            if codec.isRandomAccess(firstByte: first) { keyframe = true }
            // Synchronous Session.video reads only the first byte/count and
            // appends the slice into its final packet. No standalone NAL copy.
            picture.append(accessUnit[range])
        }
        // A new configuration invalidates the old prediction chain, including
        // the parameter sets cached by legacy receivers. Drain old TCP writes
        // and resume with updated headers at a fresh IDR.
        if hadCompleteParameters, changed { session?.retireVideoIngressBacklog(reason: "parameterSetsChanged") }
        #if canImport(CoreMedia)
        if changed, parameters.isComplete {
            // Read SPS/PPS only on a configuration change; do not decode or resize.
            session?.observeVideoDimensions(parameters.h264PresentationDimensions())
        }
        #endif
        guard !picture.isEmpty else { return }
        guard let session, parameters.isComplete else { videoDiagnostics.drop(.waitingForReceiver); return }
        videoDiagnostics.record(.adaptation, seconds: Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000_000)
        session.video(picture: picture, keyframe: keyframe, parameterSets: parameters.ordered, receivedAt: receivedAt)
    }

    // MARK: Discovery

    /// One byte to UDP 7999 makes a listening head unit connect back. Broadcast needs the multicast
    /// entitlement on iOS, which a development build may lack, so the local subnet is also swept by
    /// unicast (at most 254 tiny datagrams every 2 s). Diagnostics record the route/error distribution
    /// without changing the existing discovery targets or retry cadence.
    private func discover(peer: String? = nil) {
        if discoverySocket < 0 {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { log("CarLife discovery UDP 7999 socket creation failed: errno=\(errno)"); return }
            var on: Int32 = 1
            let broadcastResult = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
            let broadcastError = broadcastResult == 0 ? 0 : errno
            let flags = fcntl(fd, F_GETFL, 0)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                let failure = errno; close(fd)
                log("CarLife discovery UDP 7999 nonblocking setup failed: errno=\(failure)")
                return
            }
            discoverySocket = fd
            if broadcastResult != 0 {
                log("CarLife discovery UDP 7999 SO_BROADCAST failed: errno=\(broadcastError); unicast sweep retained")
            }
            log("CarLife discovery UDP 7999 socket ready: fd=\(fd)")
        }
        let networks = (peer ?? targetAddress) == nil ? Self.localNetworks() : []
        var targets: [String] = []
        if let target = peer ?? targetAddress { targets = [target] }
        else {
            targets.append("255.255.255.255")
            for network in networks {
                targets.append(network.broadcast)
                targets.append(contentsOf: network.hosts)
            }
        }
        // Keep broadcast first and preserve subnet discovery order while deduplicating.
        var seenTargets = Set<String>()
        targets = targets.filter { seenTargets.insert($0).inserted }
        if !discoveryInterfaceLogged {
            discoveryInterfaceLogged = true
            let interfaces = networks.map { "\($0.interface)=\($0.address)/\($0.netmask) broadcast=\($0.broadcast) hosts=\($0.hosts.count)" }
            log("CarLife discovery route snapshot: target=\((peer ?? targetAddress) ?? "subnet sweep"); interfaces=\(interfaces.isEmpty ? "none enumerated" : interfaces.joined(separator: "; ")); destinations=\(targets.count)")
        }
        var successes = 0
        var failures = 0
        var errnoCounts: [Int32: Int] = [:]
        var failureSamples: [String] = []
        for target in targets {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); address.sin_family = sa_family_t(AF_INET)
            address.sin_port = Self.discoveryPort.bigEndian
            guard inet_pton(AF_INET, target, &address.sin_addr) == 1 else { continue }
            var byte: UInt8 = 1
            let sent = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(discoverySocket, &byte, 1, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if sent == 1 {
                successes += 1
            } else {
                failures += 1
                let code = sent < 0 ? errno : EIO
                errnoCounts[code, default: 0] += 1
                if failureSamples.count < 5 { failureSamples.append("\(target):\(code)") }
            }
        }
        if !discoverySendReportLogged || (failures > 0 && !discoveryErrorLogged) {
            discoverySendReportLogged = true
            if failures > 0 { discoveryErrorLogged = true }
            let errors = errnoCounts.keys.sorted().map { "\($0):\(errnoCounts[$0] ?? 0)" }.joined(separator: ",")
            log("CarLife discovery UDP 7999 send report: success=\(successes)/\(targets.count), failed=\(failures), errnoCounts={\(errors)}, samples=[\(failureSamples.joined(separator: ","))]; interfaces=\(networks.map { "\($0.interface):\($0.address)/\($0.netmask)" }.joined(separator: ";"))")
        }
    }

    // Some receivers query the phone on UDP 8999 instead of reacting to the 7999 beacon.
    // Kept on the session queue so restart/stop cannot race a receive on a reused descriptor.
    private func listenForDiscoveryQueries() {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { log("CarLife UDP 8999 socket failed: \(errno)"); return }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(8999).bigEndian
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            let failure = errno; close(fd)
            log("CarLife UDP 8999 listen failed: \(failure)"); return
        }
        querySocket = fd
        log("CarLife discovery: UDP 8999 listening; UDP 7999 beacon enabled")
    }

    private func receiveDiscoveryQueries() {
        guard querySocket >= 0 else { return }
        // Bound the work per tick even when another device floods this port.
        for _ in 0..<32 {
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            var bytes = [UInt8](repeating: 0, count: 2048)
            let count = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(querySocket, &bytes, bytes.count, 0, $0, &length)
                }
            }
            guard count >= 0 else { return }
            guard let host = inet_ntoa(address.sin_addr) else { continue }
            let peer = String(cString: host)
            let allowed = targetAddress.map { $0 == peer }
                ?? Self.localNetworks().contains { $0.hosts.contains(peer) }
            guard allowed else { continue }
            let text = String(decoding: bytes.prefix(count), as: UTF8.self)
            guard text.contains("carlifehost") else { continue }
            // Do not bounce ready responses between two phone-side implementations.
            if let json = try? JSONSerialization.jsonObject(with: Data(bytes.prefix(count))) as? [String: Any],
               json["status"] as? String == "ready" { continue }
            let reply = Data("{\"carlifehost\":\"carlife\",\"status\":\"ready\"}".utf8)
            let sent = reply.withUnsafeBytes { data in
                withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(querySocket, data.baseAddress, data.count, 0, $0, length)
                    }
                }
            }
            queryReplies += 1
            if queryReplies == 1 || queryReplies % 30 == 0 {
                log("CarLife discovery query from \(peer):\(UInt16(bigEndian: address.sin_port)); ready reply \(sent == reply.count ? "sent" : "failed")")
            }
        }
    }

    private struct LocalNetwork {
        let interface: String
        let address: String
        let netmask: String
        let broadcast: String
        let hosts: [String]
    }
    private static func localNetworks() -> [LocalNetwork] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result: [LocalNetwork] = []
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge"),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let mask = entry.pointee.ifa_netmask else { continue }
            let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            let netmask = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            // Sweep only /24 or smaller networks.
            guard netmask >= 0xFFFF_FF00, netmask != 0xFFFF_FFFF else { continue }
            let network = ip & netmask, broadcast = network | ~netmask
            func text(_ value: UInt32) -> String { "\(value >> 24).\((value >> 16) & 255).\((value >> 8) & 255).\(value & 255)" }
            let hosts = (network + 1 ..< broadcast).filter { $0 != ip }.map(text)
            result.append(LocalNetwork(interface: name, address: text(ip), netmask: text(netmask),
                                       broadcast: text(broadcast), hosts: hosts))
        }
        return result
    }

    // MARK: Lifecycle

    // Retirement is posted onto the output owner, never while the native token lock is held.
    func releaseRetiredAudio() {
        queue.async { [weak self] in
            guard let self else { return }
            for lane in [self.mediaQueue, self.navigationQueue] {
                let (removed, worker) = lane.pruneRetired { $0.setupLifetime?.isCurrent == false }
                for packet in removed {
                    self.audioDiagnostics.drop("retired", frames: packet.frames, stream: packet.stream, run: packet.run)
                }
                if let worker, let deadline = lane.resumeDeadline(worker: worker, now: .now()) {
                    self.scheduleAudio(lane, worker: worker, at: deadline)
                }
            }
        }
    }

    private func resetAudioQueues() {
        clearAudio(mediaQueue, reason: "retired")
        clearAudio(navigationQueue, reason: "retired")
    }

    private func clearAudio(_ lane: CarLifePCMQueue<QueuedAudio>, reason: String) {
        for packet in lane.clear() {
            audioDiagnostics.drop(reason, frames: packet.frames, stream: packet.stream, run: packet.run)
        }
    }

    private func stopOnQueue() {
        generation = UUID(); running = false
        timer?.cancel(); timer = nil
        let listenerCount = listeners.count
        listeners.forEach { $0.cancel() }; listeners.removeAll()
        if listenerCount > 0 { log("CarLife stop: requested cancellation of \(listenerCount) TCP listeners") }
        setNegotiationSession(nil)
        session?.close(reason: CWL("CarPlay 已停止")); session = nil
        readinessLock.lock()
        readinessRun = nil; projectionReady = false; peerAllowsCarMic = true; readyVoiceSessionID = nil
        readyMediaLinkID = nil; readyNavigationLinkID = nil
        readyCallSessionID = nil
        readinessLock.unlock()
        resetAudioQueues()
        videoIngressLock.withLock {
            videoWorker = nil
            videoIngress.removeAll()
            videoIngressBytes = 0
            videoIngressDropped = false
            videoDiagnostics.reset()
        }
        parameters = VideoParameterSets(codec: .h264); warnedCodec = false
        if discoverySocket >= 0 {
            let fd = discoverySocket, result = close(discoverySocket), failure = result == 0 ? 0 : errno
            discoverySocket = -1
            log("CarLife stop: UDP 7999 discovery socket closed fd=\(fd), result=\(result), errno=\(failure)")
        }
        discoveryErrorLogged = false
        discoveryInterfaceLogged = false
        discoverySendReportLogged = false
        if querySocket >= 0 {
            let fd = querySocket, result = close(querySocket), failure = result == 0 ? 0 : errno
            querySocket = -1
            log("CarLife stop: UDP 8999 query socket closed fd=\(fd), result=\(result), errno=\(failure)")
        }
        queryReplies = 0
        callbacks = Callbacks()
    }

    private func log(_ message: String) { callbacks.onLog?(message) }
    private func state(_ message: String) {
        callbacks.onLog?(message)
        let callback = callbacks.onState
        DispatchQueue.main.async { [weak self] in
            guard self != nil else { return }
            callback?(message)
        }
    }

    deinit {
        if discoverySocket >= 0 { close(discoverySocket) }
        if querySocket >= 0 { close(querySocket) }
    }
}

/// Producer admission is synchronized. The consumer removes packets and paces writes on the CarLife queue.
private final class CarLifePCMQueue<Packet> {
    enum Admission { case retired, full, queued, start(UUID) }

    let limit: UInt64
    private let lock = NSLock()
    private var entries: [(Packet, UInt64)] = []
    private var buffered: UInt64 = 0
    private var worker: UUID?
    private var nextDeadline: DispatchTime?

    init(limit: UInt64) { self.limit = limit }

    func offer(_ packet: Packet, duration: UInt64, admit: () -> Bool = { true }) -> Admission {
        lock.lock(); defer { lock.unlock() }
        guard admit() else { return .retired }
        guard duration > 0, entries.count < 96, duration <= limit - buffered else { return .full }
        entries.append((packet, duration))
        buffered += duration
        if worker != nil { return .queued }
        let token = UUID()
        worker = token
        return .start(token)
    }

    func head(worker token: UUID) -> Packet? { headWithDeadline(worker: token)?.0 }

    func headWithDeadline(worker token: UUID) -> (Packet, DispatchTime?)? {
        lock.lock(); defer { lock.unlock() }
        guard worker == token else { return nil }
        if let head = entries.first { return (head.0, nextDeadline) }
        worker = nil
        return nil
    }

    // No artificial startup/underrun lead. Respect only an already scheduled
    // sample-duration boundary; a retired worker must not schedule a new write.
    func resumeDeadline(worker token: UUID, now: DispatchTime) -> DispatchTime? {
        lock.lock(); defer { lock.unlock() }
        guard worker == token else { return nil }
        let deadline = max(now, nextDeadline ?? now)
        nextDeadline = deadline
        return deadline
    }

    func removeHead(worker token: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard worker == token, !entries.isEmpty else { return false }
        buffered -= entries.removeFirst().1
        return true
    }

    func nextWrite(worker token: UUID, after now: DispatchTime, duration: UInt64, retireIfEmpty: Bool = false, preserveMusicClock: Bool = false) -> DispatchTime? {
        lock.lock(); defer { lock.unlock() }
        guard worker == token else { return nil }
        // For music PCM, a late callback must not push every following sample boundary
        // forward by another half packet. Catch up at most one immediately due packet:
        // rebasing to now after a whole-packet stall prevents an unbounded send burst.
        // AAC/navigation retain their existing pacing policy.
        let minimum = preserveMusicClock ? now : now + .nanoseconds(Int(duration / 2))
        let deadline = max((nextDeadline ?? now) + .nanoseconds(Int(duration)), minimum)
        nextDeadline = deadline
        // Atomic with producer offer: either the existing worker sees a new
        // packet, or the producer obtains a new worker and resumes this clock.
        if retireIfEmpty && entries.isEmpty { worker = nil; return nil }
        return deadline
    }

    // Only the owner calls this. If the head is retired, invalidate its scheduled
    // worker and progress callbacks; preserve any live suffix and sample boundary.
    func pruneRetired(_ retired: (Packet) -> Bool) -> ([Packet], UUID?) {
        lock.lock(); defer { lock.unlock() }
        var replaceWorker = false
        var removed: [Packet] = []
        var removedDuration: UInt64 = 0
        var first = true
        entries.removeAll { entry in
            let isHead = first
            first = false
            guard retired(entry.0) else { return false }
            if isHead { replaceWorker = true }
            removed.append(entry.0)
            removedDuration += entry.1
            return true
        }
        buffered -= removedDuration
        guard replaceWorker else { return (removed, nil) }
        worker = entries.isEmpty ? nil : UUID()
        return (removed, worker)
    }

    func clear() -> [Packet] {
        lock.lock(); defer { lock.unlock() }
        let retired = entries.map { $0.0 }
        entries.removeAll(keepingCapacity: true)
        buffered = 0
        worker = nil
        nextDeadline = nil
        return retired
    }
}

/// Counts source frames and TCP completions separately. Each window belongs to one output run.
private final class CarLifeAudioDiagnostics {
    private struct Window {
        var started: UInt64
        var lastInput: UInt64 = 0
        var lastWrite: UInt64 = 0
        var maxInputGap: UInt64 = 0
        var maxWriteGap: UInt64 = 0
        var maxQueueWait: UInt64 = 0
        var totalQueueWait: UInt64 = 0
        var queueSamples: UInt64 = 0
        var queueWaitBuckets = Array(repeating: UInt64(0), count: 9)
        var socketBacklogRetries = 0
        var musicPCMScheduledSamples: UInt64 = 0
        var musicPCMTotalPlanned: UInt64 = 0
        var musicPCMTotalExtra: UInt64 = 0
        var musicPCMMaxExtra: UInt64 = 0
        var input = 0
        var written = 0
        var drops: [String: Int] = [:]
    }

    private static let waitBoundsMs: [UInt64] = [10, 25, 50, 100, 200, 400, 600, 850]

    private static func p95(_ window: Window) -> String {
        guard window.queueSamples > 0 else { return "n/a" }
        let rank = window.queueSamples - window.queueSamples / 20
        var cumulative: UInt64 = 0
        for (index, count) in window.queueWaitBuckets.enumerated() {
            cumulative += count
            if cumulative >= rank {
                return index < waitBoundsMs.count ? String(waitBoundsMs[index]) : ">850"
            }
        }
        return "n/a"
    }

    private let lock = NSLock()
    private var run: UUID?
    private var windows: [Int: Window] = [:]

    func receive(_ frames: Int, stream: Int, run: UUID, now: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if self.run != run { self.run = run; windows.removeAll() }
        var window = windows[stream] ?? Window(started: now)
        window.input += frames
        if window.lastInput != 0, now >= window.lastInput {
            window.maxInputGap = max(window.maxInputGap, now - window.lastInput)
        }
        window.lastInput = now
        windows[stream] = window
    }

    func report() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let now = DispatchTime.now().uptimeNanoseconds
        var messages: [String] = []
        for stream in windows.keys.sorted() {
            guard let window = windows[stream], now >= window.started,
                  now - window.started >= 2_000_000_000,
                  window.input > 0 || window.written > 0 || !window.drops.isEmpty else { continue }
            let drops = window.drops.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
            var scheduling = ""
            if window.musicPCMScheduledSamples > 0 {
                let count = window.musicPCMScheduledSamples
                scheduling = " musicPCMScheduleSamples=\(count) plannedWaitAvgMs=\(window.musicPCMTotalPlanned / count / 1_000_000) extraWaitAvgMs=\(window.musicPCMTotalExtra / count / 1_000_000) extraWaitMaxMs=\(window.musicPCMMaxExtra / 1_000_000)"
            }
            messages.append("CarLife PCM stream=\(stream) framesIn=\(window.input) tcpFrames=\(window.written) inputGapMaxMs=\(window.maxInputGap / 1_000_000) tcpGapMaxMs=\(window.maxWriteGap / 1_000_000) queueWaitMaxMs=\(window.maxQueueWait / 1_000_000) queueWaitAvgMs=\(window.totalQueueWait / max(1, window.queueSamples) / 1_000_000) queueSamples=\(window.queueSamples) queueWaitP95BucketMs=\(Self.p95(window)) socketBacklogRetries=\(window.socketBacklogRetries) dropFrames=[\(drops)]\(scheduling)")
            windows[stream] = Window(started: now, lastInput: window.lastInput, lastWrite: window.lastWrite)
        }
        return messages
    }

    func drop(_ reason: String, frames: Int, stream: Int, run: UUID) {
        lock.lock(); defer { lock.unlock() }
        guard self.run == run else { return }
        windows[stream]?.drops[reason, default: 0] += frames
    }

    func written(_ frames: Int, stream: Int, run: UUID) {
        lock.lock(); defer { lock.unlock() }
        guard self.run == run, var window = windows[stream] else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        if window.lastWrite != 0 {
            window.maxWriteGap = max(window.maxWriteGap, now - window.lastWrite)
        }
        window.lastWrite = now
        window.written += frames
        windows[stream] = window
    }

    func backlog(stream: Int, run: UUID) {
        lock.lock(); defer { lock.unlock() }
        guard self.run == run else { return }
        windows[stream]?.socketBacklogRetries += 1
    }

    func queued(_ wait: UInt64, stream: Int, run: UUID, scheduledWait: UInt64? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard self.run == run, let peak = windows[stream]?.maxQueueWait else { return }
        windows[stream]?.maxQueueWait = max(peak, wait)
        windows[stream]?.totalQueueWait += wait
        windows[stream]?.queueSamples += 1
        let bucket = Self.waitBoundsMs.firstIndex { wait <= $0 * 1_000_000 } ?? Self.waitBoundsMs.count
        windows[stream]?.queueWaitBuckets[bucket] += 1
        if let scheduledWait, stream == 102 {
            let planned = min(wait, scheduledWait), extra = wait - planned
            windows[stream]?.musicPCMScheduledSamples += 1
            windows[stream]?.musicPCMTotalPlanned += planned
            windows[stream]?.musicPCMTotalExtra += extra
            if let peak = windows[stream]?.musicPCMMaxExtra {
                windows[stream]?.musicPCMMaxExtra = max(peak, extra)
            }
        }
    }
}

// MARK: - Transport link

private final class Link {
    let id = UUID()
    let connection: NWConnection
    let channel: Int
    var ready = false
    var buffer = Data()
    var pendingBytes = 0
    // All access is on the connection's serial owner queue. One waiter per
    // physical audio link; the queue worker UUID still guards session retirement.
    private var audioWait: (id: UUID, deadline: DispatchWorkItem, resume: () -> Void)?

    func waitForAudioProgress(until expiry: DispatchTime, queue: DispatchQueue,
                              resume: @escaping () -> Void) -> Bool {
        guard ready, pendingBytes > 0 else { return false }
        finishAudioWait(resume: false)
        let id = UUID()
        let deadline = DispatchWorkItem { [weak self] in
            self?.finishAudioWait(id: id, resume: true)
        }
        audioWait = (id, deadline, resume)
        queue.asyncAfter(deadline: expiry, execute: deadline)
        return true
    }

    private func finishAudioWait(id: UUID? = nil, resume: Bool) {
        guard let wait = audioWait, id == nil || wait.id == id else { return }
        audioWait = nil
        wait.deadline.cancel()
        if resume { wait.resume() }
    }

    private var nextVideoWrite: UInt64 = 0
    private var pendingVideoWrites: [UInt64: DispatchTime] = [:]
    var oldestVideoWrite: DispatchTime? { pendingVideoWrites.values.min() }
    /// Last time a write completed (or the first write started); detects stalled sockets.
    var progressAt = DispatchTime.now()
    init(connection: NWConnection, channel: Int) { self.connection = connection; self.channel = channel }

    func write(_ data: Data, videoPicture: Bool = false, onWrite: ((Bool) -> Void)? = nil) {
        let now = DispatchTime.now()
        if pendingBytes == 0 { progressAt = now }
        let videoWrite = nextVideoWrite
        if videoPicture {
            nextVideoWrite &+= 1
            pendingVideoWrites[videoWrite] = now
        }
        pendingBytes += data.count
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            onWrite?(error == nil)
            guard let self else { return }
            if videoPicture { self.pendingVideoWrites.removeValue(forKey: videoWrite) }
            self.pendingBytes = max(0, self.pendingBytes - data.count)
            self.progressAt = .now()
            if error != nil {
                self.finishAudioWait(resume: false)
                self.connection.cancel()
            } else {
                self.finishAudioWait(resume: true)
            }
        })
    }
    var stalled: Bool { pendingBytes > 0 && DispatchTime.now().uptimeNanoseconds - progressAt.uptimeNanoseconds > 4_000_000_000 }
    // Record outstanding work at retirement, not only completed writes.
    var stallEvidence: String {
        let now = DispatchTime.now().uptimeNanoseconds
        let noProgressMs = (now - progressAt.uptimeNanoseconds) / 1_000_000
        let oldestMs = oldestVideoWrite.map { String((now - $0.uptimeNanoseconds) / 1_000_000) } ?? "none"
        return "pendingBytes=\(pendingBytes), noProgressMs=\(noProgressMs), oldestPictureMs=\(oldestMs)"
    }
}

// MARK: - Framing

/// Keep the configured source, native format observation, and the geometry
/// actually announced to the current receiver separate. A late observation
/// is evidence, not permission to send an unsolicited INIT_DONE or remap input.
struct CarLifeVideoGeometry {
    struct Raster: Equatable {
        let width: Int
        let height: Int
    }
    let configured: Raster
    private(set) var observed: Raster?
    private(set) var announced: Raster

    init(width: Int, height: Int) {
        configured = Raster(width: width, height: height)
        announced = configured
    }

    mutating func observe(_ dimensions: CGSize?) {
        if let dimensions, let width = UInt16(exactly: dimensions.width),
           let height = UInt16(exactly: dimensions.height), width > 0, height > 0 {
            observed = Raster(width: Int(width), height: Int(height))
        } else {
            observed = nil
        }
    }

    var replyRaster: Raster { observed ?? configured }

    /// Commit only after a normal negotiation reply was accepted for sending.
    mutating func didAnnounce(_ raster: Raster) { announced = raster }
}

struct CarLifeMessage {
    let channel: Int; let id: Int; var payload: Data
    // Opaque media wire timestamp; zero is the existing fallback when absent.
    var timestamp: UInt32 = 0
}

enum CarLifeError: LocalizedError {
    case protocolViolation(String)
    var errorDescription: String? { if case .protocolViolation(let code) = self { return code }; return nil }
}

private func require(_ condition: Bool, _ code: String) throws {
    if !condition { throw CarLifeError.protocolViolation(code) }
}

enum CarLifeFraming {
    static let maximumMessageBytes = 67_108_864
    /// Channels 1 (command) and 6 (touch) use 8-byte headers, the rest 12.
    static func headerSize(_ channel: Int) -> Int { channel == 1 || channel == 6 ? 8 : 12 }

    private static func makeHeader(channel: Int, id: Int, timestamp: UInt32, payloadBytes: Int) throws -> Data {
        let header = headerSize(channel)
        try require((0...(maximumMessageBytes - header)).contains(payloadBytes), "invalid_payload_length")
        if header == 8 { try require(payloadBytes <= 65535, "invalid_payload_length") }
        var data = Data(capacity: header + payloadBytes)
        if header == 8 {
            data.appendBE(UInt16(payloadBytes)); data.appendBE(UInt16(0))
        } else {
            data.appendBE(UInt32(payloadBytes)); data.appendBE(timestamp)
        }
        data.appendBE(UInt32(truncatingIfNeeded: id))
        return data
    }

    static func encode(_ message: CarLifeMessage) throws -> Data {
        var data = try makeHeader(channel: message.channel, id: message.id,
                                  timestamp: message.timestamp, payloadBytes: message.payload.count)
        data.append(message.payload)
        return data
    }

    static func videoPayloadBytes(headers: [Data], pictures: ArraySlice<Data>) -> Int {
        headers.reduce(0) { $0 + $1.count + 4 } + pictures.reduce(0) { $0 + $1.count + 4 }
    }

    static func appendVideoUnits(headers: [Data], pictures: ArraySlice<Data>, to data: inout Data) {
        for unit in headers {
            data.append(contentsOf: [0, 0, 0, 1]); data.append(unit)
        }
        for unit in pictures {
            data.append(contentsOf: [0, 0, 0, 1]); data.append(unit)
        }
    }

    /// The caller's admission check computed the exact size of these immutable units.
    /// Append directly after the existing 12-byte video header; no intermediate AU.
    static func encodeVideo(headers: [Data], pictures: ArraySlice<Data>, payloadBytes: Int) throws -> Data {
        var data = try makeHeader(channel: 2, id: 131073, timestamp: 0, payloadBytes: payloadBytes)
        appendVideoUnits(headers: headers, pictures: pictures, to: &data)
        try require(data.count == headerSize(2) + payloadBytes, "invalid_payload_length")
        return data
    }

    /// Removes one complete message from `buffer`, or returns nil when more bytes are needed.
    static func take(from buffer: inout Data, channel: Int) throws -> CarLifeMessage? {
        let size = headerSize(channel)
        guard buffer.count >= size else { return nil }
        let bytes = [UInt8](buffer.prefix(size))
        let length: Int, id: Int
        let timestamp: UInt32
        if size == 8 {
            timestamp = 0
            length = Int(bytes[0]) << 8 | Int(bytes[1])
            id = Int(UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16 | UInt32(bytes[6]) << 8 | UInt32(bytes[7]))
        } else {
            timestamp = UInt32(bytes[4]) << 24 | UInt32(bytes[5]) << 16 | UInt32(bytes[6]) << 8 | UInt32(bytes[7])
            length = Int(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
            id = Int(UInt32(bytes[8]) << 24 | UInt32(bytes[9]) << 16 | UInt32(bytes[10]) << 8 | UInt32(bytes[11]))
        }
        try require((0...(maximumMessageBytes - size)).contains(length), "invalid_payload_length")
        // Bounded input: only the video channel carries large messages, and it is outbound.
        try require(length <= 4 * 1024 * 1024, "payload_too_large")
        guard buffer.count >= size + length else { return nil }
        let payload = Data(buffer[(buffer.startIndex + size)..<(buffer.startIndex + size + length)])
        buffer.removeFirst(size + length)
        return CarLifeMessage(channel: channel, id: id, payload: payload, timestamp: timestamp)
    }
}

private extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
}

// MARK: - Protobuf subset

/// Presence-aware subset of proto2; unknown fields are skipped, never interpreted.
struct CarLifeProto {
    private(set) var integers: [Int: Int64] = [:]
    private(set) var strings: [Int: [Data]] = [:]
    func number(_ field: Int) -> Int64? { integers[field] }
    func text(_ field: Int) -> String? { strings[field]?.last.map { String(decoding: $0, as: UTF8.self) } }
    func messages(_ field: Int) -> [CarLifeProto] { (strings[field] ?? []).compactMap { try? CarLifeProto(parsing: $0) } }

    init(parsing data: Data) throws {
        let bytes = [UInt8](data)
        var offset = 0
        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for index in 0..<10 {
                try require(offset < bytes.count, "malformed_protobuf")
                let next = bytes[offset]; offset += 1
                if index == 9 { try require(next <= 1, "malformed_protobuf") }
                value |= UInt64(next & 127) << UInt64(index * 7)
                if next < 128 { return value }
            }
            throw CarLifeError.protocolViolation("malformed_protobuf")
        }
        func skip(_ count: Int) throws {
            try require(count >= 0 && count <= bytes.count - offset, "malformed_protobuf"); offset += count
        }
        func field(_ tag: UInt64, depth: Int, collect: Bool) throws {
            try require(depth < 32 && (1...536_870_911).contains(tag >> 3), "malformed_protobuf")
            let number = Int(tag >> 3)
            switch tag & 7 {
            case 0: let value = try varint(); if collect { integers[number] = Int64(bitPattern: value) }
            case 1: try skip(8)
            case 2:
                let length = try varint()
                try require(length <= UInt64(bytes.count - offset), "malformed_protobuf")
                let end = offset + Int(length)
                if collect { strings[number, default: []].append(Data(bytes[offset..<end])) }
                offset = end
            case 3:
                while true {
                    let nested = try varint()
                    if nested & 7 == 4 { try require(nested >> 3 == UInt64(number), "malformed_protobuf"); break }
                    try field(nested, depth: depth + 1, collect: false)
                }
            case 5: try skip(4)
            default: throw CarLifeError.protocolViolation("malformed_protobuf")
            }
        }
        while offset < bytes.count { try field(try varint(), depth: 0, collect: true) }
    }
}

struct CarLifeProtoWriter {
    private(set) var data = Data()
    private mutating func varint(_ number: UInt64) {
        var value = number
        while value & ~UInt64(127) != 0 { data.append(UInt8(value & 127) | 128); value >>= 7 }
        data.append(UInt8(value))
    }
    func number(_ field: Int, _ value: Int64) -> Self {
        var copy = self; copy.varint(UInt64(field) << 3); copy.varint(UInt64(bitPattern: value)); return copy
    }
    func text(_ field: Int, _ value: String) -> Self { bytes(field, Data(value.utf8)) }
    func bytes(_ field: Int, _ value: Data) -> Self {
        var copy = self; copy.varint(UInt64(field) << 3 | 2); copy.varint(UInt64(value.count)); copy.data.append(value); return copy
    }
}

/// Diagnostic evidence only: extension field numbers and codec-related feature
/// keys are not a verified decoder capability enumeration.
struct CarLifeCodecEvidence {
    /// Standard CarLife video channel uses AVC; this is protocol evidence, not a hardware probe.
    static func standardVideoCodec(afterAcceptedStart: Bool) -> String? {
        afterAcceptedStart ? "h264" : nil
    }

    static func videoExtensions(_ payload: CarLifeProto) -> String {
        payload.integers.keys.filter { $0 > 3 }.sorted().prefix(16)
            .map { "\($0)=\(payload.integers[$0]!)" }.joined(separator: ",")
    }

    // Existing parsed fields only; fixed-width/group fields skipped by the parser are not represented.
    static func videoFieldShape(_ payload: CarLifeProto) -> String {
        let integers = payload.integers.keys.sorted().prefix(16).map(String.init).joined(separator: ",")
        let bytes = payload.strings.keys.sorted().prefix(16).map { "\($0):\(payload.strings[$0]!.count)" }.joined(separator: ",")
        return "parsedVarints=[\(integers)] parsedLengthDelimited=[\(bytes)]"
    }

    static func voiceFeatureEvidence(_ payload: CarLifeProto) -> String {
        let entries = payload.messages(2)
        return ["VOICE_MIC", "VOICE_WAKEUP", "AUDIO_TRANSMISSION_MODE", "MEDIA_SAMPLE_RATE"].map { key in
            let matching = entries.filter { $0.text(1) == key }
            let value = matching.isEmpty ? "absent" : matching.count != 1 ? "ambiguous" : matching[0].number(2).map(String.init) ?? "missing"
            return "\(key)=\(value)"
        }.joined(separator: " ")
    }

    // CarLife upstream VOICE_MIC enum: 0 head unit, 1 mobile device, 2 not supported.
    // Missing, duplicate or unknown entries are not affirmative capability evidence.
    enum VoiceMic: Int64 { case headUnit = 0, mobile = 1, unsupported = 2 }
    static func voiceMic(_ payload: CarLifeProto) -> VoiceMic? {
        let entries = payload.messages(2).filter { $0.text(1) == "VOICE_MIC" }
        guard entries.count == 1, let value = entries.first?.number(2) else { return nil }
        return VoiceMic(rawValue: value)
    }

    static func bluetoothAudio(_ payload: CarLifeProto) -> Bool? {
        let entries = payload.messages(2).filter { $0.text(1) == "AUDIO_TRANSMISSION_MODE" }
        guard entries.count == 1, let value = entries.first?.number(2), value == 0 || value == 1 else { return nil }
        return value == 1
    }

    static func systemAudioReport(micUnavailable: Bool?, bluetoothAudio: Bool?) -> Bool? {
        if micUnavailable == true || bluetoothAudio == true { return true }
        return micUnavailable
    }

    static func aacSupport(_ payload: CarLifeProto) -> Bool? {
        let entries = payload.messages(2).filter { $0.text(1) == "AAC_SUPPORT" }
        guard entries.count == 1, let value = entries.first?.number(2), value == 0 || value == 1 else { return nil }
        return value == 1
    }

    static func featureEntries(_ payload: CarLifeProto) -> String {
        payload.messages(2).compactMap { entry -> String? in
            guard let key = entry.text(1), key.utf8.count <= 64,
                  key.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) || $0 == 95 }),
                  ["CODEC", "H264", "H265", "HEVC", "AVC", "ENCODER", "DECODER"].contains(where: { key.contains($0) }) else { return nil }
            return "\(key)=\(entry.number(2).map(String.init) ?? "missing")"
        }.prefix(16).joined(separator: ",")
    }
}

// MARK: - Crypto

private final class CarLifeCrypto {
    private var key: Data?
    private(set) var active = false

    /// RSA-PKCS#1 encrypts a fresh AES-128 key with the head unit's SubjectPublicKeyInfo.
    func negotiate(publicKey base64: String) throws -> String {
        guard let der = Data(base64Encoded: base64) else { throw CarLifeError.protocolViolation("invalid_public_key") }
        let pkcs1 = Self.rsaKey(fromSPKI: der) ?? der
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let publicKey = SecKeyCreateWithData(pkcs1 as CFData, attributes as CFDictionary, nil) else {
            throw CarLifeError.protocolViolation("invalid_public_key")
        }
        var fresh = Data(count: 16)
        let status = fresh.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        try require(status == errSecSuccess, "random_failed")
        guard let encrypted = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionPKCS1, fresh as CFData, nil) as Data? else {
            throw CarLifeError.protocolViolation("content_encryption_failed")
        }
        key = fresh
        return encrypted.base64EncodedString()
    }

    func activate() throws { try require(key != nil, "unexpected_phase"); active = true }

    func transform(_ message: CarLifeMessage, encrypt: Bool) throws -> CarLifeMessage {
        guard active, message.id != 98305, !message.payload.isEmpty, let key else { return message }
        var output = Data(count: message.payload.count + kCCBlockSizeAES128)
        let outputCount = output.count
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            message.payload.withUnsafeBytes { input in
                key.withUnsafeBytes { k in
                    CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                            k.baseAddress, kCCKeySizeAES128, nil,
                            input.baseAddress, message.payload.count, out.baseAddress, outputCount, &moved)
                }
            }
        }
        try require(status == kCCSuccess, "content_encryption_failed")
        output.count = moved
        var result = message; result.payload = output
        return result
    }

    /// MD5 over "CARLIFE" + brand + model + sdk + the challenge after its "2.0;" prefix.
    static func authenticate(brand: String, model: String, sdk: String, challenge: String) throws -> String {
        try require(challenge.hasPrefix("2.0;") && challenge.count > 4, "unsupported_auth_challenge")
        let text = "CARLIFE" + brand + model + sdk + challenge.dropFirst(4)
        return Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// SubjectPublicKeyInfo → PKCS#1 RSAPublicKey (the BIT STRING contents), as SecKey expects.
    private static func rsaKey(fromSPKI der: Data) -> Data? {
        let bytes = [UInt8](der)
        func tlv(_ at: Int) -> (tag: UInt8, start: Int, end: Int)? {
            guard at + 1 < bytes.count else { return nil }
            var length = Int(bytes[at + 1]), start = at + 2
            if length & 0x80 != 0 {
                let count = length & 0x7f
                guard count > 0, count <= 4, start + count <= bytes.count else { return nil }
                length = bytes[start..<(start + count)].reduce(0) { $0 << 8 | Int($1) }
                start += count
            }
            guard start + length <= bytes.count else { return nil }
            return (bytes[at], start, start + length)
        }
        guard let outer = tlv(0), outer.tag == 0x30,
              let algorithm = tlv(outer.start), algorithm.tag == 0x30,
              let bits = tlv(algorithm.end), bits.tag == 0x03, bits.end > bits.start + 1, bytes[bits.start] == 0 else { return nil }
        return Data(bytes[(bits.start + 1)..<bits.end])
    }
}

// MARK: - Session

/// One head unit and one authenticated command connection. A new command
/// connection always gets a new instance.
/// Confined to the CarLifeOutput queue.
private final class Session {
    /// 3.x receivers (protocol 1) neither challenge nor accept parameter sets on every keyframe.
    private enum Profile { case legacy, current
        init?(major: Int64) { switch major { case 1: self = .legacy; case 3, 4: self = .current; default: return nil } }
    }
    // Device information the auth hash is computed over; kept equal to the OpenXPlay relay.
    private static let brand = "OpenXPlay", model = "Relay", sdk = "1"

    let id = UUID()
    let peer: String
    private(set) var active = true
    private(set) var authenticated = false
    private var channels: [Int: Link] = [:]
    private let crypto = CarLifeCrypto()
    private var profile: Profile?
    private var deviceSent = false, authAnswered = false, authAccepted = false
    private var streaming = false
    private var hasRequestedVideo = false
    private var videoRequiresStart = false
    private var videoRediscoveryAt: DispatchTime?
    private var videoRediscoveryAttempts = 0
    var projectionReady: Bool {
        // A pause is not a disconnected receiver. Only the first video request
        // establishes readiness; later pauses retain the authenticated lifetime.
        active && authenticated && hasRequestedVideo && !videoRequiresStart &&
            channels[1]?.ready == true && channels[2]?.ready == true
    }
    var programAudioReady: Bool {
        active && authenticated && hasRequestedVideo && streaming && channels[1]?.ready == true
    }
    private var encryptionRequested = false
    private var pendingPeerFeatures: CarLifeProto?
    private var peerVoiceMic: CarLifeCodecEvidence.VoiceMic?
    private(set) var reportedBluetoothAudio: Bool?
    var allowsCarMic: Bool { peerVoiceMic != .mobile && peerVoiceMic != .unsupported }
    // nil is not a report of supported or unsupported input.
    var reportedVoiceInputUnavailable: Bool? { peerVoiceMic.map { $0 != .headUnit } }
    private var width: Int, height: Int, maxFPS: Int
    private var permitsDeferredVideoInit = false
    private var pendingVideoInit: CarLifeProto?
    private var videoGeometry: CarLifeVideoGeometry
    private var fps: Int
    private var encoderChannel = 1
    private var lastSent = DispatchTime.now()
    private var lastKeyframeRequest = DispatchTime(uptimeNanoseconds: 0)
    private let createdAt = DispatchTime.now()
    private struct AudioFormat: Equatable {
        let rate: Int
        let channels: Int
        var aac = false

        var declaration: Data {
            CarLifeProtoWriter().number(1, Int64(rate)).number(2, Int64(channels)).number(3, 16).data
        }
    }
    private var audioFormats: [Int: AudioFormat] = [:]
    var declaredAudioChannels: [Int: Int] {
        guard active, authenticated else { return [:] }
        var result = audioFormats.filter { channels[$0.key]?.ready == true }.mapValues { $0.channels }
        if let voiceFormat, voiceReady { result[5] = voiceFormat.channels }
        return result
    }
    private var callPlaybackID: UUID?
    var hasCallPlayback: Bool { callPlaybackID != nil }
    private var reportedCallPlayback = false
    var callPlaybackReady: Bool {
        active && authenticated && hasRequestedVideo && channels[1]?.ready == true && channels[3]?.ready == true
    }
    private var reportedVRData = false
    private var voiceOwner: UUID?
    private var voiceFormat: AudioFormat?
    private var micSink: ((Data) -> Void)?
    private var micRate = 16_000
    private var micAttempt: UUID?
    private var micBuffer = Data()
    private var siriMicUnavailable: (() -> Void)?
    private var callMicUnavailable: ((String) -> Void)?
    private var callMicDeadline: DispatchTime?
    /// The phone starts VR recording on CMD after a voice input is negotiated.
    var voiceReady: Bool { projectionReady && channels[5]?.ready == true }
    private var navigationDeadline: DispatchTime?
    private var navigationExpiryScheduled = false
    private static let navigationIdle: DispatchTimeInterval = .milliseconds(700)
    private var lastBufferedMedia: UInt64?
    private var framesSubmitted = 0
    private let framesWriteLock = NSLock()
    private var framesWriteCompleted = 0
    private var videoLinkHasPicture = false
    private var waitingForKeyframe = true
    private var parameterSetsSent = false
    private var skips = 0
    /// Held fingers in the order they went down; pointer-up indexes refer to this order.
    private var touches: [TouchPoint] = []
    /// Limit frames queued in Network.framework. An oversized keyframe can be sent on a drained socket.
    private let skipPendingBytes = 1024 * 1024
    private let videoAgeLimit: DispatchTimeInterval = .milliseconds(120)
    private var drainingVideo = false

    var videoDiagnostics: ProjectionVideoDiagnostics?
    let outputPictures = OutputPictureTelemetry()
    var log: ((String) -> Void)?
    var onState: ((String) -> Void)?
    var onTouches: (([TouchPoint], ProjectionTouchCapture) -> Void)?
    var onControl: ((CarPlayControl) -> Void)?
    var onKeyframeRequest: ((String) -> Void)?
    var onAACCapability: ((Bool?) -> Void)?
    var onH264Request: (() -> Void)?
    var onVideoNegotiation: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)?
    var prepareInitialVideo: ((ProjectionVideoFormat) -> ProjectionVideoFormat?)?
    var onInitialVideoCommitted: ((ProjectionVideoFormat, ProjectionVideoFormat) -> Void)?

    init(peer: String, width: Int, height: Int, maxFPS: Int) {
        self.peer = peer; self.width = width; self.height = height; self.maxFPS = maxFPS; fps = maxFPS
        videoGeometry = CarLifeVideoGeometry(width: width, height: height)
    }

    func attach(_ link: Link) {
        audioFormats.removeValue(forKey: link.channel)
        if link.channel == 3 { lastBufferedMedia = nil }
        if let previous = channels[link.channel], !detachAudioLink(previous) {
            previous.connection.cancel()
        }
        channels[link.channel] = link
        if link.channel == 1 { log?(CWL("车机 {1} 已连接", [String(describing: peer)])) }
        if link.channel == 2 {
            releaseTouches()
            outputPictures.reset()
            videoLinkHasPicture = false
            waitingForKeyframe = true
            parameterSetsSent = false
            drainingVideo = false
        }
    }
    func linkReady(_ link: Link) {
        link.ready = true
        if link.channel == 2, projectionReady, streaming { requestKeyframe(CWL("车机视频通道已就绪")) }
    }

    /// Audio sockets can disappear during a route change and be reopened by the same head unit.
    func detachAudioLink(_ link: Link) -> Bool {
        guard active, (3...7).contains(link.channel), owns(link) else { return false }
        channels.removeValue(forKey: link.channel)
        audioFormats.removeValue(forKey: link.channel)
        if link.channel == 3 { lastBufferedMedia = nil }
        if link.channel == 4 { navigationDeadline = nil }
        if link.channel == 5 {
            if callMicUnavailable != nil { loseCallMic(reason: "VR 通道断开") }
            else if let voiceOwner {
                let unavailable = siriMicUnavailable
                stopVoice(owner: voiceOwner)
                unavailable?()
            }
            reportedVRData = false
        }
        link.connection.cancel()
        return true
    }

    func detachVideoLink(_ link: Link) -> Bool {
        guard active, authenticated, hasRequestedVideo, link.channel == 2, owns(link),
              let control = channels[1], control.ready, !control.stalled else { return false }
        channels.removeValue(forKey: 2)
        releaseTouches()
        outputPictures.reset()
        // The existing command connection must renew its video request before
        // frames can be sent to a replacement video socket.
        videoRequiresStart = true
        videoRediscoveryAttempts = 0
        videoRediscoveryAt = .now() + .seconds(4)
        waitingForKeyframe = true
        parameterSetsSent = false
        link.connection.cancel()
        return true
    }

    // Retry only the authenticated peer, with bounded backoff. Never tear
    // down healthy control or call audio merely because video is missing.
    func needsVideoRediscovery(now: DispatchTime) -> Bool {
        guard let deadline = videoRediscoveryAt, now >= deadline else { return false }
        guard !projectionReady else {
            videoRediscoveryAt = nil
            videoRediscoveryAttempts = 0
            return false
        }
        videoRediscoveryAttempts += 1
        videoRediscoveryAt = videoRediscoveryAttempts < 3 ? now + .seconds(4 * (1 << videoRediscoveryAttempts)) : nil
        return true
    }

    func owns(_ link: Link) -> Bool { channels[link.channel] === link }
    func ownsChannel(_ channel: Int) -> Bool { channels[channel] != nil }
    func audioLinkID(channel: Int) -> UUID? {
        guard let link = channels[channel], link.ready else { return nil }
        return link.id
    }

    func receive(_ wire: CarLifeMessage) throws {
        guard active else { return }
        let message = try crypto.transform(wire, encrypt: false)
        guard profile != nil || message.id == 98305 else { return }
        func proto() throws -> CarLifeProto { try CarLifeProto(parsing: message.payload) }
        switch message.id {
        case 0x00010022, 0x00010023, 0x00010024:
            // These are phone-to-head-unit commands. A peer sending one
            // cannot open or close a microphone requested by this session.
            return
        case 0x00058001:
            guard authenticated, message.channel == 5 else { return }
            receiveVoiceMic(message.payload)
        case 98305:
            try require(profile == nil, "unexpected_phase")
            let payload = try proto()
            guard let major = payload.number(1), let selected = Profile(major: major) else {
                log?(CWL("车机协议版本不受支持（{1}）", [String(describing: payload.number(1).map(String.init) ?? CWL("无"))]))
                throw CarLifeError.protocolViolation("version_mismatch")
            }
            profile = selected
            permitsDeferredVideoInit = major == 4 && payload.number(2) == 0
            log?(CWL("协议版本 {1}.{2}，{3}", [String(describing: major), String(describing: payload.number(2) ?? 0), String(describing: selected == .legacy ? CWL("3.x 车机") : CWL("4.x 车机"))]))
            send(1, 65538, CarLifeProtoWriter().number(1, 1).number(2, major).data)
            // Some 4.x receivers wait for the phone identity before they send
            // their receiver-info/UUID request. Older receivers send 98307 or
            // 98343 first, so sendDevice remains idempotent for both orders.
            sendDevice()
            onState?(CWL("CarLife：车机 {1} 已连接，正在认证", [String(describing: peer)]))
        case 98343, 98307:
            sendDevice()
        case 98376:
            try require(deviceSent, "unexpected_phase")
            guard let challenge = try proto().text(1) else { throw CarLifeError.protocolViolation("malformed_protobuf") }
            let answer = try CarLifeCrypto.authenticate(brand: Self.brand, model: Self.model, sdk: Self.sdk, challenge: challenge)
            send(1, 65609, CarLifeProtoWriter().text(1, answer).data)
            authAnswered = true
        case 98378:
            try require(authAnswered, "unexpected_phase")
            try require(try proto().number(1) == 1, "auth_rejected")
            authAccepted = true
            send(1, 65611, CarLifeProtoWriter().number(1, 1).data)
        case 98380:
            try require(authAccepted, "unexpected_phase")
            established(reason: CWL("认证通过"))
            if let pending = pendingVideoInit {
                pendingVideoInit = nil
                try handleVideoInit(pending, channel: 1)
            }
            // The phone asks for feature configuration with 0x10051. The
            // head-unit response is 0x18052. Do not send the request in the
            // opposite direction here. In particular, VOICE_MIC=0 selects the
            // vehicle microphone and AUDIO_TRANSMISSION_MODE=0 keeps audio on
            // the independent CarLife channels.
        case 0x00010051:
            try require(authenticated, "unexpected_phase")
            sendFeatureConfig()
        case 98386:
            let featurePayload = try proto()
            // Some receivers send their feature report before authentication
            // finishes. Retain only the latest report in this session; do not
            // publish capabilities or initiate encryption until authenticated.
            guard authenticated else {
                try require(message.channel == 1, "unexpected_phase")
                pendingPeerFeatures = featurePayload
                log?("CarLife peer feature report deferred until authentication")
                return
            }
            applyPeerFeatures(featurePayload)
        case 98411:
            try require(authenticated && !crypto.active, "unexpected_phase")
            guard let key = try proto().text(1) else { throw CarLifeError.protocolViolation("malformed_protobuf") }
            send(1, 65644, CarLifeProtoWriter().text(1, try crypto.negotiate(publicKey: key)).data)
        case 98413:
            try require(!crypto.active, "unexpected_phase")
            send(1, 65646)
        case 98415:
            try crypto.activate()
            log?(CWL("内容加密已启用"))
        case 98311:
            let payload = try proto()
            _ = try validatedVideoRequest(payload)
            if !authenticated, profile == .legacy { established(reason: CWL("车机无需认证")) }
            if !authenticated, permitsDeferredVideoInit {
                // Observed 4.0 ordering: retain one INIT, no reply/media/capability
                // publication until genuine challenge/result/acceptance completes.
                try require(message.channel == 1, "unexpected_phase")
                pendingVideoInit = payload
                log?("CarLife 4.0 video INIT deferred until authentication; no media authorized")
                return
            }
            try handleVideoInit(payload, channel: message.channel)
        case 98313:
            try require(authenticated, "unexpected_phase")
            let acceptedChannel = (message.channel == 1 || message.channel == 2) && (!videoRequiresStart || message.channel == 1)
            startVideo(from: message.channel)
            if let codec = CarLifeCodecEvidence.standardVideoCodec(afterAcceptedStart: acceptedChannel && hasRequestedVideo) {
                onH264Request?()
                log?("CarLife negotiated standard video protocol codec=\(codec); hardware decoder capability unknown")
            }
        case 98314:
            guard message.channel == 1 || message.channel == 2 else { return }
            streaming = false
            outputPictures.reset()
            navigationDeadline = nil
            if callPlaybackID == nil, audioFormats.removeValue(forKey: 3) != nil { send(3, 0x00030002) }
            if audioFormats.removeValue(forKey: 4) != nil { send(4, 0x00040002) }
            lastBufferedMedia = nil
            releaseTouches()
            onState?(CWL("CarLife：车机暂停了画面"))
        case 0x0001800B:
            try require(authenticated, "unexpected_phase")
            guard message.channel == 1 else { return }
            resetVideoFromPeer()
        case 0x0001800C:
            try require(authenticated, "unexpected_phase")
            guard message.channel == 1 else { return }
            guard let rate = try proto().number(1), rate >= 0, rate <= Int64(Int32.max) else {
                throw CarLifeError.protocolViolation("invalid_frame_rate")
            }
            // No verified live native rate-change endpoint. Never synthesize success.
            log?("CarLife native frame-rate request: \(rate); live native adjustment unavailable; no success reply")
        case 98389:
            if let code = try? proto().text(1) { log?(CWL("车机状态码 {1}", [String(describing: code.prefix(40))])) }
        case 425985, 425998:
            guard authenticated else { break }
            do { try touch(message.payload, raw: message.id == 425998) }
            catch { log?(CWL("忽略无效触控数据")) }
        case 425992:
            guard authenticated, let code = try? proto().number(1), let control = Self.control(forKey: code) else { break }
            onControl?(control)
        default:
            // Empty keepalives and unknown extension messages need no reply.
            break
        }
    }

    private func validatedVideoRequest(_ payload: CarLifeProto) throws -> ProjectionVideoFormat {
        guard let rawWidth = payload.number(1), let rawHeight = payload.number(2),
              rawWidth > 0, rawHeight > 0, UInt16(exactly: rawWidth) != nil, UInt16(exactly: rawHeight) != nil else {
            throw CarLifeError.protocolViolation("invalid_display")
        }
        let rawFPS = payload.number(3)
        try require(rawFPS.map { $0 >= 0 && $0 <= Int64(Int32.max) } ?? true, "invalid_frame_rate")
        return ProjectionVideoFormat(width: Int(rawWidth), height: Int(rawHeight), fps: Int(rawFPS ?? -1))
    }

    private func handleVideoInit(_ payload: CarLifeProto, channel: Int) throws {
        try require(authenticated, "unexpected_phase")
        let requested = try validatedVideoRequest(payload)
        let rawWidth = requested.width, rawHeight = requested.height, requestedFPS = requested.fps
        log?("CarLife encoder request evidence: \(CarLifeCodecEvidence.videoFieldShape(payload)); not a verified physical display or orientation report")
        let codecEvidence = CarLifeCodecEvidence.videoExtensions(payload)
        log?("CarLife video init extension evidence: \(codecEvidence.isEmpty ? "none" : codecEvidence); H264/H265 capability unverified")
        // During the source preflight this is a selected native configuration,
        // not an observed SPS. Commit once the real INIT reply is queued.
        let prepared = prepareInitialVideo?(requested)
        let raster = prepared.map { CarLifeVideoGeometry.Raster(width: $0.width, height: $0.height) } ?? videoGeometry.replyRaster
        let selectedFPS = prepared?.fps ?? maxFPS
        let geometryEvidence = prepared != nil ? "authenticated preflight (SPS unobserved)" : (videoGeometry.observed == nil ? "configured (SPS unobserved)" : "native encoded presentation")
        log?("CarLife geometry reply: peer=\(rawWidth)x\(rawHeight), source=\(width)x\(height), reply=\(raster.width)x\(raster.height) (\(geometryEvidence))")
        log?(CWL("车机屏幕 {1}×{2}，请求 {3} FPS；发送 {4}×{5} @ {6} FPS H.264", [String(describing: rawWidth), String(describing: rawHeight), (requestedFPS == 0 ? "unrestricted" : requestedFPS < 0 ? "unknown" : String(requestedFPS)), String(describing: raster.width), String(describing: raster.height), String(describing: selectedFPS)]))
        if send(channel, 65544, CarLifeProtoWriter().number(1, Int64(raster.width)).number(2, Int64(raster.height)).number(3, Int64(selectedFPS)).data) {
            encoderChannel = channel; fps = selectedFPS
            if raster != videoGeometry.announced { releaseTouches() }
            if prepared != nil {
                width = raster.width; height = raster.height; maxFPS = selectedFPS
                videoGeometry = CarLifeVideoGeometry(width: width, height: height)
            }
            videoGeometry.didAnnounce(raster)
            let selected = ProjectionVideoFormat(width: raster.width, height: raster.height, fps: fps)
            if prepared != nil { onInitialVideoCommitted?(requested, selected) }
            onVideoNegotiation?(requested, selected)
        }
    }

    private func established(reason: String) {
        authenticated = true
        onState?(CWL("CarLife：已与车机 {1} 建立会话（{2}）", [String(describing: peer), String(describing: reason)]))
        if let pending = pendingPeerFeatures {
            pendingPeerFeatures = nil
            applyPeerFeatures(pending)
        }
    }

    private func applyPeerFeatures(_ featurePayload: CarLifeProto) {
        guard authenticated else { return }
        let codecEvidence = CarLifeCodecEvidence.featureEntries(featurePayload)
        log?("CarLife peer codec feature evidence: \(codecEvidence.isEmpty ? "none" : codecEvidence); H264/H265 capability unverified")
        log?("CarLife raw peer voice features (not local configuration): \(CarLifeCodecEvidence.voiceFeatureEvidence(featurePayload))")
        peerVoiceMic = CarLifeCodecEvidence.voiceMic(featurePayload)
        reportedBluetoothAudio = CarLifeCodecEvidence.bluetoothAudio(featurePayload)
        log?("CarLife peer audio transport: \(reportedBluetoothAudio.map { $0 ? "bluetooth" : "tcp" } ?? "unknown"); system fallback requested=\(CarLifeCodecEvidence.systemAudioReport(micUnavailable: reportedVoiceInputUnavailable, bluetoothAudio: reportedBluetoothAudio) == true)")
        log?("CarLife microphone selection: peer=\(peerVoiceMic.map { String($0.rawValue) } ?? "unknown"); input=\(peerVoiceMic == .mobile || peerVoiceMic == .unsupported ? "system preferred" : "vehicle eligible"); output unchanged")
        // A report is not an instruction to start recording. Apply on next negotiated input;
        // if a peer explicitly withdraws car input, retire only our owned capture now.
        if peerVoiceMic == .mobile || peerVoiceMic == .unsupported, let owner = voiceOwner, micSink != nil {
            let call = callMicUnavailable, siri = siriMicUnavailable
            stopVoiceMic(owner: owner)
            if let call { call("车机报告使用手机麦克风或不支持车机录音") } else { siri?() }
        }
        let aacCapability = CarLifeCodecEvidence.aacSupport(featurePayload)
        onAACCapability?(aacCapability)
        log?("CarLife peer AAC_SUPPORT=\(aacCapability.map { $0 ? "supported" : "unsupported" } ?? "unknown"); PCM compatibility retained")
        let wantsEncryption = featurePayload.messages(2).contains { $0.text(1) == "CONTENT_ENCRYPTION" && $0.number(2) == 1 }
        if wantsEncryption, !encryptionRequested, !crypto.active {
            encryptionRequested = true
            log?(CWL("车机要求内容加密"))
            send(1, 65642)
        }
    }

    private func sendDevice() {
        guard !deviceSent else { return }
        send(1, 65540, CarLifeProtoWriter().text(1, "Android").text(4, Self.brand).text(14, Self.model)
            .text(20, Self.sdk).text(24, "4.0.0").data)
        deviceSent = true
    }

    private func sendFeatureConfig() {
        let features: [(String, Int64)] = [
            ("VOICE_WAKEUP", 1),
            ("BLUETOOTH_AUTO_PAIR", 0),
            ("BLUETOOTH_INTERNAL_UI", 0),
            ("FOCUS_UI", 0),
            ("VOICE_MIC", peerVoiceMic?.rawValue ?? 0),
            ("MEDIA_SAMPLE_RATE", 0),
            ("AAC_SUPPORT", 0),
            ("AUDIO_TRANSMISSION_MODE", 0),
            ("CONTENT_ENCRYPTION", 0),
            ("ENGINE_TYPE", 0)
        ]
        var writer = CarLifeProtoWriter().number(1, Int64(features.count))
        for (key, value) in features {
            writer = writer.bytes(2, CarLifeProtoWriter().text(1, key).number(2, value).data)
        }
        guard send(1, 0x00018052, writer.data) else {
            log?("CarLife feature configuration response could not be sent")
            return
        }
        log?("CarLife feature configuration sent: VOICE_MIC=\(features.first { $0.0 == "VOICE_MIC" }?.1 ?? 0), AUDIO_TRANSMISSION_MODE=0")
    }

    // MARK: Audio

    func waitForAudioProgress(channel: Int, linkID: UUID, until expiry: DispatchTime,
                              queue: DispatchQueue, resume: @escaping () -> Void) -> Bool {
        guard active, let link = channels[channel], link.id == linkID else { return false }
        return link.waitForAudioProgress(until: expiry, queue: queue, resume: resume)
    }

    func audioAAC(_ bytes: Data, rate: Int, onWrite: @escaping (Bool) -> Void) -> String? {
        guard programAudioReady, callPlaybackID == nil, let link = channels[3], link.ready else { return "notStreaming" }
        guard link.pendingBytes < rate else { return "socketBacklog" }
        // Only construct ADTS when the current link can actually submit it.
        guard let adts = CarLifeOutput.adts(bytes, rate: rate) else { return "format" }
        let format = AudioFormat(rate: rate, channels: 2, aac: true)
        if audioFormats[3] != format {
            if audioFormats[3] != nil {
                guard send(3, 0x00030002) else { return "formatSend" }
                audioFormats.removeValue(forKey: 3)
            }
            guard send(3, 0x00030001, format.declaration) else { return "formatSend" }
            audioFormats[3] = format
        }
        guard send(3, 0x00030007, adts, onWrite: onWrite) else { return "packetSend" }
        lastBufferedMedia = DispatchTime.now().uptimeNanoseconds
        return nil
    }

    func audio(_ buffer: AVAudioPCMBuffer, stream: Int, queue: DispatchQueue,
               callID: UUID? = nil, onWrite: @escaping (Bool) -> Void) -> String? {
        guard callID == nil ? programAudioReady : callPlaybackReady else { return "notStreaming" }
        let navigation = stream == 101
        let channel = navigation ? 4 : 3
        let now = DispatchTime.now().uptimeNanoseconds
        // The buffered stream takes precedence if the source also opens legacy main audio.
        if !navigation, callID == nil {
            if callPlaybackID != nil { return "callOwnsPlayback" }
            if stream == 100, let lastBufferedMedia, now - lastBufferedMedia < 500_000_000 { return "duplicateMedia" }
        }

        guard let link = channels[channel], link.ready else { return "noSocket" }
        let rate = buffer.format.sampleRate
        let channels = Int(buffer.format.channelCount)
        guard (1...2).contains(channels), BrowserPCM16.supportsRate(rate) else { return "format" }
        guard link.pendingBytes < Int(rate) * channels / 2 else { return "socketBacklog" }
        guard let pcm = VehiclePCM16(buffer) else { return "format" }

        if let callID, callPlaybackID != callID {
            if audioFormats[3] != nil, !send(3, 0x00030002) { return "formatSend" }
            audioFormats.removeValue(forKey: 3)
            lastBufferedMedia = nil
            callPlaybackID = callID
            reportedCallPlayback = false
        }
        let format = AudioFormat(rate: Int(pcm.sampleRate), channels: Int(pcm.channels))
        if audioFormats[channel] != format {
            if audioFormats[channel] != nil {
                guard send(channel, navigation ? 0x00040002 : 0x00030002) else { return "formatSend" }
                audioFormats.removeValue(forKey: channel)
            }
            guard send(channel, navigation ? 0x00040001 : 0x00030001, format.declaration) else { return "formatSend" }
            audioFormats[channel] = format
            log?("Audio channel \(channel) configured: \(format.rate) Hz / \(format.channels) ch PCM16")
        }
        guard send(channel, navigation ? 0x00040003 : 0x00030006, pcm.data, onWrite: onWrite) else { return "packetSend" }
        if stream == 102 { lastBufferedMedia = now }
        if navigation {
            let deadline = DispatchTime.now() + Self.navigationIdle
            navigationDeadline = deadline
            if !navigationExpiryScheduled {
                scheduleNavigationExpiry(on: queue, at: deadline)
            }
        }
        return nil
    }

    func noteCallPlaybackWrite(_ callID: UUID) {
        guard active, callPlaybackID == callID, !reportedCallPlayback else { return }
        reportedCallPlayback = true
        log?("CarLife 通话下行首批 PCM 已写入车机播放通道")
        log?("CarLife audio role evidence: telephony, channel=3 shared media lane; TCP write completed, vehicle call volume unverified")
    }

    func endCallPlayback(_ callID: UUID) {
        guard callPlaybackID == callID else { return }
        callPlaybackID = nil
        if audioFormats.removeValue(forKey: 3) != nil { send(3, 0x00030002) }
    }

    func startVoiceMic(owner: UUID, rate: Int, sink: @escaping (Data) -> Void, on queue: DispatchQueue,
                       callUnavailable: ((String) -> Void)? = nil, onUnavailable: @escaping () -> Void) {
        if let peerVoiceMic, peerVoiceMic == .mobile || peerVoiceMic == .unsupported {
            log?("CarLife VR skipped: peer VOICE_MIC=\(peerVoiceMic.rawValue); permitted system input requested; output unchanged")
            if let callUnavailable { callUnavailable("车机未选择车机麦克风") } else { onUnavailable() }
            return
        }
        let ready = callUnavailable == nil ? voiceReady : callPlaybackReady && channels[5]?.ready == true
        guard ready, (8000...48000).contains(rate), rate.isMultiple(of: 50) else {
            if let callUnavailable { callUnavailable("录音通道或格式未就绪") } else { onUnavailable() }
            return
        }
        // Siri may use VR again after the telephone input retires.
        guard callUnavailable != nil || callMicUnavailable == nil else { return }
        if voiceOwner == owner, micSink != nil { return }
        if let previous = voiceOwner, previous != owner { stopVoice(owner: previous) }
        // DerPlay is the CarLife phone endpoint. Ask the current head unit
        // to start recognition capture before accepting its VR PCM.
        guard channels[1]?.ready == true, send(1, 0x00010024) else {
            if let callUnavailable { callUnavailable("录音启动命令发送失败") } else { onUnavailable() }
            return
        }
        voiceOwner = owner
        micRate = rate
        micSink = sink
        micBuffer.removeAll(keepingCapacity: true)
        reportedVRData = false
        let attempt = UUID()
        micAttempt = attempt
        if let callUnavailable {
            self.callMicUnavailable = callUnavailable
            let deadline = DispatchTime.now() + .milliseconds(1800)
            callMicDeadline = deadline
            log?("通话上行已请求车机麦克风，等待 VR PCM")
            queue.asyncAfter(deadline: deadline) { [weak self] in
                guard let self, self.micAttempt == attempt else { return }
                self.checkCallMicTimeout(now: .now())
            }
            return
        }
        siriMicUnavailable = onUnavailable
        log?("VR Siri microphone requested; input=16000Hz mono, CarPlay=\(rate)Hz")
        queue.asyncAfter(deadline: .now() + .milliseconds(1800)) { [weak self] in
            guard let self, self.active, self.micAttempt == attempt,
                  self.micSink != nil, !self.reportedVRData else { return }
            self.stopVoiceMic(owner: owner)
            self.log?("VR Siri microphone timed out; current stream may use permitted system input; playback remains available")
            onUnavailable()
        }
    }

    func playVoice(_ pcm: VehiclePCM16, owner: UUID) {
        guard callMicUnavailable == nil, voiceReady, voiceOwner == nil || voiceOwner == owner,
              let link = channels[5], link.pendingBytes < Int(pcm.sampleRate) * Int(pcm.channels) / 2 else { return }
        voiceOwner = owner
        let format = AudioFormat(rate: Int(pcm.sampleRate), channels: Int(pcm.channels))
        if voiceFormat != format {
            if voiceFormat != nil { send(5, 0x00050004); voiceFormat = nil }
            guard send(5, 0x00050002, format.declaration) else { return }
            voiceFormat = format
            log?("CarLife audio role evidence: Siri/VR, channel=5; format queued, vehicle voice volume unverified")
        }
        send(5, 0x00050003, pcm.data)
    }

    func stopVoice(owner: UUID) {
        guard voiceOwner == owner else { return }
        stopVoiceMic(owner: owner)
        if voiceFormat != nil { send(5, 0x00050004) }
        voiceOwner = nil
        voiceFormat = nil
    }

    /// Retiring input must not stop the same owner's Siri downlink.
    func stopVoiceMic(owner: UUID) {
        guard voiceOwner == owner else { return }
        if micSink != nil, channels[1]?.ready == true { send(1, 0x00010023) }
        micSink = nil
        micAttempt = nil
        siriMicUnavailable = nil
        callMicUnavailable = nil
        callMicDeadline = nil
        micBuffer.removeAll(keepingCapacity: true)
        if voiceFormat == nil { voiceOwner = nil }
    }

    private func loseCallMic(reason: String) {
        guard let owner = voiceOwner, let unavailable = callMicUnavailable else { return }
        stopVoiceMic(owner: owner)
        unavailable(reason)
    }

    private func checkCallMicTimeout(now: DispatchTime) {
        guard let deadline = callMicDeadline, now >= deadline else { return }
        loseCallMic(reason: "VR PCM 超时")
    }

    private func receiveVoiceMic(_ bytes: Data) {
        guard let micSink, voiceOwner != nil, !bytes.isEmpty,
              bytes.count <= 8192, bytes.count.isMultiple(of: 2) else { return }
        micBuffer.append(bytes)
        // CarPlay's external microphone consumes exactly 20 ms per callback.
        // Keep one look-ahead sample for linear interpolation across packet boundaries.
        let sourceBytes = 640
        let needed = micRate > 16_000 ? sourceBytes + 2 : sourceBytes
        while micBuffer.count >= needed {
            if callMicUnavailable != nil { callMicDeadline = .now() + .milliseconds(1800) }
            if !reportedVRData {
                reportedVRData = true
                log?(callMicUnavailable == nil ? "VR microphone first PCM frame received"
                     : "通话上行首批车机麦克风 PCM 已收到")
            }
            if micRate == 16_000 {
                micSink(Data(micBuffer.prefix(sourceBytes)))
            } else {
                let outputFrames = micRate / 50
                let samples = [UInt8](micBuffer.prefix(needed))
                var output = Data(capacity: outputFrames * 2)
                for frame in 0..<outputFrames {
                    let position = frame * 16_000
                    let offset = (position / micRate) * 2
                    let fraction = position % micRate
                    let left = Int(Int16(bitPattern: UInt16(samples[offset]) | UInt16(samples[offset + 1]) << 8))
                    let value: Int
                    if fraction == 0 {
                        value = left
                    } else {
                        let right = Int(Int16(bitPattern: UInt16(samples[offset + 2]) | UInt16(samples[offset + 3]) << 8))
                        value = left + (right - left) * fraction / micRate
                    }
                    output.append(UInt8(truncatingIfNeeded: value))
                    output.append(UInt8(truncatingIfNeeded: value >> 8))
                }
                micSink(output)
            }
            micBuffer.removeFirst(sourceBytes)
        }
    }

    private func scheduleNavigationExpiry(on queue: DispatchQueue, at deadline: DispatchTime) {
        navigationExpiryScheduled = true
        queue.asyncAfter(deadline: deadline) { [weak self] in
            guard let self else { return }
            self.navigationExpiryScheduled = false
            guard self.programAudioReady, let current = self.navigationDeadline,
                  self.audioFormats[4] != nil else { return }
            if current > DispatchTime.now() {
                self.scheduleNavigationExpiry(on: queue, at: current)
                return
            }
            self.navigationDeadline = nil
            self.audioFormats.removeValue(forKey: 4)
            if self.send(4, 0x00040002) {
                self.log?("TTS idle: stopped navigation channel; media channel stays active")
            }
        }
    }

    // MARK: Video

    func observeVideoDimensions(_ dimensions: CGSize?) {
        let previous = videoGeometry.observed
        videoGeometry.observe(dimensions)
        guard previous != videoGeometry.observed else { return }
        if let raster = videoGeometry.observed {
            let announced = videoGeometry.announced
            log?("CarLife native SPS presentation: \(raster.width)x\(raster.height); configured=\(width)x\(height); announced=\(announced.width)x\(announced.height); match=\(raster == announced)")
        } else {
            log?("CarLife native SPS presentation unavailable; retaining announced input raster")
        }
        // The peer may not renegotiate on orientation change. Until a genuine
        // INIT arrives, keep the last announced coordinate space, no fake reply.
    }

    private func resetVideoFromPeer() {
        outputPictures.reset()
        // Reuse native keyframe recovery without a new encoder or source restart.
        parameterSetsSent = false
        waitingForKeyframe = true
        if projectionReady, streaming {
            skipVideo(reason: "peerDecoderReset", pendingBytes: channels[2]?.pendingBytes ?? 0)
            requestKeyframe("CarLife peer decoder reset")
        }
    }

    private func startVideo(from channel: Int) {
        guard channel == 1 || channel == 2 else { return }
        guard !videoRequiresStart || channel == 1 else { return }
        // Duplicate starts must not interrupt a healthy prediction chain.
        if streaming && !videoRequiresStart {
            if waitingForKeyframe, DispatchTime.now() >= lastKeyframeRequest + .milliseconds(500) {
                requestKeyframe(CWL("车机请求画面"))
            }
            return
        }
        // A resumed decoder may have discarded its SPS/PPS while paused.
        parameterSetsSent = false
        videoLinkHasPicture = false
        videoRequiresStart = false
        streaming = true; hasRequestedVideo = true; waitingForKeyframe = true
        onState?(CWL("CarLife：车机已请求画面，正在等待关键帧"))
        requestKeyframe(CWL("车机请求画面"))
    }

    func video(picture: [Data], keyframe: Bool, parameterSets: [Data], receivedAt: DispatchTime = .now()) {
        guard projectionReady, streaming, let videoLink = channels[2], let profile else {
            videoDiagnostics?.drop(.waitingForReceiver); return
        }
        videoDiagnostics?.backlog(bytes: videoLink.pendingBytes)
        let now = DispatchTime.now()
        let oldestWrite = videoLink.oldestVideoWrite ?? now
        // Already submitted TCP bytes cannot be withdrawn safely. Let them drain
        // while discarding new work, then resume with a fresh decoder entry point.
        // A delayed source AU is not itself a broken prediction chain. On an
        // idle current transport, forward the real AU in order; dependency
        // loss and actual outstanding TCP writes still use the existing gates.
        // Preserve the legacy receiver's historical timing behavior.
        guard (profile == .current && videoLink.pendingBytes == 0) || receivedAt + videoAgeLimit >= now,
              oldestWrite + videoAgeLimit >= now,
              videoLink.pendingBytes <= skipPendingBytes,
              !drainingVideo || videoLink.pendingBytes == 0 else {
            videoDiagnostics?.drop(.writeBacklog)
            let sourceAgeMs = (now.uptimeNanoseconds - receivedAt.uptimeNanoseconds) / 1_000_000
            let writeAgeMs = (now.uptimeNanoseconds - oldestWrite.uptimeNanoseconds) / 1_000_000
            skipVideo(reason: "sourceAgeMs=\(sourceAgeMs), oldestWriteAgeMs=\(writeAgeMs)", pendingBytes: videoLink.pendingBytes)
            return
        }
        if waitingForKeyframe, !keyframe {
            videoDiagnostics?.drop(.waitingForKeyframe)
            if drainingVideo, now >= lastKeyframeRequest + .milliseconds(500) {
                requestKeyframe("video backlog drained")
            }
            return
        }
        var headers: [Data] = []
        var pictures = picture[...]
        var sentLegacyParameterSets = false
        if keyframe {
            switch profile {
            case .current:
                headers = parameterSets
            case .legacy:
                // Preserve the legacy first-IDR and parameter-set policy without
                // allocating a second array for the suffix or concatenating arrays.
                let idr = picture.drop { VideoCodec.h264.nalType($0) != 5 }
                if !idr.isEmpty {
                    pictures = idr
                    if !parameterSetsSent { headers = parameterSets }
                    sentLegacyParameterSets = !parameterSetsSent
                }
            }
        }
        let pictureBytes = CarLifeFraming.videoPayloadBytes(headers: headers, pictures: pictures)
        guard pictureBytes <= skipPendingBytes - videoLink.pendingBytes ||
              (keyframe && videoLink.pendingBytes == 0) else {
            videoDiagnostics?.drop(.writeBacklog)
            skipVideo(reason: "byteLimit", pendingBytes: videoLink.pendingBytes)
            return
        }
        let payloadBytes = pictureBytes
        let telemetryToken = outputPictures.token
        let raster = videoGeometry.observed
        let pictureFormat = OutputPictureSnapshot.Format(codec: "H.264", width: raster?.width, height: raster?.height)
        let containsPicture: (Data) -> Bool = { unit in
            guard let type = VideoCodec.h264.nalType(unit) else { return false }
            return (1...5).contains(type) || (19...21).contains(type)
        }
        let isPicture = headers.contains(where: containsPicture) || pictures.contains(where: containsPicture)
        let submitted = ProcessInfo.processInfo.systemUptime
        // `send` admission is not output evidence. The telemetry below is updated only from
        // the Network.framework contentProcessed callback after the complete picture write.
        guard sendVideo(headers: headers, pictures: pictures, payloadBytes: payloadBytes, onWrite: { [weak self, weak videoLink] succeeded in
            guard let self, let videoLink, self.active, self.channels[2] === videoLink else { return }
            if succeeded {
                self.videoDiagnostics?.written(bytes: payloadBytes, seconds: ProcessInfo.processInfo.systemUptime - submitted)
                if isPicture {
                    self.framesWriteLock.withLock { self.framesWriteCompleted += 1 }
                    if self.streaming { self.outputPictures.record(pictureFormat, token: telemetryToken) }
                }
            } else {
                self.videoDiagnostics?.drop(.writeFailed)
            }
        }) else {
            videoDiagnostics?.drop(.writeRejected)
            skipVideo(reason: "writeRejected", pendingBytes: videoLink.pendingBytes)
            return
        }
        drainingVideo = false
        if sentLegacyParameterSets { parameterSetsSent = true }
        waitingForKeyframe = false
        framesSubmitted += 1
        if !videoLinkHasPicture {
            videoLinkHasPicture = true
            onState?(CWL("CarLife：正在向车机 {1} 发送 CarPlay 画面", [String(describing: peer)]))
        }
    }

    private func skipVideo(reason: String, pendingBytes: Int) {
        if !drainingVideo {
            skips += 1
            log?("CarLife video recovery: \(reason), pendingBytes=\(pendingBytes), recoveries=\(skips)")
        }
        drainingVideo = true
        waitingForKeyframe = true
    }

    func retireVideoIngressBacklog(reason: String = "sourceQueueLimit") {
        guard projectionReady, streaming else { return }
        // A discarded access unit may have carried a format update. Re-send
        // parameter sets on the next IDR, including on legacy receivers.
        parameterSetsSent = false
        skipVideo(reason: reason, pendingBytes: channels[2]?.pendingBytes ?? 0)
    }

    func tick() {
        guard active, profile != nil else { return }
        let tickTime = DispatchTime.now()
        checkCallMicTimeout(now: tickTime)
        let now = tickTime.uptimeNanoseconds
        if now - lastSent.uptimeNanoseconds > 1_000_000_000 { send(channels[2] != nil ? 2 : 1, 131074) }
        // Current receivers request decoder recovery on demand. Preserve the
        // historical periodic refresh only for the legacy receiver path.
        let recovering = drainingVideo || waitingForKeyframe
        let keyframeInterval: UInt64 = recovering ? 500_000_000 : 1_500_000_000
        if projectionReady, streaming, recovering || profile == .legacy, let videoLink = channels[2],
           drainingVideo ? videoLink.pendingBytes == 0 : videoLink.pendingBytes <= skipPendingBytes,
           // A periodic refresh is optional; avoid injecting a large IDR into a slow write.
           // Decoder recovery still uses the existing pending-byte and age gates.
           (drainingVideo || waitingForKeyframe || videoLink.oldestVideoWrite.map { $0 + .milliseconds(50) >= tickTime } != false),
           now - lastKeyframeRequest.uptimeNanoseconds >= keyframeInterval {
            requestKeyframe(nil)
        }
    }

    private func requestKeyframe(_ reason: String?) {
        lastKeyframeRequest = .now()
        onKeyframeRequest?(reason ?? CWL("定期刷新"))
    }

    func retireStalledAuxiliaryChannels() -> [Int] {
        let stalled = channels.values.filter { (3...7).contains($0.channel) && $0.stalled }
        var retired: [Int] = []
        for link in stalled {
            let evidence = link.stallEvidence
            if detachAudioLink(link) {
                log?("CarLife audio write stalled: channel=\(link.channel), \(evidence)")
                retired.append(link.channel)
            }
        }
        return retired
    }

    var stalledVideoLink: Link? {
        guard let link = channels[2], link.stalled else { return nil }
        return link
    }

    func transportFailure() -> String? {
        if channels[1]?.stalled == true { return CWL("车机控制连接写入超时") }
        if !authenticated, DispatchTime.now().uptimeNanoseconds - createdAt.uptimeNanoseconds >= 30_000_000_000 {
            log?("CarLife authentication timeout evidence: deviceSent=\(deviceSent) challengeAnswered=\(authAnswered) resultAccepted=\(authAccepted) deferredINIT=\(pendingVideoInit != nil); no media authorized")
            return CWL("车机认证超时")
        }
        return nil
    }

    @discardableResult
    private func send(_ channel: Int, _ id: Int, _ payload: Data = Data(),
                      onWrite: ((Bool) -> Void)? = nil) -> Bool {
        guard active, let link = channels[channel] else { return false }
        do {
            let message = try crypto.transform(CarLifeMessage(channel: channel, id: id, payload: payload), encrypt: true)
            link.write(try CarLifeFraming.encode(message), videoPicture: channel == 2 && id == 131073, onWrite: onWrite)
            lastSent = .now()
            return true
        } catch {
            log?(CWL("发送失败：{1}", [String(describing: error.localizedDescription)])); return false
        }
    }

    /// Unencrypted video can be assembled directly into its final wire buffer.
    /// Negotiated encryption must still transform the contiguous payload using
    /// the existing crypto and framing path (including padding/length checks).
    private func sendVideo(headers: [Data], pictures: ArraySlice<Data>, payloadBytes: Int,
                           onWrite: ((Bool) -> Void)? = nil) -> Bool {
        guard active, let link = channels[2] else { return false }
        if crypto.active {
            var payload = Data(capacity: payloadBytes)
            CarLifeFraming.appendVideoUnits(headers: headers, pictures: pictures, to: &payload)
            return send(2, 131073, payload, onWrite: onWrite)
        }
        do {
            let wire = try CarLifeFraming.encodeVideo(headers: headers, pictures: pictures, payloadBytes: payloadBytes)
            link.write(wire, videoPicture: true, onWrite: onWrite)
            lastSent = .now()
            return true
        } catch {
            log?(CWL("发送失败：{1}", [String(describing: error.localizedDescription)])); return false
        }
    }

    // MARK: Input

    /// Action (low byte): 0 down, 1 up, 2 move, 3 cancel, 5 pointer down, 6 pointer up (index in bits 8–15).
    private func touch(_ payload: Data, raw: Bool) throws {
        let capture = ProjectionTouchCapture()
        var contacts: [(id: Int, x: Int, y: Int)] = []
        let action: Int
        if raw {
            let bytes = [UInt8](payload)
            try require(bytes.count >= 4 && (bytes.count - 4) % 5 == 0 && (bytes.count - 4) / 5 <= 10, "invalid_touch")
            action = Int(Int32(bitPattern: UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])))
            var offset = 4
            while offset < bytes.count {
                contacts.append((Int(bytes[offset]), Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]),
                                 Int(bytes[offset + 3]) << 8 | Int(bytes[offset + 4])))
                offset += 5
            }
        } else {
            let proto = try CarLifeProto(parsing: payload)
            guard let value = proto.number(1) else { throw CarLifeError.protocolViolation("invalid_touch") }
            action = Int(truncatingIfNeeded: value)
            if let x = proto.number(2), let y = proto.number(3) { contacts.append((0, Int(x), Int(y))) }
            else { try require([1, 3, 6].contains(action & 255), "invalid_touch") }
            let px = Int(proto.number(4) ?? 0), py = Int(proto.number(5) ?? 0)
            if px != 0 || py != 0 { contacts.append((1, px, py)) }
        }
        let masked = action & 255
        try require([0, 1, 2, 3, 5, 6].contains(masked), "invalid_touch")
        let raster = videoGeometry.announced
        guard raster.width > 0, raster.height > 0 else { releaseTouches(); return }
        // INIT is the peer's input coordinate contract. SPS alone cannot tell
        // whether its renderer stretches or letterboxes the picture. Keep the
        // announced space until a genuine INIT, but never clamp invalid input
        // into a new edge press. Preserve the historical inclusive endpoint.
        func point(_ c: (id: Int, x: Int, y: Int)) -> TouchPoint? {
            guard (0...9).contains(c.id), (0...raster.width).contains(c.x),
                  (0...raster.height).contains(c.y) else { return nil }
            return TouchPoint(id: c.id, x: Double(c.x) / Double(raster.width), y: Double(c.y) / Double(raster.height))
        }
        var seen = Set<Int>()
        let valid = contacts.filter { seen.insert($0.id).inserted }.compactMap(point)
        let held = Set(touches.map(\.id))
        func moveHeld() {
            for contact in valid where held.contains(contact.id) {
                if let index = touches.firstIndex(where: { $0.id == contact.id }) { touches[index] = contact }
            }
        }
        switch masked {
        case 1, 3:
            // Never create a contact on release/cancel, even with invalid input.
            moveHeld()
            if masked == 1, !touches.isEmpty { onTouches?(touches, capture) }
            touches.removeAll()
        case 6:
            let releasedIndex = (action >> 8) & 255
            let releasedID = contacts.indices.contains(releasedIndex) ? contacts[releasedIndex].id
                : touches.indices.contains(releasedIndex) ? touches[releasedIndex].id : nil
            moveHeld()
            if let releasedID {
                if held.contains(releasedID) {
                    onTouches?(touches, capture)
                    touches.removeAll { $0.id == releasedID }
                }
            } else {
                // A malformed pointer-up must not leave a contact permanently held.
                touches.removeAll()
            }
        case 0, 5:
            // A fresh DOWN may acquire valid contacts. Indexed raw pointer-down
            // admits only the new target and held contacts. Keep the legacy
            // protobuf explicit DOWN snapshot; its optional second contact does
            // not establish an Android pointer-index contract.
            if masked == 0 || !raw { touches = valid }
            else {
                let index = (action >> 8) & 255
                let newID = contacts.indices.contains(index) ? contacts[index].id : nil
                touches = valid.filter { held.contains($0.id) || $0.id == newID }
            }
        default:
            // A MOVE is a snapshot of already accepted contacts only. Leaving
            // the announced raster releases that finger; re-entry needs DOWN.
            touches = valid.filter { held.contains($0.id) }
        }
        onTouches?(touches, capture)
    }

    private func releaseTouches() {
        guard !touches.isEmpty else { return }
        touches.removeAll(); onTouches?([], ProjectionTouchCapture(isSynthetic: true))
    }

    /// Android key codes are the only mapping this transport supplies; unknown keys stay local.
    private static func control(forKey code: Int64) -> CarPlayControl? {
        switch code {
        // CarLife CommonParams.KEYCODE_* values from table 10.6-1.
        case 2, 3, 5, 6: .hookSwitch
        case 4: .back
        case 14: .back
        case 15: .previous
        case 16: .next
        case 19: .knobPrevious
        case 20: .select
        case 21, 23: .knobPrevious
        case 22, 24: .knobNext
        case 30: .home
        case 31, 32: .playPause
        case 33: .siri
        case 85: .playPause
        case 87: .next
        case 88: .previous
        case 126, 127: .playPause
        case 231: .siri
        default: nil
        }
    }

    func close(reason: String) {
        guard active else { return }
        if callMicUnavailable != nil { loseCallMic(reason: "CarLife 会话结束") }
        else if let voiceOwner { stopVoice(owner: voiceOwner) }
        active = false
        outputPictures.reset()
        pendingPeerFeatures = nil
        pendingVideoInit = nil
        let completedWrites = framesWriteLock.withLock { framesWriteCompleted }
        log?(CWL("会话结束：{1}（已提交 {2} 帧，TCP写入完成 {3} 帧）", [
            String(describing: reason), String(describing: framesSubmitted), String(describing: completedWrites)
        ]))
        channels.values.forEach { $0.connection.cancel() }
        channels.removeAll()
        releaseTouches()
    }
}

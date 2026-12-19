import AVFoundation

/// Host-only one-shot permission for queued auxiliary activation. Canceling before
/// the native queue claims the ticket skips the AVAudioSession call entirely.
/// Once claimed, the call may finish; the owner must still validate completion
/// and release its lease on the shared queue. Never hold this lock across an API call.
final class AuxiliaryAudioActivationTicket {
    private let lock = NSLock()
    private var pending = true

    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard pending else { return false }
        pending = false
        return true
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        pending = false
    }
}

/// PiP and the silent player share one snapshot for the provider's idle check.
/// Separate counters can both appear empty during an overlapping lease handoff.
final class AuxiliaryAudioLease {
    private static let lock = NSLock()
    private static var count = 0
    private var isOwned = false

    static var isHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return count > 0
    }

    func acquire() {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard !isOwned else { return }
        isOwned = true
        Self.count += 1
    }

    func release() {
        Self.lock.lock()
        guard isOwned else {
            Self.lock.unlock()
            return
        }
        isOwned = false
        Self.count -= 1
        let becameIdle = Self.count == 0
        Self.lock.unlock()

        guard becameIdle else { return }
        #if os(iOS)
        // Check again on the render queue in case another owner acquired a lease.
        // Preserve the loopback override across projection stream replacements.
        ProjectionAudioSession.renderQueue.async {
            ProjectionAudioSession.deactivateSessionIfIdle(holdsBackgroundAudioSession: { AuxiliaryAudioLease.isHeld })
        }
        #endif
    }

    deinit { release() }
}

/// Silent playback is auxiliary work, not media that can ignore the system's resume decision.
/// A denial remains latched until a new interruption explicitly permits resumption or a new
/// keep-alive request is created; watchdog and route notifications cannot defeat it.
private struct BackgroundAudioResumeGate {
    enum EndDecision: Equatable { case ignore, resume, suspend }
    private enum State: Equatable { case allowed, interrupted, suppressed }
    private var state = State.allowed
    var mayRevive: Bool { state == .allowed }
    mutating func began() {
        state = .interrupted
    }
    mutating func ended(shouldResume: Bool) -> EndDecision {
        guard state == .interrupted else { return .ignore }
        state = shouldResume ? .allowed : .suppressed
        return shouldResume ? .resume : .suspend
    }
}

/// Keeps CarWithin running after the user leaves the app or locks the phone.
///
/// iOS suspends a backgrounded app about 10 seconds after it stops doing declared background
/// work, which kills the CarPlay session, the browser receiver and every socket. CarPlay audio
/// only runs while the iPhone actually plays sound, and Picture in Picture is not shown on the
/// lock screen. Looping silent audio counts as playback for the `audio` background mode.
///
/// It starts in the foreground before requesting CarPlay and stays active for the session.
/// Waiting for the app to resign active can fail once the virtual CarAudio route is selected.
/// It uses `AVAudioPlayer` rather than a second
/// `AVAudioEngine`: an extra engine that restarted on configuration changes stalled every CarPlay
/// audio stream SETUP for ~8 s and broke the connection. It never changes an audio session
/// category that CarPlay audio or PiP has already chosen.
///
/// The shared audio session is the weak point: when the last CarPlay audio stream ends (a
/// navigation prompt, paused music) `CarPlayAudio` used to deactivate the session, which also
/// stopped this player, and the app was suspended ~10 s later. `CarPlayAudio` now checks
/// the shared auxiliary lease before deactivating, and a watchdog restarts the player if anything
/// else stops it.
final class BackgroundKeepAlive {
    private var player: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var watchdog: Timer?
    private var restarts = 0
    private var resumeGate = BackgroundAudioResumeGate()
    private var observerGeneration = UUID()
    private var recoveryTicket: AuxiliaryAudioActivationTicket?
    private let audioLease = AuxiliaryAudioLease()
    /// The owner has requested keep-alive. Does not imply iOS is actually playing during
    /// an interruption; keep the request alive so lifecycle retries cannot bypass the gate.
    private(set) var isRunning = false
    var onLog: ((String) -> Void)?

    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        isRunning = true; restarts = 0
        resumeGate = BackgroundAudioResumeGate()
        audioLease.acquire()
        observerGeneration = UUID()
        let generation = observerGeneration
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
                DispatchQueue.main.async { [weak self] in
                    guard self?.observerGeneration == generation else { return }
                    guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                          let type = AVAudioSession.InterruptionType(rawValue: raw),
                          let self, self.isRunning else { return }
                    if type == .began {
                        self.resumeGate.began()
                        self.cancelRecovery()
                        return
                    }
                    guard type == .ended else { return }
                    let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                    switch self.resumeGate.ended(shouldResume: options.contains(.shouldResume)) {
                    case .ignore: break
                    case .resume:
                        self.audioLease.acquire()
                        self.revive(reason: CWL("音频中断结束"))
                    case .suspend:
                        // Do not restart auxiliary audio when iOS advises against resuming.
                        if self.player?.isPlaying == true { self.player?.pause() }
                        self.audioLease.release()
                        self.onLog?(CarWithinLanguage.isEnglish
                            ? "Background keep-alive suspended: iOS did not permit automatic audio resume."
                            : "后台保持已暂停：iOS 未允许自动恢复音频。")
                    }
                }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard self?.observerGeneration == generation else { return }
                    // Every player is invalid after a media services reset; build a new one.
                    self?.cancelRecovery()
                    self?.player = nil
                    self?.revive(reason: CWL("系统媒体服务重置"))
                }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] note in
                DispatchQueue.main.async { [weak self] in
                    guard self?.observerGeneration == generation else { return }
                    guard let self, self.isRunning else { return }
                    let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
                    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
                    self.onLog?("Audio route change: reason=\(reason), outputs=\(outputs)")
                    guard self.player?.isPlaying != true else { return }
                    self.revive(reason: CWL("音频路由变化"))
                }
            }
        ]
        // Observe before activating: a synchronous system call can generate an interruption.
        // The main-queue generation guard will discard any such callbacks if setup fails.
        guard play(reason: nil) else {
            retireRequest()
            return false
        }
        // Catches every other way the player can be stopped (session deactivated, category change).
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.observerGeneration == generation, self.isRunning,
                  self.player?.isPlaying != true else { return }
            self.revive(reason: CWL("检测到静音播放已停止"))
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
        onLog?(CWL("后台保持已开启"))
        return true
    }

    func stop() {
        guard isRunning else { return }
        retireRequest()
        onLog?(CWL("后台保持已关闭"))
    }

    private func retireRequest() {
        isRunning = false
        observerGeneration = UUID()
        cancelRecovery()
        resumeGate = BackgroundAudioResumeGate()
        watchdog?.invalidate(); watchdog = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        player?.stop()
        player = nil
        // Keep the lease until playback is actually stopped.
        audioLease.release()
    }

    private func cancelRecovery() {
        recoveryTicket?.cancel()
        recoveryTicket = nil
    }

    private func revive(reason: String) {
        guard isRunning, resumeGate.mayRevive, player?.isPlaying != true,
              recoveryTicket == nil else { return }
        audioLease.acquire()
        restarts += 1
        let generation = observerGeneration
        let ticket = AuxiliaryAudioActivationTicket()
        recoveryTicket = ticket
        // Watchdog, route and reset callbacks run on main. Coalesce their recovery
        // requests and never wait on engine teardown from these lifecycle callbacks.
        ProjectionAudioSession.renderQueue.async { [weak self] in
            guard ticket.claim() else { return }
            let result = Result<Void, Error> {
                try ProjectionAudioSession.activateAuxiliaryPlayback(ensureMixing: true)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.observerGeneration == generation,
                      self.recoveryTicket === ticket else { return }
                self.recoveryTicket = nil
                guard self.isRunning, self.resumeGate.mayRevive else { return }
                let ok: Bool
                do {
                    // The system may have resumed the player while activation was queued.
                    if self.player?.isPlaying == true {
                        ok = true
                    } else {
                        try result.get()
                        ok = try self.startPlayer(reason: reason)
                    }
                } catch {
                    ok = false
                }
                if !ok {
                    // A failed retry is not active playback. Keep the request, not a
                    // stranded session lease; the next permitted retry will reacquire it.
                    self.player?.stop()
                    self.player = nil
                    self.audioLease.release()
                }
                // Log the first few and then every 10th so a flapping session cannot flood the log.
                if self.restarts <= 3 || self.restarts % 10 == 0 {
                    self.onLog?(ok ? CWL("后台保持已恢复（{1}，第 {2} 次）", [String(describing: reason), String(describing: self.restarts)]) : CWL("后台保持恢复失败（{1}）", [String(describing: reason)]))
                }
            }
        }
    }

    private func play(reason: String?) -> Bool {
        do {
            let session = AVAudioSession.sharedInstance()
            if reason == nil {
                onLog?(CWL("后台保持准备：类别 {1}，模式 {2}，选项 {3}，路由 {4}", [String(describing: session.category.rawValue), String(describing: session.mode.rawValue), String(describing: session.categoryOptions.rawValue), String(describing: session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ","))]))
            }
            // Initial start must attest actual playback before callers select a
            // projection route or decide whether background continuation is possible.
            try ProjectionAudioSession.renderQueue.sync {
                try ProjectionAudioSession.activateAuxiliaryPlayback(ensureMixing: true)
            }
            return try startPlayer(reason: reason)
        } catch {
            if reason == nil { onLog?(CWL("后台保持开启失败：{1}", [String(describing: error.localizedDescription)])) }
            return false
        }
    }

    private func startPlayer(reason: String?) throws -> Bool {
        let player = try player ?? AVAudioPlayer(data: Self.silentWAV)
        player.numberOfLoops = -1
        player.volume = 0
        self.player = player
        guard player.play() else {
            self.player = nil
            if reason == nil {
                let session = AVAudioSession.sharedInstance()
                onLog?(CWL("后台保持开启失败：系统拒绝播放（类别 {1}，模式 {2}，选项 {3}，路由 {4}）", [String(describing: session.category.rawValue), String(describing: session.mode.rawValue), String(describing: session.categoryOptions.rawValue), String(describing: session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ","))]))
            }
            return false
        }
        return true
    }

    /// One second of 8 kHz mono 16-bit silence.
    private static let silentWAV: Data = {
        let rate: UInt32 = 8_000, samples = rate
        let dataBytes = samples * 2
        var wav = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); wav.append(contentsOf: Array("WAVE".utf8))
        wav.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        wav.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        wav.append(Data(count: Int(dataBytes)))
        return wav
    }()

    deinit { stop() }
}

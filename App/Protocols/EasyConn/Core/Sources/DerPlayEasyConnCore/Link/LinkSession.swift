// SPDX-License-Identifier: AGPL-3.0-or-later
// Ported from OpenCfMoto (Android) EasyConnProber.kt (start, discoverAndProbe, probeTarget,
// spawnAccept, onAllConnectionsClosed, readLoop, mediaLoop, startCtrlHeartbeat,
// startHeartbeatLog) and AndroidAutoService.kt (watchdog)
//
// One link session (created by `EasyConnLink.start()`, destroyed by `stop()`). Every task it
// spawns is registered and cancelled on shutdown; every socket/listener is closed; callbacks to the
// owner carry the session generation so a stale session can never touch a new one.
// Locking: one NSLock (`withLock`), never held across an `await`. Lock order: session → owner.

import Foundation

// Scope the shared type-4 lane rule to generic relays. Never infer a call from audio format.
struct WiFiAudioLaneAdmission {
    // A delayed ACK pump must not consume or reconfigure a newer generic lane.
    static func acknowledgementPumpAllowed(expected: UInt32?, current: UInt32?,
                                          confirmed: Bool, failed: Bool, retiring: Bool) -> Bool {
        guard let expected else { return true }
        return current == expected && confirmed && !failed && !retiring
    }

    // Recheck the idle deadline under the same lock that commits STOP.
    static func idleExpired(now: UInt64, lastPCM: UInt64, confirmed: Bool) -> Bool {
        now >= lastPCM && now - lastPCM >= (confirmed ? 350_000_000 : 1_500_000_000)
    }

    static func programBlocked(protect: Bool, type: Int, telephony: Bool, activeTelephony: Bool) -> Bool {
        protect && type == 4 && !telephony && activeTelephony
    }
}

final class LinkSession: @unchecked Sendable {
    private final class Connection: @unchecked Sendable {
        let id: Int
        let stream: any ByteStream
        let port: UInt16
        let isControl: Bool
        /// The peer's address (`LinkPeerHost.normalize`), checked against the dash candidates.
        let peer: String
        /// Serializes the reply path and the heartbeat task on this socket.
        let writeLock: LinkWriteLock
        /// Guarded by the session lock.
        var heartbeat: Task<Void, Never>?
        var controlChannel: PxcChannel?
        var audioPeerReady = false
        var reportedMicAdmission: Bool?
        var buttonSequence = PxcButtonSequence()
        init(id: Int, stream: any ByteStream, port: UInt16, isControl: Bool, peer: String,
             trackControlWrites: Bool) {
            self.id = id
            self.stream = stream
            self.port = port
            self.isControl = isControl
            self.peer = peer
            self.writeLock = LinkWriteLock(trackControlWrites: trackControlWrites)
        }
    }

    /// Outcome of registering an accepted socket.
    private enum Registration {
        case accepted(Connection)
        /// The peer is not the dash (SEC-3): closed, the accept loop goes on.
        case rejected(host: String?)
        /// The session is shutting down: the accept loop ends.
        case dead
    }

    /// `denied`: a probe's connect() was dropped by the system (no evidence that Local Network access
    /// works); `blocked`: the same, while this session proved access works (review POSIX-2).
    private enum DiscoveryResult { case accepted, notFound, denied, blocked, aborted }

    static let controlPort: UInt16 = 10922
    static let mediaControlPort: UInt16 = 10921
    static let mediaDataPort: UInt16 = 10920
    /// Creation order of the listeners (Android `LISTEN_PORTS`).
    static let listenPorts: [UInt16] = [controlPort, mediaControlPort, mediaDataPort]

    let generation: UInt64
    private weak var owner: EasyConnLink?
    private let config: LinkConfiguration
    private let options: LinkOptions
    private let timings: LinkTimings
    private let network: NetworkProvider
    private let frameSource: VideoFrameSource
    private let discovery: DashDiscovery?
    private let injectedGateway: String?
    private let clock: MonotonicClock
    let context: LinkSessionContext
    let stats: LinkStatsTracker
    // Set once at the end of init (they capture `self` weakly), read-only afterwards.
    private var touchFilterStorage: GhostTouchFilter?
    private var probeClientStorage: DashProbeClient?

    private let lock = NSLock()
    private var alive = true
    private var state: LinkState = .idle
    private var tasks: [Int: Task<Void, Never>] = [:]
    private var nextTaskId = 0
    private var listeners: [UInt16: any StreamListener] = [:]
    private var connections: [Int: Connection] = [:]
    private var nextConnectionId = 0
    private struct WiFiAudio {
        let connectionID: Int
        let source: UUID
        let sampleRate: Int
        let channels: Int
        let started: UInt64
        let token: UInt32
        let peer: String
        let attemptedChannels: Set<String>
        let isCurrent: @Sendable () -> Bool
        let telephony: Bool
        var lastPCM: UInt64
        var nextWriteAt: UInt64 = 0
        var retiring = false
        var stopCommitted = false
        var confirmed = false
        var pending = Data()
        var writing = false
        // Single retiring type-1 writer waiter; accessed only under the session lock.
        var navigationWriterWaiter: CheckedContinuation<UInt64?, Never>? = nil
        var failed = false
        var sent = false
        var chunkBytes: Int { sampleRate / 50 * channels * 2 }
    }
    private struct WiFiAudioWindow {
        var started: UInt64
        var lastInput: UInt64 = 0
        var lastWrite: UInt64 = 0
        var inputGap: UInt64 = 0
        var writeGap: UInt64 = 0
        var lockWait: UInt64 = 0
        var writeDuration: UInt64 = 0
        var inputFrames = 0
        var writtenFrames = 0
        var peakPending = 0
        var drops: [String: Int] = [:]

        mutating func finishWrite(frames: Int, now: UInt64, lockWait: UInt64 = 0, writeDuration: UInt64 = 0) {
            if lastWrite != 0, now >= lastWrite { writeGap = max(writeGap, now - lastWrite) }
            self.lockWait = max(self.lockWait, lockWait)
            self.writeDuration = max(self.writeDuration, writeDuration)
            lastWrite = max(lastWrite, now)
            writtenFrames += frames
        }

        func summary(type: Int) -> String {
            let reasons = drops.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ",")
            return "EasyConn PCM type=\(type) framesIn=\(inputFrames) tcpFrames=\(writtenFrames) inputGapMaxMs=\(inputGap / 1_000_000) tcpGapMaxMs=\(writeGap / 1_000_000) lockWaitMaxMs=\(lockWait / 1_000_000) tcpWriteMaxMs=\(writeDuration / 1_000_000) pendingMaxFrames=\(peakPending) dropFrames=[\(reasons)]"
        }
    }
    // The format and source can change when CarPlay replaces its audio stream.
    private var wifiAudioWindows: [Int: WiFiAudioWindow] = [:]
    private var wifiAudio: [Int: WiFiAudio] = [:]
    private var wifiAudioToken: UInt32 = 0

    /// Snapshot of acknowledged local PCM channel configurations, not peer capability.
    func confirmedWiFiAudioChannels() -> [Int: Int] {
        let current = withLock { () -> [Int: WiFiAudio] in
            guard alive else { return [:] }
            return wifiAudio.filter { _, audio in
                audio.confirmed && !audio.failed && !audio.retiring && connections[audio.connectionID] != nil
            }
        }
        // The upstream lifetime check may acquire owner locks. Never call it under the session lock.
        return current.filter { $0.value.isCurrent() }.mapValues { $0.channels }
    }

    private final class CarRecording: @unchecked Sendable {
        let id = UUID()
        let peer: String
        let commandConnection: Int
        let dataConnection: Int
        let frameBytes: Int
        let token: UInt32
        let receive: (Data) -> Void
        let unavailable: () -> Void
        var requested = false
        var receivedPCM = false
        var acknowledged = false
        var retiring = false
        var lastPacket = DispatchTime.now().uptimeNanoseconds
        var pending = Data()

        init(command: Connection, data: Connection, rate: Int, token: UInt32,
             receive: @escaping (Data) -> Void, unavailable: @escaping () -> Void) {
            peer = command.peer
            commandConnection = command.id
            dataConnection = data.id
            frameBytes = rate / 50 * 2
            self.token = token
            self.receive = receive
            self.unavailable = unavailable
        }
    }
    private var carRecording: CarRecording?
    private var carRecordingToken: UInt32 = 0
    private var auxStreams: [ObjectIdentifier: any ByteStream] = [:]
    private var everConnected = false
    private var reconnectAttempts = 0
    private var reprobing = false
    private var discovering = false
    private var probeAttemptCounter = 0
    /// A probe was accepted since the last (re)probe started (Android `probed`; logs only).
    private var probeAccepted = false
    private var lastRecoveryAt: TimeInterval = -.infinity
    private var mediaConnectionCount = 0
    private var mediaActive = false
    private var gatewayCandidates: [String] = []
    private var lastAcceptedEndpoint: (host: String, port: UInt16)?
    /// Hosts allowed to connect back (SEC-3): the dash candidates of this session plus every host
    /// that accepted a probe (gateway, Bonjour result, scanned port). Normalized.
    private var allowedPeers: Set<String> = []
    /// Hosts that spoke the PXC control handshake on :10922 (a channel select or CLIENT_INFO) in
    /// this session: only they are served video frames on the media plane.
    private var controlPeers: Set<String> = []
    /// Foreign connections closed so far (the log line is throttled).
    private var rejectedPeers = 0
    /// When the oldest 114 left without a frame since the last frame sent (or reconnect) was
    /// given up (`.pullMissed`): the watchdog's "never got a first frame" check (MP-1).
    private var firstUnansweredPullAt: TimeInterval?
    /// Local Network access works in this session: the Bonjour browse listed the dash (iOS delivers
    /// results only with access) or a probe's TCP connect went through. A later EHOSTUNREACH from
    /// connect() is then a VPN / data rule / filter, not privacy (review POSIX-2).
    private var localNetworkProven = false
    /// What the current discovery run saw, for its failure summary (review LOG-1).
    private var tally = DiscoveryTally()
    /// Log lines produced while holding `lock` (flushed by `withLock`).
    private var pendingLogs: [String] = []

    init(generation: UInt64, owner: EasyConnLink, configuration: LinkConfiguration, options: LinkOptions,
         network: NetworkProvider, frameSource: VideoFrameSource, signer: HuidSigner, discovery: DashDiscovery?,
         gateway: String?, clock: MonotonicClock, initialProfile: BikeProfile) {
        self.generation = generation
        self.owner = owner
        config = configuration
        self.options = options
        timings = options.timings
        self.network = network
        self.frameSource = frameSource
        self.discovery = discovery
        injectedGateway = gateway
        self.clock = clock
        context = LinkSessionContext(phone: configuration.phone, signer: signer, initialProfile: initialProfile,
                                     profileOverride: configuration.profileOverride,
                                     forceTouch: configuration.forceTouchscreen, forceNonTouch: options.forceNonTouch,
                                     timeSyncForcePhone: options.timeSyncForcePhone, clock: clock,
                                     wallClockMillis: options.wallClockMillis, timeZone: options.timeZone,
                                     initialCanvas: LinkSession.initialCanvas(configuration.learnedCanvas))
        stats = LinkStatsTracker(clock: clock, window: options.timings.statsWindow)
        touchFilterStorage = GhostTouchFilter(configuration: options.ghostFilter, clock: clock,
                                              scheduler: options.touchScheduler ?? DispatchTouchStitchScheduler(),
                                              tag: ":\(LinkSession.mediaControlPort)") { [weak self] touch in
            self?.deliverTouch(touch)
        }
        probeClientStorage = DashProbeClient(
            network: network, connectTimeout: options.timings.probeConnectTimeout,
            readTimeout: options.timings.probeReadTimeout,
            track: { [weak self] stream in self?.trackAux(stream) ?? false },
            untrack: { [weak self] stream in self?.untrackAux(stream) })
    }

    /// The canvas assumed before the first REQ 16: the learned one (rounded) if plausible, else
    /// Android's 800×384 default. REQ 16 always overrides it.
    static func initialCanvas(_ learned: VideoCanvas?) -> VideoCanvas {
        VideoCanvas.expectedSessionCanvas(learned: learned)
    }

    private var touchFilter: GhostTouchFilter { touchFilterStorage! }
    private var probeClient: DashProbeClient { probeClientStorage! }

    /// Synchronous critical section (safe to call from async code: never spans an `await`).
    /// Log lines queued inside are emitted after unlocking (Log subscribers run synchronously and
    /// must never be able to re-enter the session while its lock is held).
    private func withLock<R>(_ body: () throws -> R) rethrows -> R {
        lock.lock()
        let result: R
        do {
            result = try body()
        } catch {
            let logs = pendingLogs
            pendingLogs.removeAll()
            lock.unlock()
            logs.forEach { Log.i("LINK", $0) }
            throw error
        }
        let logs = pendingLogs
        pendingLogs.removeAll()
        lock.unlock()
        logs.forEach { Log.i("LINK", $0) }
        return result
    }

    // MARK: Lifecycle

    func begin() {
        spawn { [self] in await self.run() }
    }

    func shutdown() {
        let snapshot: (tasks: [Task<Void, Never>], listeners: [any StreamListener], connections: [Connection],
                       aux: [any ByteStream], hadMedia: Bool, recording: CarRecording?)? = withLock {
            guard alive else { return nil }
            alive = false
            cancelNavigationWriterWaitLocked()
            defer {
                tasks.removeAll()
                listeners.removeAll()
                connections.removeAll()
                auxStreams.removeAll()
                mediaActive = false
                mediaConnectionCount = 0
                carRecording = nil
            }
            return (Array(tasks.values), Array(listeners.values), Array(connections.values),
                    Array(auxStreams.values), mediaActive, carRecording?.retiring == false ? carRecording : nil)
        }
        guard let s = snapshot else { return }
        s.recording?.unavailable()
        s.tasks.forEach { $0.cancel() }
        s.listeners.forEach { $0.close() }
        for c in s.connections {
            c.heartbeat?.cancel()
            c.stream.close()
        }
        s.aux.forEach { $0.close() }
        touchFilter.reset()
        if s.hadMedia { frameSource.mediaStopped() }
    }

    var isAlive: Bool { withLock { alive } }

    /// Alive and no bike socket connected (probing is only useful then).
    private var canProbe: Bool { withLock { alive && connections.isEmpty } }

    @discardableResult
    private func spawn(_ body: @escaping @Sendable () async -> Void) -> Bool {
        withLock {
            guard alive else { return false }
            let id = nextTaskId
            nextTaskId += 1
            tasks[id] = Task { [weak self] in
                await body()
                self?.taskFinished(id)
            }
            return true
        }
    }

    private func taskFinished(_ id: Int) {
        withLock { tasks[id] = nil }
    }

    private func trackAux(_ s: any ByteStream) -> Bool {
        withLock {
            guard alive else { return false }
            auxStreams[ObjectIdentifier(s)] = s
            return true
        }
    }

    private func untrackAux(_ s: any ByteStream) {
        withLock { auxStreams[ObjectIdentifier(s)] = nil }
    }

    // MARK: State

    /// Call with `lock` held.
    private func setStateLocked(_ s: LinkState) {
        guard alive, state != s else { return }
        state = s
        pendingLogs.append("[state] \(s)")
        owner?.sessionStateChanged(s, generation: generation)
    }

    private func setState(_ s: LinkState) {
        withLock { setStateLocked(s) }
    }

    /// Call with `lock` held.
    private func failLocked(_ f: LinkFailure) {
        lastRecoveryAt = clock.now()
        setStateLocked(.failed(f))
    }

    // MARK: Run

    private func run() async {
        setState(.startingServers)
        let addresses = options.interfaceProvider()
        Log.i("LINK", "---- environment ----")
        Log.i("LINK", "interfaces: \(addresses.map(\.description).joined(separator: ", "))")
        Log.i("LINK", "---------------------")
        // 1. Addresses: phone IPv4 on the bike Wi-Fi and the ordered dash candidates.
        let local: InterfaceAddress?
        if let configured = config.localHost {
            local = addresses.first { $0.ipv4 == configured }
                ?? InterfaceAddress(name: "configured", ipv4: configured, netmask: "255.255.255.0")
        } else {
            local = InterfaceAddresses.pickBikeIPv4(from: addresses, interfaceName: options.wifiInterfaceName,
                                                     subnetHint: config.dashHost ?? injectedGateway)
        }
        let candidates = InterfaceAddresses.gatewayCandidates(dashHost: config.dashHost, injectedGateway: injectedGateway,
                                                              local: local)
        guard local != nil || config.dashHost != nil || injectedGateway != nil, let primary = candidates.first else {
            Log.e("LINK", "could not resolve our IPv4 on the bike network; aborting")
            withLock { setStateLocked(.failed(.noWifiAddress)) }
            return
        }
        withLock {
            gatewayCandidates = candidates
            allowedPeers.formUnion(candidates.compactMap(LinkPeerHost.normalize))
        }
        let fallbacks = candidates.count > 1 ? " (fallbacks \(candidates.dropFirst().joined(separator: ", ")))" : ""
        Log.i("LINK", "our IP=\(local?.ipv4 ?? "?")  bike IP=\(primary)\(fallbacks)")

        // 2. Listen on all three ports BEFORE probing.
        for port in LinkSession.listenPorts {
            do {
                let listener = try await network.listen(port: port)
                let ok: Bool = withLock {
                    if alive { listeners[port] = listener }
                    return alive
                }
                if !ok {
                    listener.close()
                    return
                }
            } catch {
                Log.e("LINK", "bind :\(port) failed: \(error)")
                Log.e("LINK", "!! link ports are held by another app (usually the official CFMoto/EasyConnect app). Close it (swipe it away) and reconnect — OpenCfMoto needs ports [10922, 10921, 10920].")
                let (opened, ts): ([any StreamListener], [Task<Void, Never>]) = withLock {
                    setStateLocked(.failed(.portInUse(port)))
                    alive = false
                    defer {
                        listeners.removeAll()
                        tasks.removeAll()
                    }
                    return (Array(listeners.values), Array(tasks.values))
                }
                opened.forEach { $0.close() }
                ts.forEach { $0.cancel() }
                return
            }
        }
        let ls = withLock { listeners }
        Log.i("LINK", "listening on \(local?.ipv4 ?? "*") ports [10922, 10921, 10920] (\(ls.count) open)")
        for port in LinkSession.listenPorts {
            guard let l = ls[port] else { continue }
            spawn { [self] in await self.acceptLoop(port: port, listener: l) }
        }
        spawn { [self] in await self.watchdogLoop() }
        // 3. Discovery + probe; the dash then connects back to the listeners.
        await runDiscovery()
    }

    // MARK: Accept / connections

    private func acceptLoop(port: UInt16, listener initial: any StreamListener) async {
        var listener = initial
        var relistens = 0
        while isAlive {
            let stream: any ByteStream
            do {
                stream = try await listener.accept()
                relistens = 0 // a working listener earns a fresh budget (several suspensions in one ride)
            } catch {
                guard isAlive else { return }
                // A listener dying mid-session (iOS reclaims the sockets of a suspended app) would make
                // every reconnect fail silently: listen again. The dead one still holds the port (a new
                // bind would get EADDRINUSE): close and forget it first (review POSIX-1).
                Log.e("LINK", "[:\(port)] accept ended: \(error)")
                let dead = listener
                dead.close()
                withLock {
                    if let current = listeners[port], current === dead { listeners[port] = nil }
                }
                guard let fresh = await listenAgain(port: port, attempts: &relistens) else { return }
                listener = fresh
                continue
            }
            switch register(stream) {
            case let .accepted(conn):
                if !spawn({ [self] in await self.serve(conn) }) { stream.close() }
            case let .rejected(host):
                // Not the dash (SEC-3): close it and keep accepting — one foreign client must not
                // be able to stop the listener either.
                stream.close()
                let n: Int = withLock {
                    rejectedPeers += 1
                    return rejectedPeers
                }
                if n <= 5 || n % 50 == 0 {
                    Log.w("LINK", "[:\(port)] !! refused a connection from \(host ?? "an unknown address") — not the dash this session probed (#\(n))")
                }
            case .dead:
                stream.close()
                return
            }
        }
    }

    /// Binds `port` again after its listener died: up to 5 tries per death (`attempts`, reset by the
    /// next successful accept), with a growing pause. nil when the session ended or every try failed.
    private func listenAgain(port: UInt16, attempts: inout Int) async -> (any StreamListener)? {
        while attempts < 5 {
            attempts += 1
            guard await LinkIO.sleep(max(0.05, timings.reconnectBackoffBase * Double(attempts))), isAlive else { return nil }
            let fresh: any StreamListener
            do {
                fresh = try await network.listen(port: port)
            } catch {
                Log.e("LINK", "[:\(port)] listening again failed (try \(attempts)/5): \(error)")
                continue
            }
            let ok: Bool = withLock {
                if alive { listeners[port] = fresh }
                return alive
            }
            guard ok else {
                fresh.close()
                return nil
            }
            Log.i("LINK", "[:\(port)] listening again")
            return fresh
        }
        Log.e("LINK", "[:\(port)] !! cannot listen on this port any more — the dash cannot call back on it until the link restarts (Stop, then Connect)")
        return nil
    }

    /// Accounting for an accepted bike socket (Android `spawnAccept`): everConnected, budget reset,
    /// live count, state. Android accepts any peer; the iOS link only accepts the dash (SEC-3): the
    /// session's dash candidates (explicit / NWPath gateway, subnet .1, known dash gateways) and
    /// every host that accepted a probe. A loopback e2e run (fake dash on 127.0.0.1 as the gateway)
    /// passes the same check.
    private func register(_ stream: any ByteStream) -> Registration {
        let peer = LinkPeerHost.normalize(stream.remoteHost)
        let result: Registration = withLock {
            guard alive else { return .dead }
            guard let peer, allowedPeers.contains(peer) else { return .rejected(host: peer) }
            let isControl = stream.localPort == LinkSession.controlPort
            let c = Connection(id: nextConnectionId, stream: stream, port: stream.localPort, isControl: isControl, peer: peer,
                               trackControlWrites: isControl && options.recoverStalledControlWrites)
            nextConnectionId += 1
            connections[c.id] = c
            everConnected = true
            reconnectAttempts = 0 // a fresh connection resets the retry budget
            if !isControl {
                mediaConnectionCount += 1
                mediaActive = true
            }
            switch state {
            case .probing, .awaitingCallback, .reconnecting, .startingServers, .failed:
                // (a live session is only ever .failed for a recoverable reason)
                setStateLocked(isControl ? .handshaking : .awaitingMedia)
            case .handshaking where !isControl:
                setStateLocked(.awaitingMedia)
            default:
                break
            }
            return .accepted(c)
        }
        if case .accepted = result { Log.i("LINK", "[:\(stream.localPort)] <<< bike connected from \(stream.remoteEndpoint)") }
        return result
    }

    /// The peer completed the PXC control handshake on :10922 (channel select / CLIENT_INFO).
    private func markControlPeer(_ peer: String) {
        withLock { _ = controlPeers.insert(peer) }
    }

    /// Whether video frames may be served to `peer` (it spoke the control handshake first, as every
    /// dash family does — control-plane.md §5.5 S4–S9 precede S10).
    private func mayServeFrames(on conn: Connection) -> Bool {
        withLock { alive && connections[conn.id] === conn && controlPeers.contains(conn.peer) }
    }

    private func connectionEnded(_ conn: Connection) {
        let outcome: (stopMedia: Bool, allClosed: Bool, recording: CarRecording?)? = withLock {
            guard connections.removeValue(forKey: conn.id) != nil else { return nil }
            conn.heartbeat?.cancel()
            conn.heartbeat = nil
            if wifiAudio[1]?.connectionID == conn.id { cancelNavigationWriterWaitLocked() }
            wifiAudio = wifiAudio.filter { $0.value.connectionID != conn.id }
            var stopMedia = false
            if !conn.isControl {
                mediaConnectionCount -= 1
                if mediaConnectionCount <= 0, mediaActive {
                    mediaConnectionCount = 0
                    mediaActive = false
                    stopMedia = true
                }
            }
            let recording = carRecording.flatMap { capture in
                capture.commandConnection == conn.id || capture.dataConnection == conn.id ? capture : nil
            }
            return (stopMedia, alive && connections.isEmpty, recording)
        }
        guard let outcome else { return }
        if let recording = outcome.recording { stopCarRecording(recording.id, fallback: true) }
        if outcome.stopMedia {
            context.markMediaPrepared(false)
            frameSource.mediaStopped()
        }
        if outcome.allClosed { onAllConnectionsClosed() }
    }

    private func isOpen(_ conn: Connection) -> Bool {
        withLock { alive && connections[conn.id] != nil }
    }

    private func serve(_ conn: Connection) async {
        if conn.isControl {
            await serveControl(conn)
        } else {
            await serveMedia(conn)
        }
        conn.stream.close()
        connectionEnded(conn)
    }

    func offerWiFiAudio(_ input: Data?, sampleRate: Int, channels: Int, source: UUID, navigation: Bool,
                        telephony: Bool = false, expectedAckToken: UInt32? = nil,
                        isCurrent: @escaping @Sendable () -> Bool) {
        guard isCurrent() else { return }
        let type = navigation ? 1 : 4
        let pcmCommand = navigation ? PxcCmd.wifiAudioTTS : PxcCmd.wifiAudioPCM
        guard let pcm = input else {
            stopWiFiAudio(type: type, source: source)
            return
        }
        guard (navigation ? [8000, 16000, 24000, 32000, 44100, 48000] : [44100, 48000]).contains(sampleRate),
              (1...2).contains(channels), pcm.count <= 16_384, pcm.count.isMultiple(of: channels * 2) else { return }
        let maxPending = sampleRate * channels * 2 * (navigation ? 450 : 750) / 1000
        let now = DispatchTime.now().uptimeNanoseconds
        let job: (Connection, UInt64, PxcFrame)? = withLock {
            guard alive else { return nil }
            if let expectedAckToken {
                let current = wifiAudio[type]
                guard WiFiAudioLaneAdmission.acknowledgementPumpAllowed(expected: expectedAckToken,
                        current: current?.token, confirmed: current?.confirmed == true,
                        failed: current?.failed == true, retiring: current?.retiring == true) else { return nil }
            }
            let frames = pcm.count / (channels * 2)
            var window = wifiAudioWindows[type] ?? WiFiAudioWindow(started: now)
            if !pcm.isEmpty {
                if now >= window.started, now - window.started >= 2_000_000_000 {
                    pendingLogs.append(window.summary(type: type))
                    window = WiFiAudioWindow(started: now, lastInput: window.lastInput, lastWrite: window.lastWrite)
                }
                window.inputFrames += frames
                if window.lastInput != 0, now >= window.lastInput {
                    window.inputGap = max(window.inputGap, now - window.lastInput)
                }
                window.lastInput = now
            }
            defer { wifiAudioWindows[type] = window }
            guard let control = connections.values.filter({ $0.audioPeerReady }).min(by: { $0.id < $1.id }) else {
                window.drops["noChannel", default: 0] += frames
                return nil
            }
            // A delayed program frame cannot take back the lane just because the
            // current call writer is momentarily idle. No format change or fake ACK.
            if WiFiAudioLaneAdmission.programBlocked(protect: options.protectTelephonyLaneFromProgram,
                    type: type, telephony: telephony, activeTelephony: wifiAudio[type]?.telephony == true) {
                window.drops["callOwnsPlayback", default: 0] += frames
                return nil
            }
            // A call takes over the type-4 music lane. A separate source forces a
            // fresh start frame so queued music cannot be heard after the call begins.
            let sameFormat = wifiAudio[type]?.source == source && wifiAudio[type]?.sampleRate == sampleRate &&
                wifiAudio[type]?.channels == channels && wifiAudio[type]?.telephony == telephony
            if var audio = wifiAudio[type], audio.retiring {
                // A second prompt on the same stream can extend a tail that is
                // still playing. Once STOP is committed, use the next start.
                if navigation, sameFormat, audio.confirmed, !audio.failed, !audio.stopCommitted,
                   audio.pending.count + pcm.count <= maxPending {
                    audio.pending.append(pcm)
                    window.peakPending = max(window.peakPending, audio.pending.count / (channels * 2))
                    wifiAudio[type] = audio
                } else {
                    window.drops["retiring", default: 0] += frames
                }
                return nil
            }
            if sameFormat, var audio = wifiAudio[type], !audio.failed, !audio.confirmed,
               now >= audio.started, now - audio.started > 1_500_000_000 {
                audio.failed = true
                wifiAudio[type] = audio
                pendingLogs.append("EasyConn Wi-Fi PCM: no start confirmation (0x20091)")
            }
            if !sameFormat || wifiAudio[type]?.failed == true {
                guard !pcm.isEmpty else { return nil }
                guard wifiAudio[type]?.writing != true || telephony else {
                    window.drops["reconfiguring", default: 0] += frames
                    return nil
                }
                if telephony, wifiAudio[type] != nil {
                    pendingLogs.append("EasyConn Wi-Fi PCM: telephony preempted media queue")
                }
                let attempted = sameFormat ? (wifiAudio[type]?.attemptedChannels ?? []) : []
                let peer = sameFormat ? (wifiAudio[type]?.peer ?? control.peer) : control.peer
                guard attempted.count < 2, !sameFormat || wifiAudio[type]?.confirmed != true else {
                    window.drops["noRetry", default: 0] += frames
                    return nil
                }
                let channelsForPeer = connections.values.filter {
                    guard $0.peer == peer, let channel = $0.controlChannel else { return false }
                    return !attempted.contains(channel.rawValue)
                }.sorted { $0.id < $1.id }
                let preferred = attempted.isEmpty ? channelsForPeer.first(where: { $0.controlChannel == .carData }) : nil
                guard let conn = preferred ?? channelsForPeer.first, let selectedChannel = conn.controlChannel else {
                    window.drops["noChannel", default: 0] += frames
                    return nil
                }
                if !attempted.isEmpty {
                    pendingLogs.append("EasyConn Wi-Fi PCM: trying alternate PXC control connection")
                }
                wifiAudioToken &+= 1
                if wifiAudioToken == 0 { wifiAudioToken = 1 }
                var next = WiFiAudio(connectionID: conn.id, source: source, sampleRate: sampleRate,
                                    channels: channels, started: now, token: wifiAudioToken,
                                    peer: peer, attemptedChannels: attempted.union([selectedChannel.rawValue]),
                                    isCurrent: isCurrent, telephony: telephony, lastPCM: now,
                                    nextWriteAt: now, writing: true)
                if !telephony, pcm.count <= maxPending {
                    next.pending = pcm
                    window.peakPending = max(window.peakPending, frames)
                } else {
                    window.drops[telephony ? "awaitingStart" : "queueFull", default: 0] += frames
                }
                // EasyConn 6.7 and 7.0.1 read these four fields. Type 4 is music, format 3 is signed PCM16 LE.
                let offer = "{\"type\":\(type),\"sampleRate\":\(sampleRate),\"channel\":\(channels),\"format\":3}"
                wifiAudio[type] = next
                return (conn, now, PxcFrame(cmd: PxcCmd.wifiAudioStart, text: offer, token: next.token))
            }
            guard var audio = wifiAudio[type],
                  let conn = connections[audio.connectionID] else { return nil }
            // Buffer program audio while the receiver opens its AudioTrack. A call
            // keeps the original start policy to avoid queuing early private speech.
            guard audio.confirmed || !telephony else {
                window.drops["awaitingStart", default: 0] += frames
                return nil
            }
            // Keep enough audio for short TCP stalls while bounding latency. Calls
            // share the music wire type but use the same bounded media lane.
            guard audio.pending.count + pcm.count <= maxPending else {
                window.drops["queueFull", default: 0] += frames
                return nil
            }
            audio.pending.append(pcm)
            window.peakPending = max(window.peakPending, audio.pending.count / (channels * 2))
            if !pcm.isEmpty { audio.lastPCM = now }
            guard audio.confirmed, !audio.writing, audio.pending.count >= audio.chunkBytes else {
                wifiAudio[type] = audio
                return nil
            }
            let bytes = Data(audio.pending.prefix(audio.chunkBytes))
            audio.pending.removeFirst(audio.chunkBytes)
            audio.writing = true
            wifiAudio[type] = audio
            return (conn, audio.started, PxcFrame(cmd: pcmCommand, payload: bytes))
        }
        if options.eventDrivenNavigationTail, !isCurrent() { retireInvalidWiFiAudio() }
        guard let (conn, attempt, firstFrame) = job else { return }
        if navigation, firstFrame.cmd == PxcCmd.wifiAudioStart {
            retireIdleTTS(source: source, token: firstFrame.token)
        }
        Task { [weak self, weak conn] in
            guard let self, let conn else { return }
            let packetDuration: UInt64 = 20_000_000
            var firstPCM = true
            var nextFrame: PxcFrame? = firstFrame
            while let frame = nextFrame {
                if frame.cmd == pcmCommand {
                    let wait = self.withLock { () -> UInt64? in
                        guard var audio = self.wifiAudio[type], audio.started == attempt,
                              !audio.failed, !audio.retiring || (navigation && audio.confirmed) else { return nil }
                        let now = DispatchTime.now().uptimeNanoseconds
                        if audio.telephony {
                            let due = max(audio.nextWriteAt, now)
                            audio.nextWriteAt = due + packetDuration
                            self.wifiAudio[type] = audio
                            return due - now
                        }
                        // A drained queue approaching a new burst needs a fresh clock.
                        // Resume at the actual write opportunity, without an artificial lead.
                        let late = now > audio.nextWriteAt && now - audio.nextWriteAt > 40_000_000
                        if !audio.sent || (firstPCM && late) {
                            audio.nextWriteAt = now
                        }
                        self.wifiAudio[type] = audio
                        return audio.nextWriteAt > now ? audio.nextWriteAt - now : 0
                    }
                    guard let wait else {
                        self.abortNavigationWriterIfNeeded(type: type, attempt: attempt, frame: frame)
                        break
                    }
                    firstPCM = false
                    if wait > 0 {
                        do { try await Task.sleep(nanoseconds: wait) }
                        catch {
                            self.abortNavigationWriterIfNeeded(type: type, attempt: attempt, frame: frame)
                            break
                        }
                    }
                }
                let lockRequestedAt = DispatchTime.now().uptimeNanoseconds
                await conn.writeLock.acquire()
                let allowed = isCurrent() && self.withLock {
                    guard self.alive, self.connections[conn.id] === conn,
                          let audio = self.wifiAudio[type], audio.started == attempt, !audio.failed else { return false }
                    return !audio.retiring || (navigation && audio.confirmed && frame.cmd == pcmCommand)
                }
                var sent = false
                let writeStartedAt = DispatchTime.now().uptimeNanoseconds
                if allowed {
                    do { try await conn.writeLock.writeAcquired(frame.encoded(), to: conn.stream); sent = true }
                    catch { Log.w("LINK", "EasyConn Wi-Fi PCM write failed: \(error)") }
                }
                let writeFinishedAt = DispatchTime.now().uptimeNanoseconds
                await conn.writeLock.release()
                nextFrame = self.withLock {
                    guard var audio = self.wifiAudio[type], audio.started == attempt else { return nil }
                    if !sent {
                        let discarded = (frame.cmd == pcmCommand ? frame.payload.count : 0) + audio.pending.count
                        self.wifiAudioWindows[type]?.drops["writeDiscard", default: 0] += discarded / (audio.channels * 2)
                        audio.failed = true
                        audio.pending.removeAll()
                    } else if frame.cmd == pcmCommand {
                        if !audio.telephony {
                            // Preserve the sample clock across small delays, with at
                            // most 2× catch-up after a late start or a contended lock.
                            audio.nextWriteAt = max(audio.nextWriteAt + packetDuration,
                                                    writeStartedAt + packetDuration / 2)
                        }
                        self.wifiAudioWindows[type]?.finishWrite(frames: frame.payload.count / (audio.channels * 2),
                            now: writeFinishedAt, lockWait: writeStartedAt - lockRequestedAt,
                            writeDuration: writeFinishedAt - writeStartedAt)
                    }
                    if sent && frame.cmd == PxcCmd.wifiAudioStart {
                        self.pendingLogs.append("EasyConn Wi-Fi PCM: start sent (0x20090) token=\(frame.token) channel=\(String(describing: conn.controlChannel))")
                    }
                    if sent && frame.cmd == pcmCommand && !audio.sent {
                        audio.sent = true
                        self.pendingLogs.append("EasyConn Wi-Fi PCM: first packet written (\(frame.cmdHex))")
                    }
                    let next: PxcFrame?
                    if !audio.retiring && !audio.failed && audio.confirmed && audio.pending.count >= audio.chunkBytes {
                        next = PxcFrame(cmd: pcmCommand, payload: Data(audio.pending.prefix(audio.chunkBytes)))
                        audio.pending.removeFirst(audio.chunkBytes)
                    } else {
                        next = nil
                        audio.writing = false
                    }
                    let waiter = next == nil ? audio.navigationWriterWaiter : nil
                    if next == nil { audio.navigationWriterWaiter = nil }
                    self.wifiAudio[type] = audio
                    // Publish the final clock and state only after the actual write returned
                    // and the connection write lock was released. No peer playback ACK implied.
                    waiter?.resume(returning: audio.failed ? nil : audio.nextWriteAt)
                    return next
                }
            }
        }
    }

    private func acceptWiFiAudioAck(_ frame: PxcFrame, from conn: Connection) {
        let accepted = frame.payload.isEmpty ||
            BikeClientInfo.parse(frame.payload)?.optBoolean("status") == true
        let matched: (Int, WiFiAudio)? = withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            guard conn.controlChannel != nil, let type = wifiAudio.first(where: {
                $0.value.connectionID == conn.id && $0.value.token == frame.token
            })?.key, var audio = wifiAudio[type], !audio.failed, !audio.confirmed, !audio.retiring,
                  now - audio.started <= 1_500_000_000 else { return nil }
            if accepted, type == 4, !audio.telephony, now - audio.started >= 750_000_000 {
                wifiAudioWindows[type]?.drops["startBufferExpired", default: 0] += audio.pending.count / (audio.channels * 2)
                audio.pending.removeAll()
            }
            audio.confirmed = accepted
            audio.failed = !accepted
            wifiAudio[type] = audio
            return (type, audio)
        }
        guard let (type, audio) = matched else { return }
        Log.i("LINK", "EasyConn Wi-Fi PCM: start acknowledgment token=\(frame.token) accepted=\(accepted)")
        let localRole = audio.telephony ? "telephony" : (type == 1 ? "prompt" : "media")
        Log.i("LINK", "EasyConn audio role evidence: local=\(localRole), wireType=\(type), startAccepted=\(accepted); vehicle volume unverified")
        if accepted && !audio.telephony {
            offerWiFiAudio(Data(), sampleRate: audio.sampleRate, channels: audio.channels,
                           source: audio.source, navigation: type == 1,
                           expectedAckToken: options.eventDrivenNavigationTail ? audio.token : nil,
                           isCurrent: audio.isCurrent)
        }
    }

    private func retireIdleTTS(source: UUID, token: UInt32) {
        Task { [weak self] in
            while await LinkIO.sleep(0.35) {
                guard let self else { return }
                let expired = self.withLock { () -> Bool? in
                    guard self.alive, let audio = self.wifiAudio[1], audio.token == token, !audio.retiring else { return nil }
                    let idle = DispatchTime.now().uptimeNanoseconds - audio.lastPCM
                    return idle >= (audio.confirmed ? 350_000_000 : 1_500_000_000)
                }
                guard let expired else { return }
                if expired {
                    // Generic prompts may receive a new PCM buffer between the
                    // timer check and STOP. Commit only if still idle; otherwise
                    // keep this timer alive for the same stream.
                    if self.options.eventDrivenNavigationTail {
                        if self.stopWiFiAudio(type: 1, source: source, token: token, requireIdle: true) { return }
                    } else {
                        self.stopWiFiAudio(type: 1, source: source, token: token)
                        return
                    }
                }
            }
        }
    }

    /// Take only identities and predicates under lock. The predicates may take
    /// owner locks, so evaluate them outside this lock and recheck the token on STOP.
    func retireInvalidWiFiAudio() {
        guard options.eventDrivenNavigationTail else { return }
        let candidates = withLock {
            wifiAudio.map { (type: $0.key, source: $0.value.source, token: $0.value.token, current: $0.value.isCurrent) }
        }
        for candidate in candidates where !candidate.current() {
            stopWiFiAudio(type: candidate.type, source: candidate.source, token: candidate.token, discardPending: true)
        }
    }

    @discardableResult
    private func stopWiFiAudio(type: Int, source: UUID, token expected: UInt32? = nil,
                               requireIdle: Bool = false, discardPending: Bool = false) -> Bool {
        let job: (Connection, WiFiAudio)? = withLock {
            guard var audio = wifiAudio[type], audio.source == source,
                  expected == nil || expected == audio.token,
                  let conn = connections[audio.connectionID] else { return nil }
            if requireIdle, !WiFiAudioLaneAdmission.idleExpired(now: DispatchTime.now().uptimeNanoseconds,
                    lastPCM: audio.lastPCM, confirmed: audio.confirmed) { return nil }
            if discardPending {
                wifiAudioWindows[type]?.drops["retiredSetup", default: 0] += audio.pending.count / (audio.channels * 2)
                audio.pending.removeAll()
                wifiAudio[type] = audio
            }
            guard !audio.retiring else { return nil }
            audio.retiring = true
            wifiAudio[type] = audio
            return (conn, audio)
        }
        guard let (conn, audio) = job else { return false }
        let token = audio.token
        Task { [weak self] in
            guard let self else { return }
            defer {
                self.withLock {
                    if self.wifiAudio[type]?.token == token {
                        self.wifiAudio[type] = nil
                        if let window = self.wifiAudioWindows.removeValue(forKey: type) {
                            self.pendingLogs.append(window.summary(type: type))
                        }
                    }
                }
            }
            if audio.confirmed && type == 1 && !discardPending {
                await self.drainNavigationTail(audio, on: conn)
            }
            if self.isOpen(conn) {
                let stop = PxcFrame(cmd: PxcCmd.wifiAudioStop, text: "{\"type\":\(type)}", token: token)
                do {
                    try await conn.writeLock.write(stop.encoded(), to: conn.stream)
                }
                catch { Log.w("LINK", "EasyConn Wi-Fi PCM stop failed: \(error)") }
            }
        }
        return true
    }

    /// Called under the session lock, before the connection/session is removed.
    private func cancelNavigationWriterWaitLocked() {
        guard let waiter = wifiAudio[1]?.navigationWriterWaiter else { return }
        wifiAudio[1]?.navigationWriterWaiter = nil
        waiter.resume(returning: nil)
    }

    /// The generic writer can exit before reaching stream.write (e.g. cancelled pacing).
    /// Release its waiter without claiming an unsent packet was completed.
    private func abortNavigationWriterIfNeeded(type: Int, attempt: UInt64, frame: PxcFrame) {
        guard options.eventDrivenNavigationTail, type == 1 else { return }
        withLock {
            guard var audio = wifiAudio[type], audio.started == attempt else { return }
            let discarded = frame.payload.count + audio.pending.count
            wifiAudioWindows[type]?.drops["writeDiscard", default: 0] += discarded / (audio.channels * 2)
            audio.failed = true
            audio.writing = false
            audio.pending.removeAll()
            let waiter = audio.navigationWriterWaiter
            audio.navigationWriterWaiter = nil
            wifiAudio[type] = audio
            waiter?.resume(returning: nil)
        }
    }

    /// Check and register atomically with the writer's state update, so completion
    /// before registration cannot be lost. Only stopWiFiAudio's retiring task waits.
    private func waitForNavigationWriter(_ audio: WiFiAudio, on conn: Connection) async -> UInt64? {
        await withCheckedContinuation { waiter in
            withLock {
                guard alive, connections[conn.id] === conn, var current = wifiAudio[1],
                      current.token == audio.token, current.retiring, !current.failed else {
                    waiter.resume(returning: nil)
                    return
                }
                if !current.writing {
                    waiter.resume(returning: current.nextWriteAt)
                } else {
                    // Retirement admits exactly one stop task; never replace a waiter.
                    guard current.navigationWriterWaiter == nil else {
                        waiter.resume(returning: nil)
                        return
                    }
                    current.navigationWriterWaiter = waiter
                    wifiAudio[1] = current
                }
            }
        }
    }

    /// Finish the writer's in-flight packet, then send complete PCM slices and
    /// the final partial one at playback speed. Sleep outside the shared lock.
    private func drainNavigationTail(_ audio: WiFiAudio, on conn: Connection) async {
        var nextWriteAt: UInt64 = 0
        if options.eventDrivenNavigationTail {
            guard audio.isCurrent(), let due = await waitForNavigationWriter(audio, on: conn) else { return }
            nextWriteAt = due
        } else {
            // Preserve the existing behavior of named instruments and other non-generic routes.
            while isOpen(conn) && audio.isCurrent() {
                let current = withLock { wifiAudio[1] }
                guard let current, current.token == audio.token, !current.failed else { return }
                if !current.writing {
                    nextWriteAt = current.nextWriteAt
                    break
                }
                guard await LinkIO.sleep(0.005) else { return }
            }
        }
        while isOpen(conn) && audio.isCurrent() {
            let now = DispatchTime.now().uptimeNanoseconds
            if nextWriteAt > now {
                guard await LinkIO.sleep(Double(nextWriteAt - now) / 1_000_000_000) else { return }
            }
            let requestedAt = DispatchTime.now().uptimeNanoseconds
            await conn.writeLock.acquire()
            let packet: Data? = withLock {
                guard alive, connections[conn.id] === conn, var current = wifiAudio[1],
                      current.token == audio.token, !current.failed else { return nil }
                let count = min(current.pending.count, current.chunkBytes)
                let packet = count > 0 ? Data(current.pending.prefix(count)) : nil
                current.pending.removeFirst(count)
                current.stopCommitted = count == 0
                wifiAudio[1] = current
                return packet
            }
            guard let packet, audio.isCurrent() else {
                await conn.writeLock.release()
                return
            }
            let startedAt = DispatchTime.now().uptimeNanoseconds
            do {
                try await conn.writeLock.writeAcquired(PxcFrame(cmd: PxcCmd.wifiAudioTTS, payload: packet).encoded(), to: conn.stream)
            } catch {
                await conn.writeLock.release()
                Log.w("LINK", "EasyConn Wi-Fi TTS tail write failed: \(error)")
                return
            }
            let finishedAt = DispatchTime.now().uptimeNanoseconds
            await conn.writeLock.release()
            let frames = packet.count / (audio.channels * 2)
            withLock {
                if wifiAudio[1]?.token == audio.token {
                    wifiAudioWindows[1]?.finishWrite(frames: frames, now: finishedAt,
                        lockWait: startedAt - requestedAt, writeDuration: finishedAt - startedAt)
                }
            }
            nextWriteAt = startedAt + UInt64(frames) * 1_000_000_000 / UInt64(audio.sampleRate)
        }
    }

    var carMicrophoneAdmitted: Bool { context.clientInfo?.admitsCarMicrophone == true }
    var reportedCarMicrophoneAdmission: Bool? {
        withLock {
            guard alive else { return nil }
            let reports = Set(connections.values.compactMap { $0.reportedMicAdmission })
            return reports.count == 1 ? reports.first : nil
        }
    }

    func startCarRecording(rate: Int, receive: @escaping (Data) -> Void,
                           unavailable: @escaping () -> Void) -> (() -> Void)? {
        guard [8_000, 16_000, 24_000, 32_000, 44_100, 48_000].contains(rate),
              let info = context.clientInfo else { return nil }
        guard info.admitsCarMicrophone else {
            Log.i("LINK", "Car recording unavailable: supportMic=\(info.has("supportMic") ? info.optString("supportMic") : "unreported"); no recording request sent")
            return nil
        }
        let selection: (CarRecording, Connection)? = withLock {
            guard alive, carRecording == nil,
                  let data = connections.values.first(where: { $0.controlChannel == .carCtrl && $0.audioPeerReady }),
                  let command = connections.values.first(where: { $0.controlChannel == .carData && $0.peer == data.peer })
            else { return nil }
            carRecordingToken &+= 2
            if carRecordingToken == 0 { carRecordingToken = 2 }
            let capture = CarRecording(command: command, data: data, rate: rate, token: carRecordingToken,
                                       receive: receive, unavailable: unavailable)
            carRecording = capture
            return (capture, command)
        }
        guard let (capture, command) = selection else { return nil }
        // Format 3 is signed PCM16 little-endian; the CarPlay capture is mono.
        let request = PxcFrame(cmd: PxcCmd.carRecordStart,
            text: "{\"sampleRate\":\(rate),\"channel\":1,\"format\":3}", token: capture.token)
        guard spawn({ [weak self] in
            guard let self else { return }
            guard self.withLock({ self.carRecording === capture && !capture.retiring }) else {
                self.clearCarRecording(capture)
                return
            }
            do {
                try await command.writeLock.write(request.encoded(), to: command.stream)
            } catch {
                self.stopCarRecording(capture.id, fallback: true, startFinished: true)
                return
            }
            if self.withLock({
                capture.requested = true
                return capture.retiring
            }) {
                self.finishCarRecording(capture)
                return
            }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 500_000_000) }
                catch { return }
                let last = self.withLock { self.carRecording === capture && !capture.retiring ? capture.lastPacket : nil }
                guard let last else { return }
                if DispatchTime.now().uptimeNanoseconds - last >= 2_000_000_000 {
                    self.stopCarRecording(capture.id, fallback: true)
                    return
                }
            }
        }) else {
            withLock { if carRecording === capture { carRecording = nil } }
            return nil
        }
        return { [weak self] in self?.stopCarRecording(capture.id, fallback: false) }
    }

    private func stopCarRecording(_ id: UUID, fallback: Bool, startFinished: Bool = false) {
        let result: (CarRecording, Bool, Bool)? = withLock {
            guard let capture = carRecording, capture.id == id else { return nil }
            if capture.retiring { return startFinished ? (capture, false, true) : nil }
            capture.retiring = true
            return (capture, fallback, capture.requested || startFinished)
        }
        guard let (capture, notify, finish) = result else { return }
        if notify { capture.unavailable() }
        if finish { finishCarRecording(capture) }
    }

    private func finishCarRecording(_ capture: CarRecording) {
        let command = withLock { capture.requested ? connections[capture.commandConnection] : nil }
        if let command, spawn({ [weak self] in
            let stop = PxcFrame(cmd: PxcCmd.carRecordStop, payload: Data(), token: capture.token &+ 1)
            do {
                try await command.writeLock.write(stop.encoded(), to: command.stream)
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {}
            self?.clearCarRecording(capture)
        }) { return }
        clearCarRecording(capture)
    }

    private func clearCarRecording(_ capture: CarRecording) {
        withLock { if carRecording === capture { carRecording = nil } }
    }

    private func receiveCarRecording(_ frame: PxcFrame, from conn: Connection) async -> Bool {
        switch frame.cmd {
        case PxcCmd.reply(to: PxcCmd.carRecordStart):
            let accepted = frame.payload.count <= 1024 &&
                BikeClientInfo.parse(frame.payload)?.optBoolean("status") == true
            let rejected = withLock { () -> UUID? in
                guard let capture = carRecording, !capture.retiring, capture.commandConnection == conn.id,
                      capture.token == frame.token else { return nil }
                capture.acknowledged = accepted
                if accepted { pendingLogs.append("EasyConn car microphone start acknowledged") }
                return accepted ? nil : capture.id
            }
            if let rejected { stopCarRecording(rejected, fallback: true) }
        case PxcCmd.reply(to: PxcCmd.carRecordStop):
            withLock {
                if let capture = carRecording, capture.retiring, capture.commandConnection == conn.id,
                   frame.token == capture.token &+ 1 { carRecording = nil }
            }
        case PxcCmd.carRecordData:
            let delivery: (CarRecording, [Data])? = withLock {
                guard let capture = carRecording, capture.dataConnection == conn.id, capture.peer == conn.peer,
                      capture.acknowledged, !capture.retiring, !frame.payload.isEmpty,
                      frame.payload.count <= 12_288, frame.payload.count.isMultiple(of: 2) else { return nil }
                capture.lastPacket = DispatchTime.now().uptimeNanoseconds
                if !capture.receivedPCM {
                    capture.receivedPCM = true
                    pendingLogs.append("EasyConn car microphone received PCM")
                }
                capture.pending.append(frame.payload)
                var frames = [Data]()
                while capture.pending.count >= capture.frameBytes {
                    frames.append(Data(capture.pending.prefix(capture.frameBytes)))
                    capture.pending.removeFirst(capture.frameBytes)
                }
                return (capture, frames)
            }
            if let (capture, frames) = delivery {
                for pcm in frames {
                    guard withLock({ carRecording === capture && !capture.retiring }) else { break }
                    capture.receive(pcm)
                }
            }
            if withLock({ conn.controlChannel == .carCtrl && conn.audioPeerReady }) {
                let ack = PxcFrame(cmd: PxcCmd.reply(to: frame.cmd), payload: Data(), token: frame.token)
                try? await conn.writeLock.write(ack.encoded(), to: conn.stream)
            }
        default:
            return false
        }
        return true
    }

    /// :10922 read loop (Android `readLoop` control branch): frame error → close this socket;
    /// handler (write) error → log and keep reading.
    private func serveControl(_ conn: Connection) async {
        let tag = ":\(conn.port)"
        Log.i("LINK", "[\(tag)] framing=CmdBaseHead (PXC control)")
        let handler = ControlChannelHandler(context: context, tag: tag)
        while isOpen(conn) {
            let frame: PxcFrame
            do {
                frame = try await PxcFrame.read(from: conn.stream)
            } catch let e as PxcFrameError {
                Log.e("LINK", "[\(tag)] frame error: \(e)")
                return
            } catch TransportError.closed {
                Log.i("LINK", "[\(tag)] bike closed")
                return
            } catch {
                Log.i("LINK", "[\(tag)] read error: \(error)")
                return
            }
            if await receiveCarRecording(frame, from: conn) { continue }
            if frame.cmd == PxcCmd.wifiAudioStartAck {
                acceptWiFiAudioAck(frame, from: conn)
                continue
            }
            if frame.cmd == PxcCmd.buttonEvent {
                if acceptsSteering(conn), let action = conn.buttonSequence.consume(frame.payload, now: DispatchTime.now().uptimeNanoseconds) {
                    deliverSteering(action)
                }
                continue
            }
            let response = handler.handle(frame)
            // Publish first (profile / dash info are current by the time the dash reads the reply);
            // the heartbeat's first beat is one interval after the select, so it still follows the ack.
            for event in response.events {
                switch event {
                case let .channelSelected(channel, startHeartbeat):
                    withLock { conn.controlChannel = channel }
                    markControlPeer(conn.peer)
                    if startHeartbeat { startHeartbeatTask(conn, label: channel.rawValue) }
                case let .dashIdentified(info, profile):
                    // Bind actual parsed CLIENT_INFO to its live control socket;
                    // context.clientInfo persists across reconnects and is not sufficient.
                    let admission = BikeClientInfo.parse(info.rawJSON)?.reportedCarMicrophoneAdmission
                    withLock {
                        if connections[conn.id] === conn {
                            conn.reportedMicAdmission = admission
                        }
                    }
                    markControlPeer(conn.peer)
                    owner?.sessionIdentified(info, profile: profile, generation: generation)
                case .clientInfoUnparsable:
                    withLock {
                        if connections[conn.id] === conn { conn.reportedMicAdmission = nil }
                    }
                case .checkSnCompleted:
                    withLock { if state == .handshaking { setStateLocked(.awaitingMedia) } }
                default:
                    break
                }
            }
            for reply in response.replies {
                do {
                    try await conn.writeLock.write(reply.encoded(), to: conn.stream)
                    if frame.cmd == PxcCmd.clientInfo && response.events.contains(where: {
                        if case .dashIdentified = $0 { return true }
                        return false
                    }) {
                        withLock { conn.audioPeerReady = true }
                    }
                } catch {
                    Log.w("LINK", "[\(tag)] handler error: \(error)")
                    break
                }
            }
        }
    }

    /// :10921 / :10920 read loop (Android `mediaLoop`, port-agnostic).
    private func serveMedia(_ conn: Connection) async {
        let tag = ":\(conn.port)"
        Log.i("LINK", "[\(tag)] framing=ReqBase (media plane) profile=\(context.activeProfile.name)")
        let handler = MediaChannelHandler(context: context, frameSource: frameSource, stats: stats,
                                          framePullTimeout: config.framePullTimeout, tag: tag,
                                          resynchronizeOnStartH264: options.resynchronizeOnStartH264,
                                          encoderParameters: options.encoderParameters,
                                          captureCanvas: options.captureCanvas,
                                          onCaptureH264Request: options.onCaptureH264Request,
                                          replyToEmptyVideoPull: options.replyToEmptyVideoPull,
                                          mayServeFrames: { [weak self, weak conn] in
                                              guard let self, let conn else { return false }
                                              return self.mayServeFrames(on: conn)
                                          }) { [weak self] touch in
            guard let self else { return }
            // The consumer receiver supplies ordinary touchscreen events. Keep
            // the digitizer recovery window for motorcycle and unknown receivers.
            let dash = touch.action == .up && self.config.profileOverride == nil ? self.context.dashInfo : nil
            let consumerTouch = [dash?.versionName, dash?.channel].compactMap { $0 }.contains {
                let identifier = $0.lowercased()
                return identifier == "tocfree" || identifier.hasPrefix("tocfree.")
            }
            self.touchFilter.handle(touch, stitchRelease: !consumerTouch)
        }
        let stream = conn.stream
        while isOpen(conn) {
            let message: MediaMessage
            do {
                message = try await MediaMessage.read(from: stream)
            } catch TransportError.closed {
                Log.i("LINK", "[\(tag)] media closed; connectionRegistered=\(isOpen(conn)); close initiator unverified")
                return
            } catch {
                Log.i("LINK", "[\(tag)] \(error)")
                return
            }
            let events: [MediaChannelEvent]
            do {
                events = try await handler.handle(message) { data in try await stream.write(data) }
            } catch {
                Log.w("LINK", "[\(tag)] write error: \(error)")
                return
            }
            guard isOpen(conn) else { return }
            for event in events {
                switch event {
                case let .canvasNegotiated(canvas):
                    owner?.sessionCanvas(canvas, generation: generation)
                case .mediaStarted:
                    owner?.sessionEvent(.mediaStarted, generation: generation)
                    let now = clock.now()
                    withLock {
                        if options.preferDiscoveredEndpoint {
                            // Also recover if the dash opens media but never sends its first pull.
                            firstUnansweredPullAt = now
                            setStateLocked(.awaitingMedia)
                        } else if state == .handshaking {
                            setStateLocked(.awaitingMedia)
                        }
                    }
                case .frameSent:
                    // First frame of this (re)connection → STREAMING.
                    withLock {
                        firstUnansweredPullAt = nil
                        if state != .streaming { setStateLocked(.streaming) }
                    }
                case .steering(let action):
                    if acceptsSteering(conn) { deliverSteering(action) }
                case .pullMissed:
                    let now = clock.now()
                    withLock { if firstUnansweredPullAt == nil { firstUnansweredPullAt = now } }
                default:
                    break
                }
            }
        }
    }

    private func acceptsSteering(_ conn: Connection) -> Bool {
        withLock {
            alive && state == .streaming && connections[conn.id] === conn &&
                connections.values.contains { $0.peer == conn.peer && $0.audioPeerReady }
        }
    }

    private func deliverSteering(_ action: PxcSteeringAction) {
        Log.i("LINK", "EasyConn steering → \(action.rawValue)")
        owner?.sessionEvent(.steering(action), generation: generation)
    }

    private func deliverTouch(_ touch: DashTouch) {
        var t = touch
        if options.clampTouchesToCanvas {
            let c = context.canvas
            if c.width > 0, c.height > 0 {
                t.x = min(max(0, t.x), c.width - 1)
                t.y = min(max(0, t.y), c.height - 1)
            }
        }
        owner?.sessionEvent(.touch(t), generation: generation)
    }

    // MARK: Heartbeats

    /// Phone heartbeat 0x70000000 every `heartbeatInterval` on a channel-selected :10922 socket
    /// (first beat one interval after the select; stops on the first send failure). One per
    /// connection (deduplicated by the handler).
    private func startHeartbeatTask(_ conn: Connection, label: String) {
        let interval = timings.heartbeatInterval
        let beat = PxcFrame(cmd: PxcCmd.heartbeat).encoded()
        let task = Task { [weak self] in
            Log.i("LINK", "[hb] PXC \(label) heartbeat started (0x70000000 every \(Int(interval * 1000))ms)")
            var beats = 0
            while true {
                guard await LinkIO.sleep(interval) else { return }
                guard let self, self.isOpen(conn) else { return }
                do {
                    try await conn.writeLock.write(beat, to: conn.stream)
                } catch {
                    Log.w("LINK", "[hb] PXC \(label) heartbeat send failed: \(error)")
                    return
                }
                beats += 1
                if beats <= 3 || beats % 15 == 0 { Log.i("LINK", "[hb] → PXC \(label) heartbeat #\(beats)") }
            }
        }
        let kept: Bool = withLock {
            guard alive, connections[conn.id] != nil else { return false }
            conn.heartbeat?.cancel()
            conn.heartbeat = task
            return true
        }
        if !kept { task.cancel() }
    }

    // MARK: Discovery ladder

    private func runDiscovery() async {
        let start: Bool = withLock {
            guard alive, !discovering else { return false }
            discovering = true
            probeAttemptCounter = 0
            tally = DiscoveryTally()
            return true
        }
        guard start else { return }
        let result = await discoveryLadder()
        enum Next { case none, connectBackTimer, logNotFound(String), logDenied(String), logBlocked(String) }
        let next: Next = withLock {
            discovering = false
            guard alive else { return .none }
            switch result {
            case .accepted:
                guard connections.isEmpty, !everConnected else { return .none }
                setStateLocked(.awaitingCallback)
                return config.connectBackTimeout > 0 ? .connectBackTimer : .none
            case .notFound:
                guard connections.isEmpty else { return .none }
                failLocked(.dashNotFound)
                return .logNotFound(tally.summary)
            case .denied:
                guard connections.isEmpty else { return .none }
                failLocked(.localNetworkDenied)
                return .logDenied(tally.summary)
            case .blocked:
                guard connections.isEmpty else { return .none }
                failLocked(.localNetworkBlocked)
                return .logBlocked(tally.summary)
            case .aborted:
                return .none
            }
        }
        switch next {
        case .connectBackTimer:
            spawn { [self] in await self.connectBackTimer() }
        case let .logNotFound(summary):
            // What actually happened (review LOG-1), e.g. "Bonjour: listed 192.168.0.1:10930 · probes:
            // 192.168.0.1:10930 timed out ×11 · port scan 10915–10935: none open".
            Log.e("LINK", "!! Wi-Fi is up but EasyConn never answered (\(summary)). Keep the pairing QR open on the dash.")
        case let .logDenied(summary):
            Log.e("LINK", "!! the system dropped every connection to the dash (EHOSTUNREACH straight from connect()): Local Network access is probably off for OpenCfMoto, else a VPN / Wi-Fi data restriction / filter (\(summary))")
        case let .logBlocked(summary):
            Log.e("LINK", "!! the system dropped every connection to the dash (EHOSTUNREACH straight from connect()) although Local Network access works (Bonjour answered / a probe connected): a VPN without local-network access, a Wi-Fi data restriction for OpenCfMoto or a content filter (\(summary))")
        case .none:
            break
        }
    }

    /// A probe's connect() was dropped by the system: Local Network privacy as far as the link can tell,
    /// unless this session proved access works — then a VPN / data rule / filter (review POSIX-2).
    private func droppedBySystem() -> DiscoveryResult {
        withLock { localNetworkProven } ? .blocked : .denied
    }

    /// Initial ladder (iOS order, control-plane.md §18.5): Bonjour raced with gateway:10930 ×5 → other
    /// gateway candidates ×2 → scan 10915–10935 and probe open ports ×2 (10930 first).
    private func discoveryLadder() async -> DiscoveryResult {
        let candidates = withLock { gatewayCandidates }
        guard let primary = candidates.first else { return .notFound }
        let gate = ProbeGate()
        let denied = Locked(false)

        if await probePrimaryPaths(primary, gate: gate, denied: denied) { return .accepted }
        if denied.current { return droppedBySystem() }
        guard canProbe else { return .aborted }

        // 2. Other guessed gateways.
        for host in candidates.dropFirst() {
            if await probe(host: host, port: PxcProbe.port, attempts: timings.fallbackGatewayProbeAttempts,
                           gate: gate, denied: denied) {
                return .accepted
            }
            if denied.current { return droppedBySystem() }
            guard canProbe else { return .aborted }
        }

        // 3. Last resort: connect-scan the gateway and probe what is open.
        let open = await probeClient.scanOpenPorts(host: primary, ports: timings.portScanRange,
                                                   timeout: timings.portScanConnectTimeout,
                                                   shouldContinue: { [weak self] in self?.canProbe ?? false })
        let scanned = timings.portScanRange
        withLock { tally.scan = DiscoveryTally.Scan(range: scanned, open: open) }
        for port in open {
            if await probe(host: primary, port: port, attempts: timings.scannedPortProbeAttempts, gate: gate, denied: denied) {
                return .accepted
            }
            if denied.current { return droppedBySystem() }
            guard canProbe else { return .aborted }
        }
        if denied.current { return droppedBySystem() }
        return canProbe ? .notFound : .aborted
    }

    private func probePrimaryPaths(_ primary: String, gate: ProbeGate, denied: Locked<Bool>,
                                   reconnecting: Bool = false) async -> Bool {
        let gatewayDelay: TimeInterval = options.preferDiscoveredEndpoint &&
            config.dashHost == nil && discovery != nil ? 0.75 : 0
        let attempts = reconnecting ? timings.reconnectProbeAttempts : timings.gatewayProbeAttempts
        var paths: [@Sendable () async -> Bool] = [{ [self] in
            if gatewayDelay > 0 {
                guard await LinkIO.sleep(gatewayDelay) else { return false }
            }
            return await self.probe(host: primary, port: PxcProbe.port, attempts: attempts,
                                    gate: gate, denied: denied, reconnecting: reconnecting)
        }]
        if let discovery {
            paths.append { [self] in
                await self.bonjourPath(discovery, gate: gate, denied: denied, reconnecting: reconnecting)
            }
        }
        return await LinkSession.firstTrue(paths)
    }

    /// Bonjour results seen by the session: they prove Local Network access (POSIX-2) and go into the
    /// discovery summary (LOG-1).
    private func noteBonjourResults(_ found: [DiscoveredDash], tallied: Bool) {
        withLock {
            if !found.isEmpty { localNetworkProven = true }
            if tallied { tally.bonjourListed(found.map { "\($0.host):\($0.port)" }) }
        }
    }

    private func bonjourPath(_ discovery: DashDiscovery, gate: ProbeGate, denied: Locked<Bool>,
                             reconnecting: Bool = false) async -> Bool {
        for round in 0 ..< (reconnecting ? 1 : 2) {
            // Collect initial Bonjour evidence even if a parallel gateway probe was blocked.
            // The per-endpoint guard below still prevents further probes after denial.
            guard canProbe, (round == 0 || !denied.current), !Task.isCancelled, await !gate.accepted else { return false }
            Log.i("LINK", "[DISC] discovering _EasyConn._tcp.…")
            let found = await discovery.discover(timeout: timings.bonjourBrowseTimeout)
            noteBonjourResults(found, tallied: !reconnecting)
            guard !found.isEmpty else {
                Log.i("LINK", "[DISC] NSD timed out / no usable EasyConn advertisement")
                return false
            }
            let attempts = reconnecting ? timings.reconnectProbeAttempts : timings.bonjourProbeAttempts
            for endpoint in found {
                guard canProbe, !denied.current, !Task.isCancelled, await !gate.accepted else { return false }
                let pkg = endpoint.txt["packagename"] ?? endpoint.txt["packageName"] ?? endpoint.txt["package"]
                Log.i("LINK", "[DISC] NSD → \(endpoint.host):\(endpoint.port)\(pkg.map { " pkg=\($0)" } ?? "")")
                if await probe(host: endpoint.host, port: endpoint.port, attempts: attempts,
                               gate: gate, denied: denied, reconnecting: reconnecting,
                               delayAfterLastAttempt: found.count == 1, priority: true) {
                    return true
                }
            }
            if round == 0 && !reconnecting && !denied.current {
                Log.i("LINK", "[DISC] NSD endpoints did not accept probes — re-discovering…")
            }
        }
        return false
    }

    /// Up to `attempts` probe attempts with `retryUnit × n` sleeps (also after the last attempt,
    /// Android parity). Stops as soon as another path was accepted or a bike socket exists.
    private func probe(host: String, port: UInt16, attempts: Int, gate: ProbeGate, denied: Locked<Bool>,
                       reconnecting: Bool = false, delayAfterLastAttempt: Bool = true,
                       priority: Bool = false) async -> Bool {
        var attempt = 0
        while attempt < attempts {
            attempt += 1
            guard canProbe, !denied.current, !Task.isCancelled else { return false }
            guard await gate.acquire(priority: priority) else { return false } // another path was accepted
            guard canProbe, !denied.current, !Task.isCancelled else {
                await gate.release(accepted: false)
                return false
            }
            if !reconnecting {
                withLock {
                    probeAttemptCounter += 1
                    if connections.isEmpty { setStateLocked(.probing(attempt: probeAttemptCounter)) }
                }
            }
            let outcome = await probeClient.probeOnce(host: host, port: port, attempt: attempt)
            await gate.release(accepted: outcome == .accepted)
            withLock {
                if outcome.connected { localNetworkProven = true }
                if !reconnecting { tally.probed("\(host):\(port)", outcome.summaryKind) }
            }
            switch outcome {
            case .accepted:
                withLock {
                    probeAccepted = true
                    lastAcceptedEndpoint = (host, port)
                    // The dash calls back from the address it was probed at (SEC-3 allowlist).
                    if let h = LinkPeerHost.normalize(host) { allowedPeers.insert(h) }
                }
                return true
            case .localNetworkDenied:
                denied.set(true)
                return false
            default:
                break
            }
            if attempt == attempts && !delayAfterLastAttempt { return false }
            guard await LinkIO.sleep(timings.probeRetryUnit * Double(attempt)) else { return false }
        }
        return false
    }

    /// Runs the operations concurrently; true as soon as one returns true (the others are cancelled
    /// and NOT awaited, so a slow Bonjour browse cannot delay an accepted gateway probe), false when
    /// all returned false.
    static func firstTrue(_ ops: [@Sendable () async -> Bool]) async -> Bool {
        guard !ops.isEmpty else { return false }
        let shared = Locked<(remaining: Int, done: Bool, tasks: [Task<Void, Never>])>((ops.count, false, []))
        let pending = Locked<CheckedContinuation<Bool, Never>?>(nil)
        let finish: @Sendable (Bool) -> Void = { value in
            let c: CheckedContinuation<Bool, Never>? = pending.withLock { c in
                defer { c = nil }
                return c
            }
            c?.resume(returning: value)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                pending.set(c)
                for op in ops {
                    let t = Task {
                        let r = await op()
                        let decision: Bool? = shared.withLock { s in
                            if s.done { return nil }
                            s.remaining -= 1
                            if r {
                                s.done = true
                                return true
                            }
                            if s.remaining == 0 {
                                s.done = true
                                return false
                            }
                            return nil
                        }
                        guard let decision else { return }
                        if decision { shared.withLock { $0.tasks }.forEach { $0.cancel() } }
                        finish(decision)
                    }
                    shared.withLock { $0.tasks.append(t) }
                }
            }
        } onCancel: {
            shared.withLock { $0.tasks }.forEach { $0.cancel() }
        }
    }

    /// iOS addition (Android has no timeout here): an accepted probe with no call-back within
    /// `connectBackTimeout` re-runs discovery. Only before the first connection — afterwards the
    /// reconnect loop owns re-probing.
    private func connectBackTimer() async {
        guard await LinkIO.sleep(config.connectBackTimeout) else { return }
        let retry = withLock { alive && !everConnected && connections.isEmpty && !reprobing && !discovering }
        guard retry else { return }
        Log.w("LINK", "[PROBE] !! the dash accepted the probe but did not connect back within \(config.connectBackTimeout)s — re-probing")
        await runDiscovery()
    }

    // MARK: Reconnect loop

    /// Every bike socket closed (Android `onAllConnectionsClosed`).
    private func onAllConnectionsClosed() {
        enum Next { case none, gaveUp, loop }
        let next: Next = withLock {
            guard alive, everConnected, !reprobing else { return .none }
            if reconnectAttempts >= config.maxReconnectAttempts {
                failLocked(.lostLink)
                return .gaveUp
            }
            reprobing = true
            setStateLocked(.reconnecting(attempt: reconnectAttempts + 1))
            return .loop
        }
        switch next {
        case .gaveUp:
            Log.e("LINK", "[reconnect] gave up after \(config.maxReconnectAttempts) attempts — tap Connect to retry")
        case .loop:
            if !spawn({ [self] in await self.reconnectLoop() }) { withLock { reprobing = false } }
        case .none:
            break
        }
    }

    private func reconnectLoop() async {
        let max = config.maxReconnectAttempts
        while true {
            let step: (n: Int, candidates: [String])? = withLock {
                guard alive, connections.isEmpty, reconnectAttempts < max else { return nil }
                reconnectAttempts += 1
                setStateLocked(.reconnecting(attempt: reconnectAttempts))
                return (reconnectAttempts, gatewayCandidates)
            }
            guard let step else { break }
            let backoff = timings.reconnectBackoff(attempt: step.n)
            Log.i("LINK", "[reconnect] link lost — re-probing (attempt \(step.n)/\(max)) in \(Int(backoff * 1000))ms")
            guard await LinkIO.sleep(backoff), canProbe else { break }
            stats.resetConnectionFrameCount() // the first frame after reconnect re-signals STREAMING
            withLock {
                probeAccepted = false
                firstUnansweredPullAt = nil
            }
            let gate = ProbeGate()
            let denied = Locked(false)
            var accepted = false
            if options.preferDiscoveredEndpoint {
                if let previous = withLock({ lastAcceptedEndpoint }) {
                    Log.i("LINK", "[reconnect] trying last accepted endpoint \(previous.host):\(previous.port)")
                    accepted = await probe(host: previous.host, port: previous.port, attempts: 1,
                                           gate: gate, denied: denied, reconnecting: true, delayAfterLastAttempt: false)
                }
                if !accepted, canProbe, !denied.current, let primary = step.candidates.first {
                    accepted = await probePrimaryPaths(primary, gate: gate, denied: denied, reconnecting: true)
                }
            } else if let primary = step.candidates.first {
                accepted = await probe(host: primary, port: PxcProbe.port, attempts: timings.reconnectProbeAttempts,
                                       gate: gate, denied: denied, reconnecting: true)
            }
            if !options.preferDiscoveredEndpoint, !accepted, canProbe, !denied.current, let discovery {
                accepted = await bonjourPath(discovery, gate: gate, denied: denied, reconnecting: true)
            }
            if accepted {
                Log.i("LINK", "[reconnect] probe accepted — waiting \(Int(timings.reconnectSettle * 1000))ms for the dash")
            }
            // Give the dash a moment to connect back before deciding to try again.
            guard await LinkIO.sleep(timings.reconnectSettle) else { break }
        }
        let exhausted: Bool = withLock {
            reprobing = false
            guard alive, connections.isEmpty, reconnectAttempts >= max else { return false }
            failLocked(.lostLink) // iOS: ERROR as soon as the budget is spent (Android waits for another close)
            return true
        }
        if exhausted { Log.e("LINK", "[reconnect] gave up after \(max) attempts — tap Connect to retry") }
    }

    /// Drops every live bike socket; the reconnect loop runs when the last one closes.
    func forceReconnect(reason: String) {
        let cs = withLock { Array(connections.values) }
        Log.w("LINK", "[watchdog] forcing reconnect (\(reason)) — dropping \(cs.count) live socket(s)")
        cs.forEach { $0.stream.close() }
    }

    // MARK: Watchdog

    /// 5 s tick: stats event + `hb#` health line; when enabled, STREAMING with no frame for > stallTimeout → drop
    /// every bike socket (cooldown); AWAITING_MEDIA with media open and an unanswered 114 older than
    /// stallTimeout (no first frame, iOS addition) → the same; recoverable `.failed` → re-arm after
    /// `errorRearmInterval`.
    private func watchdogLoop() async {
        var tick = 0
        while true {
            guard await LinkIO.sleep(timings.watchdogTick), isAlive else { return }
            tick += 1
            if options.recoverStalledControlWrites {
                let controls = withLock { connections.values.filter { $0.isControl } }
                for conn in controls {
                    if await conn.writeLock.closeExpiredWrite(on: conn.stream, timeout: config.stallTimeout) {
                        Log.w("LINK", "[watchdog] generic PXC control write incomplete; closing socket id=\(conn.id)")
                    }
                }
            }
            let snap = stats.snapshot()
            owner?.sessionEvent(.stats(snap), generation: generation)
            let now = clock.now()
            let check: (state: LinkState, open: Int, probed: Bool, media: Bool, stall: Bool, noFirstFrame: Bool,
                        rearm: Bool, unansweredSince: TimeInterval?) = withLock {
                var stall = false
                var noFirstFrame = false
                var rearm = false
                if options.reconnectOnMissingStreamingFrames, state == .streaming,
                   let last = snap.lastFrameAt, now - last > config.stallTimeout,
                   now - lastRecoveryAt > config.stallReconnectCooldown {
                    lastRecoveryAt = now
                    stall = true
                }
                // iOS addition (MP-1): media sockets open but this (re)connection never got its
                // first frame — e.g. the first 114 came before any picture existed. The dash pulls
                // in lock-step, so it may never pull again; if it also keeps :10922 open nothing
                // else would ever recover. Same threshold and cooldown as the stall check.
                if state == .awaitingMedia, mediaActive, let since = firstUnansweredPullAt, now - since > config.stallTimeout,
                   now - lastRecoveryAt > config.stallReconnectCooldown {
                    lastRecoveryAt = now
                    noFirstFrame = true
                }
                if case let .failed(f) = state,
                   f == .lostLink || f == .dashNotFound || f == .localNetworkDenied || f == .localNetworkBlocked || f.isTransientNetwork,
                   let interval = timings.errorRearmInterval, now - lastRecoveryAt > interval, connections.isEmpty {
                    lastRecoveryAt = now
                    rearm = true
                }
                return (state, listeners.count, probeAccepted, mediaActive, stall, noFirstFrame, rearm, firstUnansweredPullAt)
            }
            Log.i("LINK", "hb#\(tick) probed=\(check.probed) video=\(check.media) framesSent=\(stats.framesSinceLastReset) openServers=\(check.open) state=\(check.state) pulls/s=\(String(format: "%.1f", snap.pullRate)) missedPulls=\(snap.missedPulls) emptyPullReplies=\(snap.emptyPullReplies)")
            if check.stall {
                let ms = snap.lastFrameAt.map { Int((now - $0) * 1000) } ?? -1
                Log.w("LINK", "[watchdog] streaming stalled (\(ms)ms, no frames) — recovering")
                forceReconnect(reason: "stall")
            }
            if check.noFirstFrame {
                let ms = check.unansweredSince.map { Int((now - $0) * 1000) } ?? -1
                Log.w("LINK", "[watchdog] media open but no first frame (\(ms)ms since an unanswered 114) — recovering")
                forceReconnect(reason: "no first frame")
            }
            if check.rearm {
                Log.i("LINK", "[watchdog] re-arming reconnect after error")
                rearmFromError()
            }
        }
    }

    /// Android `rearmFromError`, plus the iOS fix: retry discovery even if the dash never connected.
    private func rearmFromError() {
        let ever: Bool? = withLock {
            guard alive, connections.isEmpty else { return nil }
            reconnectAttempts = 0
            return everConnected
        }
        guard let ever else { return }
        if ever {
            onAllConnectionsClosed()
        } else {
            spawn { [self] in await self.runDiscovery() }
        }
    }
}

/// What one discovery run saw, for its "EasyConn never answered" summary (review LOG-1: the line used
/// to be a fixed "Bonjour empty, :10930 refused, nearby ports quiet" whatever happened).
struct DiscoveryTally: Sendable, Equatable {
    struct Count: Sendable, Equatable {
        var kind: String
        var count: Int
    }

    struct Target: Sendable, Equatable {
        var target: String
        var counts: [Count]
    }

    struct Scan: Sendable, Equatable {
        var range: ClosedRange<UInt16>
        var open: [UInt16]
    }

    /// Endpoints Bonjour listed ("host:port"); nil = no browse ran (no discovery service), [] = nothing.
    var bonjour: [String]?
    /// Probe outcomes per target, in first-probed order, kinds in first-seen order.
    var targets: [Target] = []
    /// The last-resort port scan (nil = not reached).
    var scan: Scan?

    mutating func bonjourListed(_ endpoints: [String]) {
        var all = bonjour ?? []
        for e in endpoints where !all.contains(e) { all.append(e) }
        bonjour = all
    }

    mutating func probed(_ target: String, _ kind: String) {
        let i = targets.firstIndex { $0.target == target } ?? {
            targets.append(Target(target: target, counts: []))
            return targets.count - 1
        }()
        if let k = targets[i].counts.firstIndex(where: { $0.kind == kind }) {
            targets[i].counts[k].count += 1
        } else {
            targets[i].counts.append(Count(kind: kind, count: 1))
        }
    }

    /// "Bonjour: listed 192.168.0.1:10930 · probes: 192.168.0.1:10930 timed out ×11 · port scan
    /// 10915–10935: none open".
    var summary: String {
        var parts: [String] = []
        switch bonjour {
        case nil: parts.append("Bonjour: not available")
        case let list? where list.isEmpty: parts.append("Bonjour: nothing listed")
        case let list?: parts.append("Bonjour: listed \(list.joined(separator: ", "))")
        }
        if targets.isEmpty {
            parts.append("probes: none sent")
        } else {
            let each = targets.map { t in
                "\(t.target) " + t.counts.map { "\($0.kind) \u{00D7}\($0.count)" }.joined(separator: ", ")
            }
            parts.append("probes: " + each.joined(separator: "; "))
        }
        if let scan {
            let range = "\(scan.range.lowerBound)\u{2013}\(scan.range.upperBound)"
            let open = scan.open.isEmpty ? "none open" : "open \(scan.open.map(String.init).joined(separator: ", "))"
            parts.append("port scan \(range): \(open)")
        } else {
            parts.append("port scan: not reached")
        }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// Canonical form of a peer address for the SEC-3 allowlist: brackets and an IPv6 zone
/// ("%en0") removed, an IPv4-mapped IPv6 address ("::ffff:192.168.0.1") reduced to its IPv4,
/// lower-cased. nil for a missing / empty address (such a peer is never allowed).
enum LinkPeerHost {
    static func normalize(_ raw: String?) -> String? {
        guard var h = raw?.trimmingCharacters(in: .whitespaces), !h.isEmpty else { return nil }
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        if let zone = h.firstIndex(of: "%") { h = String(h[..<zone]) }
        h = h.lowercased()
        if h.hasPrefix("::ffff:") {
            let v4 = String(h.dropFirst("::ffff:".count))
            if InterfaceAddresses.isValidIPv4(v4) { return v4 }
        }
        return h.isEmpty ? nil : h
    }
}

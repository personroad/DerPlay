#!/usr/bin/env python3
"""Exercise readiness and isolated CarLife video loss using recording sockets."""
import argparse
from pathlib import Path
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--static-only", action="store_true")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
receiver = (root / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
output = (root / "App/Protocols/CarLife/CarLifeOutput.swift").read_text()
host = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()


def part(source, start, end):
    index = source.index(start)
    return source[index:source.index(end, index)]


assert 'stream == 102 ? .milliseconds(25)' not in output
assert 'resumeDeadline(worker: worker, now: .now())' in output
assert 'lead:' not in output
assert '("AAC_SUPPORT", 0)' in output
aac_parser = part(output, '    static func aacSupport(', '    static func featureEntries(')
assert 'entries.count == 1' in aac_parser and 'value == 0 || value == 1' in aac_parser
assert '.aacSupport(featurePayload)' in output
assert 'PCM compatibility retained' in output

readiness = part(output, "    var projectionReady: Bool {", "    private var encryptionRequested")
links = part(output, "    func attach(_ link:", "    func receive(_ wire:")
video = part(output, "    private func startVideo(", "    func tick()")
ended = part(output, "    private func ended(", "    private func checkSession()")
timeout = part(output, "    private func checkSession()", "    // MARK: Video")
audio_format = part(output, "    private struct AudioFormat:", "    private var audioFormats:")
navigation_idle = part(output, "    private static let navigationIdle:", "    private var lastBufferedMedia:")
call_readiness = part(output, "    var callPlaybackReady:", "    private var reportedVRData")
call_write = part(output, "    func audio(_ buffer:", "    func startVoiceMic(")
voice_capture = part(output, "    func startVoiceMic(", "    private func scheduleNavigationExpiry(")
pcm_queue = part(output, "private final class CarLifePCMQueue<Packet>", "/// Counts source frames")
audio_pump = part(output, "    func appendAudio(", "    func callPlaybackSink(")
inbound_mic_commands = part(output, "        case 0x00010022,", "        case 0x00058001:")
auth_receive = part(output, "    func receive(_ wire:", "    private func established(")
assert "guard channels[1]?.ready == true, send(1, 0x00010024)" in voice_capture
assert "if micSink != nil, channels[1]?.ready == true { send(1, 0x00010023) }" in voice_capture
assert "vehicleMicRequested" not in output and "startVoiceMic" not in inbound_mic_commands
call_sink = part(output, "    func callPlaybackSink(", "    func voiceSessionID(")
media = (root / "App/Protocols/CarPlay/Media/CarPlayMediaSession.swift").read_text()
assert 'let isCall = streamType == 100 && voiceType == "telephony"' in media
assert 'let callPlayback = isCall ? (scopedVoice ?? vehicleCallPlaybackSink?())' in media
assert 'if voiceMicAdmitted, callPlayback == nil, voice != nil' in media
assert 'let rawCallMic = voiceMicAdmitted && (callPlayback != nil || useSiriMic) && microphone.capturePort != nil' in media
assert 'vehicleCallMicSource?(format.sampleRate)' in media
assert 'vehicleMic: mic, callMic: callMic, explicitVoiceInput: privateVehicleVoice' in media
assert 'callSource.vehicleCallPlaybackSink =' in receiver
assert 'callSource.vehicleCallMicSource =' in receiver
assert 'self?.carLife.callMicrophoneSource(run: run, rate: rate, isCurrent: isCurrent)' in receiver
assert 'self?.carLife.callPlaybackSink(run: run, isCurrent: isCurrent)' in receiver
assert 'currentCallSessionID(run: run)' in call_sink
assert 'CarLife 通话下行已绑定延迟车机播放通道' in call_sink
assert 'if !session.hasCallPlayback { self.clearAudio(self.mediaQueue, reason: "callOwnsPlayback") }' in call_sink
assert 'session.id == sessionID' in call_sink and 'session.endCallPlayback(callID)' in call_sink
assert 'session.audio(buffer, stream: 100, queue: self.queue, callID: callID)' in call_sink
assert 'callID == nil ? programAudioReady : callPlaybackReady' in call_write
assert 'readyMediaLinkID = programAudioReady ? session?.audioLinkID(channel: 3) : nil' in output
assert 'readyNavigationLinkID = programAudioReady ? session?.audioLinkID(channel: 4) : nil' in output
assert 'if callPlaybackID != nil { return "callOwnsPlayback" }' in call_write
assert 'audioFormats.removeValue(forKey: 3)' in call_write and 'send(3, 0x00030002)' in call_write
call_mic = part(output, "    func callMicrophoneSource(", "    func voiceSessionID(")
assert call_mic.count('session.id == sessionID') == 2
assert 'guard isCurrent() else { return nil }' in call_mic
assert 'let owner = UUID()' in call_mic and 'session.stopVoice(owner: owner)' in call_mic
assert 'callUnavailable: { [weak session]' in call_mic
source_audio = (root / "App/Protocols/CarPlay/Media/CarPlayAudio.swift").read_text()
fallback = part(source_audio, "    private func startCallMic(", "    private func externalMicSink(")
assert 'self.active, !self.isRetiring, self.cancelCallMic != nil' in fallback
assert 'self.microphoneStartRequested = false' in fallback
assert 'microphone?.disableExternal()' in fallback
assert 'cancelCallMic = source(externalMicSink(microphone), fallback)' in fallback
assert fallback.index('self.retireVehicleMic()') < fallback.index('microphone?.disableExternal()')
assert fallback.index('microphone?.disableExternal()') < fallback.index('self.startSystemMicrophone()')
assert 'microphone.watchExternalInput(unavailable: fallback)' in fallback
assert 'interruptionGate.allowsActivation' in fallback and 'microphone.start()' in fallback
external = part(source_audio, "    func watchExternalInput(", "    private func sendPCM(")
assert 'externalDeadline = .now() + .seconds(15)' in external
assert 'now < externalDeadline' in external
assert external.index('bytes.count == frames * 2') < external.index('externalDeadline = now + .seconds(2)')
assert 'self.disableExternal()' in external and 'unavailable()' in external
assert '!self.captureTicket.isCancelled' in external
start = part(source_audio, "    func start(onBrowserAudio:", "    private func startCallMic(")
assert 'vehicleMic(receive, unavailable)' in start and 'return { vehicleMic(nil, nil) }' in start
assert 'else if explicitVoiceInput' in start and 'self.startSystemMicrophone()' in start
retirement = part(source_audio, "    private func retireVehicleMic()", "    private func stopOnQueue()")
assert retirement.index("cancelCallMic = nil") < retirement.index("cancel?()")
assert "checkCallMicTimeout(now: tickTime)" in output
assert 'let lane = stream == 101 ? navigationQueue : mediaQueue' in audio_pump
assert 'session.audioLinkID(channel: packet.stream == 101 ? 4 : 3) == packet.linkID' in audio_pump
assert 'wait <= lane.limit + 100_000_000' in audio_pump
assert audio_pump.index('if reason == "socketBacklog"') < audio_pump.index('lane.removeHead(worker: worker)')
assert 'lane.nextWrite(worker: worker, after: now, duration: packet.duration,' in audio_pump
assert 'case 2, 3, 5, 6: .hookSwitch' in output
assert 'case 85: .playPause' in output and 'case 231: .siri' in output
version_case = part(auth_receive, "        case 98305:", "        case 98343, 98307:")
assert version_case.index('send(1, 65538') < version_case.index('sendDevice()')
assert 'Some 4.x receivers wait for the phone identity' in output

assert "startExternalAudioPreflight" not in receiver
assert "launch(configuration)" in receiver
assert "audioEnabled: carPlayAudioChannelEnabled" in host
assert "session.linkReady(link)\n                self.refreshProjectionReadiness()" in output
assert "session.attach(link)\n        refreshProjectionReadiness()" in output
assert "readinessRun = nil; projectionReady = false" in output
assert "streaming = true; hasRequestedVideo = true" in video
assert "hasRequestedVideo = false" not in part(output, "case 98314:", "case 98389:")
assert "navigationDeadline = nil" in part(output, "case 98314:", "case 98389:")
assert "self.refreshProjectionReadiness()" in part(output, "    private func receive(_ link:", "    private func ended(")
assert ended.index("if session.detachVideoLink(link)") < ended.index("session.close(")
assert "ended(session, link: stalledVideo," in timeout
assert "discover(peer: session.peer)" in timeout
assert "let control = channels[1], control.ready, !control.stalled" in links
assert "guard !videoRequiresStart || channel == 1" in video
assert "guard channel == 1 || channel == 2" in video
assert video.index("receivedAt + videoAgeLimit >= now") < video.index("guard sendVideo(")
assert "oldestWrite + videoAgeLimit >= now" in video
assert "videoIngress.count >= 4" in output and "videoIngressBytes + accessUnit.count > 2 * 1024 * 1024" in output
assert "if dropped { self.session?.retireVideoIngressBacklog() }" in output
assert 'func retireVideoIngressBacklog(reason: String = "sourceQueueLimit")' in video
assert "skipVideo(reason: reason, pendingBytes:" in video
append_video = part(output, "    private func appendOnQueue(", "    // MARK: Discovery")
assert "!ranges.isEmpty else" in append_video and "AnnexB.unitRanges(in: accessUnit, reusing: nalRanges)" in append_video
assert append_video.index("videoDiagnostics.drop(.invalidInput)") < append_video.index("session?.retireVideoIngressBacklog()") < append_video.index("session.video(picture:")
assert "targets = targets.filter { seenTargets.insert($0).inserted }" in output

cfmoto = (root / "App/Protocols/EasyConn/EasyConnVideoOutput.swift").read_text()
assert "negotiatedProjection = state == .negotiated || state == .transmitting" in cfmoto
assert "lock.withLock { !cancelled && negotiatedProjection }" in cfmoto
assert cfmoto.index("try conn.start()") < cfmoto.index("publishAutomotiveState(.negotiated)")
assert "publishAutomotiveState(.connecting)" in cfmoto and "publishAutomotiveState(.disconnected)" in cfmoto
print("PASS: CarLife call downlink/uplink, scoped recording, system input fallback and video isolation wiring")
if args.static_only:
    print("NOT RUN: Swift recording-socket fixture")
    raise SystemExit(0)

fixture = r'''
import Foundation
func CWL(_ message: String, _ arguments: [String] = []) -> String { message }
enum VideoCodec {
    case h264
    func nalType(_ bytes: Data) -> Int? { guard let first = bytes.first else { return nil }; return Int(first) & 31 }
}
struct VideoParameterSets {
    init(codec: VideoCodec) {}
}
// PROTO_WRITER
struct PCMFormat {
    var sampleRate: Double = 48_000
    let channelCount: UInt32 = 1
}
struct AVAudioPCMBuffer {
    var format = PCMFormat()
}
struct VehiclePCM16 {
    let sampleRate: UInt32
    let channels: UInt32 = 1
    let data = Data([1, 0])
    init?(_ buffer: AVAudioPCMBuffer) { sampleRate = UInt32(buffer.format.sampleRate) }
}
enum BrowserPCM16 {
    static func supportsRate(_ rate: Double) -> Bool { rate == 48_000 || rate == 44_100 }
}
private final class Connection {
    var cancellations = 0
    func cancel() { cancellations += 1 }
}
private final class Link {
    let id = UUID()
    let channel: Int
    let connection = Connection()
    var ready = false
    var stalled = false
    var pendingBytes = 0
    var oldestVideoWrite: DispatchTime?
    var onVideo: ((Data) -> Void)?
    func write(_ bytes: Data, videoPicture: Bool, onWrite: ((Bool) -> Void)?) {
        var wire = bytes
        let message = try! CarLifeFraming.take(from: &wire, channel: channel)!
        precondition(videoPicture && message.id == 131073 && wire.isEmpty)
        onVideo?(message.payload); onWrite?(true)
    }
    init(_ channel: Int) { self.channel = channel }
}
private final class Session {
    enum Profile { case legacy, current }
    let id = UUID()
    let peer = "fixture"
    var active = true, authenticated = false, hasRequestedVideo = false
    var videoRequiresStart = false, videoLinkHasPicture = false
    var touchRetirements = 0
    func releaseTouches() { touchRetirements += 1 } // fixture records retirement requests
    var videoRediscoveryAt: DispatchTime?
    var videoRediscoveryAttempts = 0
    var streaming = false, waitingForKeyframe = true, parameterSetsSent = false
    var channels: [Int: Link] = [:] {
        didSet { channels[2]?.onVideo = { [weak self] payload in self?.packets.append(payload) } }
    }
    struct FixtureCrypto { let active = false }
    let crypto = FixtureCrypto()
    var lastSent = DispatchTime.now()
    private var audioFormats: [Int: AudioFormat] = [:]
    private var callPlaybackID: UUID?
    private var reportedCallPlayback = false
// NAVIGATION_IDLE
    var navigationExpiryScheduled = false
    func scheduleNavigationExpiry(on queue: DispatchQueue, at deadline: DispatchTime) {}
    var lastBufferedMedia: UInt64?, navigationDeadline: DispatchTime?
    var voiceOwner: UUID?, reportedVRData = false
    var peerVoiceMic: CarLifeCodecEvidence.VoiceMic?
    var siriMicUnavailable: (() -> Void)?
    var voiceReady: Bool { projectionReady && channels[5]?.ready == true }
    private var voiceFormat: AudioFormat?
    var micRate = 16_000
    var micSink: ((Data) -> Void)?
    var micBuffer = Data()
    var micAttempt: UUID?
    var callMicUnavailable: ((String) -> Void)?
    var callMicDeadline: DispatchTime?
    var onState: ((String) -> Void)?, log: ((String) -> Void)?
    var framesSubmitted = 0, skips = 0
    let framesWriteLock = NSLock(); var framesWriteCompleted = 0
    var videoDiagnostics: ProjectionVideoDiagnostics?
    var profile: Profile? = .legacy
    var packets: [Data] = []
    let outputPictures = OutputPictureTelemetry()
    var videoGeometry = CarLifeVideoGeometry(width: 1920, height: 1080)
    var audioCommands: [Int] = []
    var audioPayloads: [Data] = []
    var controlCommands: [Int] = []
    var keyframeRequests = 0
    var lastKeyframeRequest = DispatchTime(uptimeNanoseconds: 0)
    let skipPendingBytes = 1024 * 1024
    let videoAgeLimit: DispatchTimeInterval = .milliseconds(120)
    var drainingVideo = false
    func requestKeyframe(_ reason: String) { keyframeRequests += 1; lastKeyframeRequest = .now() }
    func receiveStart(from channel: Int) { startVideo(from: channel) }
    func receiveMic(_ bytes: Data) { receiveVoiceMic(bytes) }
    func checkMicDeadline(_ now: DispatchTime) { checkCallMicTimeout(now: now) }
    func close(reason: String) {
        active = false
        channels.values.forEach { $0.connection.cancel() }
        channels.removeAll()
    }
    @discardableResult
    func send(_ channel: Int, _ command: Int, _ bytes: Data = Data(), onWrite: ((Bool) -> Void)? = nil) -> Bool {
        guard channels[channel]?.ready == true else { return false }
        if channel == 2 { packets.append(bytes) }
        else if channel == 1 { controlCommands.append(command) }
        else { audioCommands.append(command); audioPayloads.append(bytes) }
        onWrite?(true)
        return true
    }
// SESSION
}
private final class Output {
    private let readinessLock = NSLock()
    private var negotiationSessionID: UUID?
    private var negotiationAACCapability: Bool?
    private var negotiationVoiceInputUnavailable: Bool?
    private var negotiationBluetoothAudio: Bool?
    private var readinessRun: UUID?
    var session: Session? { didSet { setNegotiationSession(session?.id) } }
    func negotiationCurrent(_ id: UUID) -> Bool { isNegotiationSessionCurrent(id) }
    func checkNativeInputReportLifetime() {
        let run = UUID(), first = UUID(), second = UUID()
        readinessRun = run
        setNegotiationSession(first)
        precondition(currentVoiceInputReport(run: run) == nil)
        recordVoiceInputUnavailable(false, bluetoothAudio: false, sessionID: first)
        precondition(currentVoiceInputReport(run: run) == false)
        precondition(currentSystemAudioReport(run: run) == false)
        recordVoiceInputUnavailable(false, bluetoothAudio: true, sessionID: first)
        precondition(currentVoiceInputReport(run: run) == false && currentSystemAudioReport(run: run) == true)
        precondition(currentSystemAudioReport(run: UUID()) == nil)
        recordVoiceInputUnavailable(true, bluetoothAudio: nil, sessionID: first)
        precondition(currentVoiceInputUnavailable(run: run))
        precondition(!currentVoiceInputUnavailable(run: UUID()))
        setNegotiationSession(second)
        precondition(currentSystemAudioReport(run: run) == nil)
        recordVoiceInputUnavailable(false, bluetoothAudio: true, sessionID: first)
        precondition(currentSystemAudioReport(run: run) == nil)
        precondition(!currentVoiceInputUnavailable(run: run))
        recordVoiceInputUnavailable(true, bluetoothAudio: nil, sessionID: first)
        precondition(!currentVoiceInputUnavailable(run: run))
        recordVoiceInputUnavailable(true, bluetoothAudio: nil, sessionID: second)
        precondition(currentVoiceInputUnavailable(run: run))
        setNegotiationSession(nil)
        precondition(!currentVoiceInputUnavailable(run: run))
        readinessRun = nil
        print("PASS: real accessory input report lifetime, stale report and wrong run isolation")
    }
// NEGOTIATION_GATE
    var parameters = VideoParameterSets(codec: .h264)
    var running = true
    var ready = false
    var retiredVideoQueues = 0
    func retireQueuedVideo() { retiredVideoQueues += 1 }
    func refreshProjectionReadiness() { ready = session?.projectionReady == true }
    func log(_ message: String) {}
    func state(_ message: String) {}
    func disconnect(_ session: Session, _ link: Link) { ended(session, link: link, reason: "socket ended") }
// OUTPUT
}
// GEOMETRY
// PCM_QUEUE
func runPCMQueueFixture() {
    let lane = CarLifePCMQueue<Int>(limit: 750_000_000)
    let duration = UInt64(1024) * 1_000_000_000 / 44_100
    guard case let .start(worker) = lane.offer(0, duration: duration) else {
        preconditionFailure("first packet must start exactly one worker")
    }
    for index in 1..<18 {
        guard case .queued = lane.offer(index, duration: duration) else {
            preconditionFailure("rejecting packet \(index) from a 418 ms music burst")
        }
    }
    let start = DispatchTime.now()
    precondition(lane.resumeDeadline(worker: worker, now: start) == start, "no fixed startup delay")
    var now = start
    for index in 0..<18 {
        precondition(lane.head(worker: worker) == index, "PCM ordering")
        // Backpressure leaves the head available to the same worker on retry.
        precondition(lane.head(worker: worker) == index, "PCM removed before write")
        precondition(lane.removeHead(worker: worker))
        let next = lane.nextWrite(worker: worker, after: now, duration: duration)!
        precondition(next > now, "PCM written without pacing")
        now = next
    }
    precondition(now > start + .milliseconds(400) && now < start + .milliseconds(440),
                 "418 ms of PCM must occupy approximately 418 ms on the send clock")
    precondition(lane.head(worker: worker) == nil)
    guard case let .start(resumed) = lane.offer(19, duration: duration) else {
        preconditionFailure("short underrun must start a new worker")
    }
    // A burst arriving before the previous sample boundary must still wait for it.
    precondition(lane.resumeDeadline(worker: resumed, now: now - .milliseconds(5)) == now)
    let shortGap = now + .milliseconds(40)
    precondition(lane.resumeDeadline(worker: resumed, now: shortGap) == shortGap)
    precondition(lane.removeHead(worker: resumed))
    let boundary = lane.nextWrite(worker: resumed, after: shortGap, duration: duration)!
    precondition(lane.head(worker: resumed) == nil)
    guard case let .start(old) = lane.offer(20, duration: 400_000_000),
          case .full = lane.offer(21, duration: 400_000_000) else {
        preconditionFailure("media duration limit")
    }
    let longGap = boundary + .milliseconds(101)
    precondition(lane.resumeDeadline(worker: old, now: longGap) == longGap)
    precondition(lane.clear() == [20])
    guard case let .start(new) = lane.offer(22, duration: duration) else {
        preconditionFailure("queue must accept a fresh worker after retirement")
    }
    precondition(lane.resumeDeadline(worker: old, now: now) == nil)
    precondition(lane.resumeDeadline(worker: new, now: now) == now)
    precondition(lane.head(worker: old) == nil && lane.head(worker: new) == 22,
                 "retired worker consumed PCM from a fresh channel")
    precondition(!lane.removeHead(worker: old))
    precondition(lane.nextWrite(worker: old, after: now, duration: duration) == nil)
    precondition(lane.head(worker: new) == 22)
    precondition(lane.removeHead(worker: new))
    precondition(!lane.removeHead(worker: new))
    let navigation = CarLifePCMQueue<Int>(limit: 450_000_000)
    guard case let .start(promptWorker) = navigation.offer(0, duration: 26_000_000) else {
        preconditionFailure("navigation needs an independent worker")
    }
    for index in 1..<17 {
        guard case .queued = navigation.offer(index, duration: 26_000_000) else {
            preconditionFailure("navigation burst did not fit")
        }
    }
    guard case .full = navigation.offer(17, duration: 26_000_000) else {
        preconditionFailure("navigation duration limit")
    }
    precondition(navigation.head(worker: promptWorker) == 0)
    print("PASS: zero added startup/underrun lead, existing sample boundary, music/navigation bursts, bounded backlog and stale worker isolation")
}
func runFixture(on queue: DispatchQueue) {
    for active in [false, true] {
        for auth in [false, true] {
            for started in [false, true] {
                for control in [false, true] {
                    for video in [false, true] {
                        let session = Session()
                        session.active = active
                        session.authenticated = auth
                        session.hasRequestedVideo = started
                        let command = Link(1), picture = Link(2)
                        command.ready = control; picture.ready = video
                        session.channels = [1: command, 2: picture]
                        precondition(session.projectionReady == (active && auth && started && control && video))
                    }
                }
            }
        }
    }
    let output = Output(), session = Session()
    let command = Link(1), oldVideo = Link(2), audio = Link(3)
    for link in [command, oldVideo, audio] {
        session.attach(link)
        session.linkReady(link)
    }
    session.authenticated = true
    session.receiveStart(from: 1)
    output.session = session
    let sps = Data([0x67]), pps = Data([0x68]), idr = Data([0x65]), dependent = Data([0x61])
    let annexB = Data([0, 0, 0, 1])
    let firstFrame = annexB + sps + annexB + pps + annexB + idr
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(session.packets == [firstFrame])

    let previousKeyframeRequests = session.keyframeRequests
    session.receiveStart(from: 3)
    session.receiveStart(from: 1)
    session.receiveStart(from: 2)
    precondition(session.keyframeRequests == previousKeyframeRequests)
    precondition(!session.waitingForKeyframe, "duplicate starts must preserve prediction chain")
    session.video(picture: [dependent], keyframe: false, parameterSets: [sps, pps])
    precondition(session.packets.last == annexB + dependent, "audio must not restart video")

    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps],
                  receivedAt: .now() - .milliseconds(200))
    precondition(session.packets.count == 2, "expired keyframes must not enter the socket")
    oldVideo.oldestVideoWrite = .now() - .milliseconds(200)
    oldVideo.pendingBytes = 1024
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(session.packets.count == 2, "age limit holds even below byte limit")

    // A blocked socket must refuse keyframes too, then skip dependent pictures until a fresh IDR.
    oldVideo.pendingBytes = session.skipPendingBytes + 1
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(session.packets.count == 2)
    oldVideo.pendingBytes = 0
    oldVideo.oldestVideoWrite = nil
    session.video(picture: [dependent], keyframe: false, parameterSets: [sps, pps])
    precondition(session.packets.count == 2)
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(session.packets.count == 3)

    // Match the log order: a video socket failure while the same control and audio sockets remain.
    output.disconnect(session, oldVideo)
    precondition(output.retiredVideoQueues == 1)
    precondition(output.negotiationCurrent(session.id))
    precondition(output.session === session && session.authenticated && !output.ready)
    let buffer = AVAudioPCMBuffer()
    let navigation = Link(4)
    session.attach(navigation); session.linkReady(navigation)
    precondition(session.audio(buffer, stream: 102, queue: queue, onWrite: { _ in }) == nil)
    precondition(session.audio(buffer, stream: 101, queue: queue, onWrite: { _ in }) == nil)
    // Exercise the production declaration writer and format transition logic.
    let pcm441 = AVAudioPCMBuffer(format: PCMFormat(sampleRate: 44_100))
    let declaration441 = Data([0x08, 0xc4, 0xd8, 0x02, 0x10, 1, 0x18, 16])
    let declaration48 = Data([0x08, 0x80, 0xf7, 0x02, 0x10, 1, 0x18, 16])
    for (pcm, declaration) in [(pcm441, declaration441), (buffer, declaration48)] {
        precondition(session.audio(pcm, stream: 102, queue: queue, onWrite: { _ in }) == nil)
        precondition(session.audioCommands.suffix(3).elementsEqual([0x00030002, 0x00030001, 0x00030006]))
        precondition(session.audioPayloads.dropLast().last == declaration)
        let count = session.audioCommands.count
        precondition(session.audio(pcm, stream: 102, queue: queue, onWrite: { _ in }) == nil)
        precondition(session.audioCommands.count == count + 1)
        precondition(session.audioPayloads.last == Data([1, 0]))
    }
    session.streaming = false
    precondition(session.audio(buffer, stream: 102, queue: queue, onWrite: { _ in }) == "notStreaming")
    session.streaming = true
    precondition(oldVideo.connection.cancellations == 1)
    precondition(command.connection.cancellations == 0 && audio.connection.cancellations == 0)
    let rediscoveryAt = session.videoRediscoveryAt!
    // Use DispatchTime arithmetic so the pre-deadline instant survives Mach clock granularity.
    let beforeRediscovery = rediscoveryAt - .milliseconds(1)
    precondition(beforeRediscovery < rediscoveryAt, "fixture must sample strictly before rediscovery")
    precondition(!session.needsVideoRediscovery(now: beforeRediscovery), "rediscovery must wait for the deadline")
    precondition(session.needsVideoRediscovery(now: rediscoveryAt), "rediscovery must be allowed at the deadline")
    precondition(!session.needsVideoRediscovery(now: rediscoveryAt), "no immediate retry")
    let retry = rediscoveryAt + .seconds(8)
    precondition(session.needsVideoRediscovery(now: retry), "second directed beacon")
    let finalRetry = retry + .seconds(16)
    precondition(session.needsVideoRediscovery(now: finalRetry), "third directed beacon")
    precondition(!session.needsVideoRediscovery(now: finalRetry + .seconds(60)), "retry budget exhausted")

    let newVideo = Link(2)
    let beforeAttachTouchRetirement = session.touchRetirements
    session.attach(newVideo)
    precondition(session.touchRetirements == beforeAttachTouchRetirement + 1)
    session.linkReady(newVideo)
    output.disconnect(session, oldVideo) // A stale callback cannot retire the replacement.
    precondition(output.retiredVideoQueues == 1)
    session.receiveStart(from: 2)
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(!session.projectionReady && session.packets.count == 3)
    session.receiveStart(from: 1)
    session.video(picture: [dependent], keyframe: false, parameterSets: [sps, pps])
    precondition(session.packets.count == 3)
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(session.projectionReady && session.packets.last == firstFrame)

    // A legacy receiver may reset its decoder during pause without closing TCP.
    session.streaming = false
    session.receiveStart(from: 1)
    let beforeResume = session.packets.count
    session.video(picture: [dependent], keyframe: false, parameterSets: [sps, pps])
    precondition(session.packets.count == beforeResume)
    session.video(picture: [idr], keyframe: true, parameterSets: [sps, pps])
    precondition(session.packets.last == firstFrame, "resume must restore decoder parameter sets")

    let call = UUID(), staleCall = UUID()
    precondition(session.audio(buffer, stream: 102, queue: queue, onWrite: { _ in }) == nil)
    precondition(session.audio(buffer, stream: 100, queue: queue, callID: call, onWrite: { _ in }) == nil)
    precondition(session.audioCommands.suffix(3).elementsEqual([0x00030002, 0x00030001, 0x00030006]))
    precondition(session.audio(buffer, stream: 102, queue: queue, onWrite: { _ in }) == "callOwnsPlayback")
    let beforeDetachTouchRetirement = session.touchRetirements
    output.disconnect(session, newVideo)
    precondition(session.touchRetirements == beforeDetachTouchRetirement + 1)
    precondition(output.retiredVideoQueues == 2)
    precondition(!session.projectionReady && session.callPlaybackReady)
    precondition(session.audio(buffer, stream: 100, queue: queue, callID: call, onWrite: { _ in }) == nil)
    session.endCallPlayback(staleCall)
    precondition(session.audioCommands.last == 0x00030006)
    session.endCallPlayback(call)
    precondition(session.audioCommands.last == 0x00030002)
    let nextVideo = Link(2)
    session.attach(nextVideo); session.linkReady(nextVideo); session.receiveStart(from: 1)
    precondition(!session.needsVideoRediscovery(now: session.videoRediscoveryAt!), "recovered video must not rediscover")
    let vr = Link(5)
    session.attach(vr); session.linkReady(vr)
    let siri = UUID()
    // Actual no-car-input selection skips START while allowing the same voice downlink.
    var systemFallbacks = 0
    for selection in [CarLifeCodecEvidence.VoiceMic.mobile, .unsupported] {
        session.peerVoiceMic = selection
        let before = session.controlCommands
        session.startVoiceMic(owner: siri, rate: 24_000, sink: { _ in preconditionFailure("unexpected car capture") }, on: queue, onUnavailable: { systemFallbacks += 1 })
        precondition(session.controlCommands == before && session.micSink == nil)
        session.playVoice(VehiclePCM16(buffer)!, owner: siri)
        session.stopVoiceMic(owner: siri)
        precondition(session.voiceOwner == siri && session.controlCommands == before)
        session.stopVoice(owner: siri)
    }
    precondition(systemFallbacks == 2)
    session.peerVoiceMic = .headUnit
    session.startVoiceMic(owner: siri, rate: 48_000, sink: { _ in }, on: queue, onUnavailable: {})
    session.startVoiceMic(owner: siri, rate: 48_000, sink: { _ in }, on: queue, onUnavailable: {})
    precondition(session.controlCommands == [0x00010024])
    session.stopVoice(owner: UUID())
    precondition(session.controlCommands == [0x00010024])
    session.stopVoice(owner: siri)
    precondition(session.controlCommands == [0x00010024, 0x00010023])
    let duplexOwner = UUID()
    session.startVoiceMic(owner: duplexOwner, rate: 24_000, sink: { _ in }, on: queue, onUnavailable: {})
    session.playVoice(VehiclePCM16(buffer)!, owner: duplexOwner)
    let downlinkCommands = session.audioCommands
    session.stopVoiceMic(owner: duplexOwner)
    precondition(session.voiceOwner == duplexOwner && session.micSink == nil && session.audioCommands == downlinkCommands)
    session.stopVoice(owner: duplexOwner)
    precondition(session.voiceOwner == nil && session.audioCommands.last == 0x00050004)
    // Actual resampling path: 16k LE constant + nonzero signed values, 20ms frames.
    // Different owners must not let the previous negotiated Siri stream retire the next one.
    for rate in [24_000, 48_000] {
        var captured: [Data] = []
        let newOwner = UUID()
        session.startVoiceMic(owner: newOwner, rate: rate, sink: { captured.append($0) }, on: queue, onUnavailable: {})
        session.stopVoice(owner: siri)
        precondition(session.voiceOwner == newOwner)
        let pcm = Data((0..<641).flatMap { _ in [UInt8(0x00), UInt8(0xe0)] })
        session.receiveMic(Data(pcm.prefix(320)))
        precondition(captured.isEmpty)
        session.receiveMic(Data(pcm.dropFirst(320)))
        precondition(captured.count == 2 && captured.allSatisfy { $0.count == rate / 25 })
        precondition(captured.allSatisfy { $0 == Data((0..<(rate / 50)).flatMap { _ in [UInt8(0x00), UInt8(0xe0)] }) })
        session.stopVoice(owner: newOwner)
        precondition(session.voiceOwner == nil)
    }
    var callFrames: [Data] = []
    var fallbackReasons: [String] = []
    let fallback: (String) -> Void = { fallbackReasons.append($0) }
    session.startVoiceMic(owner: call, rate: 16_000, sink: { callFrames.append($0) },
                          on: queue, callUnavailable: fallback, onUnavailable: {})
    precondition(session.controlCommands.last == 0x00010024)
    let captureDeadline = session.callMicDeadline!
    session.receiveMic(Data(repeating: 0, count: 641))
    precondition(callFrames.isEmpty)
    session.receiveMic(Data(repeating: 1, count: 320))
    session.receiveMic(Data(repeating: 2, count: 320))
    precondition(callFrames == [Data(repeating: 1, count: 320) + Data(repeating: 2, count: 320)])
    precondition(session.callMicDeadline! >= captureDeadline)
    session.startVoiceMic(owner: siri, rate: 48_000, sink: { _ in }, on: queue, onUnavailable: {})
    session.stopVoice(owner: staleCall)
    precondition(session.voiceOwner == call)
    session.checkMicDeadline(session.callMicDeadline!)
    precondition(fallbackReasons.count == 1 && session.voiceOwner == nil && session.controlCommands.last == 0x00010023)
    session.receiveMic(Data(repeating: 0, count: 640))
    precondition(callFrames.count == 1)
    session.startVoiceMic(owner: staleCall, rate: 48_000, sink: { _ in },
                          on: queue, callUnavailable: fallback, onUnavailable: {})
    output.disconnect(session, vr)
    precondition(output.retiredVideoQueues == 2)
    precondition(fallbackReasons.count == 2 && session.voiceOwner == nil && session.projectionReady)
    precondition(output.session === session && command.connection.cancellations == 0)
    let replacementVR = Link(5)
    session.attach(replacementVR); session.linkReady(replacementVR)
    session.startVoiceMic(owner: call, rate: 16_000, sink: { _ in },
                          on: queue, callUnavailable: fallback, onUnavailable: {})
    session.stopVoice(owner: call)
    precondition(fallbackReasons.count == 2 && session.callMicDeadline == nil && session.controlCommands.last == 0x00010023)
    output.disconnect(session, command)
    precondition(output.retiredVideoQueues == 3)
    precondition(!output.negotiationCurrent(session.id))
    precondition(output.session == nil && nextVideo.connection.cancellations == 1)
    precondition(audio.connection.cancellations == 1)

    let unverified = Session(), initialVideo = Link(2)
    unverified.attach(initialVideo)
    let initialControl = Link(1)
    unverified.attach(initialControl); unverified.linkReady(initialControl)
    output.session = unverified
    precondition(output.negotiationCurrent(unverified.id) && !output.negotiationCurrent(session.id))
    output.disconnect(unverified, initialVideo)
    precondition(output.retiredVideoQueues == 4)
    precondition(output.session == nil && initialControl.connection.cancellations == 1)
    print("PASS: readiness, video isolation, microphone PCM, timeout, VR loss and hangup")
}
let queue = DispatchQueue(label: "carlife-call-fixture")
queue.sync {
    let diagnostics = ProjectionVideoDiagnostics()
    diagnostics.ingress(bytes: 125_000, at: 100)
    diagnostics.ingress(bytes: 125_000, at: 100.125)
    diagnostics.record(.queue, seconds: 0.012)
    diagnostics.backlog(frames: 4, bytes: 4096)
    diagnostics.drop(.inputBacklog, count: 2)
    diagnostics.written(bytes: 100_000, seconds: 0.055)
    diagnostics.pullBacklog(3, now: 100.2)
    diagnostics.recordMissedPulls(1)
    diagnostics.browserNetwork(rttMicroseconds: 34000, bufferedBytes: 8192, now: 100.2)
    diagnostics.browserNetwork(rttMicroseconds: .infinity, bufferedBytes: Int.max, now: 100.3)
    precondition(diagnostics.report(mode: "test", format: "H.264", now: 104) == nil)
    let report = diagnostics.report(mode: "test", format: "H.264", now: 105) ?? ""
    precondition(report.contains("ingressGapMaxMs=125.0"))
    precondition(report.contains("queuePeak=4 pendingBytesPeak=4096"))
    precondition(report.contains("queueMaxMs=12.0 writeMaxMs=55.0"))
    precondition(report.contains("writesOver50ms=1"))
    precondition(report.contains("browserRTTMaxMs=34.0 browserTxBufferedPeak=8192"))
    precondition(report.contains("pendingPullsPeak=3 missedPulls=1"))
    precondition(report.contains("drops=inputBacklog:2"))
    precondition(!report.contains("decodeMaxMs"))
    precondition(diagnostics.report(mode: "test", format: "H.264", now: 110) == nil)
    diagnostics.reset()
    precondition(diagnostics.report(mode: "test", format: "H.264", now: 115) == nil)

    Output().checkNativeInputReportLifetime()
    runPCMQueueFixture()
    runFixture(on: queue)
}
'''
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(
        fixture.replace("// PROTO_WRITER", part(output, "struct CarLifeProtoWriter {", "/// Diagnostic evidence only") + "\nstruct CarLifeCodecEvidence {\n" + part(output, "    enum VoiceMic:", "    static func voiceMic(") + part(output, "    static func systemAudioReport(", "    static func aacSupport(") + "}\n")
        .replace("// NAVIGATION_IDLE\n", navigation_idle)
        .replace("// PCM_QUEUE", pcm_queue)
        .replace("// SESSION", readiness + audio_format + call_readiness + links + video + call_write + voice_capture + part(output, "    private func sendVideo(", "    // MARK: Input"))
        .replace("// NEGOTIATION_GATE", part(output, "    private func setNegotiationSession(", "    private var projectionReady"))
        .replace("// OUTPUT", ended)
        .replace("// GEOMETRY", part(output, "struct CarLifeVideoGeometry {", "// MARK: - Protobuf subset"))
    )
    binary = Path(tmp) / "test"
    subprocess.run(["swiftc", "-swift-version", "5", "-warnings-as-errors", str(root / "App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift"), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

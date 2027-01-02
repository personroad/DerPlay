#!/usr/bin/env python3
"""Execute actual SETUP token and shared generic program-lane adapter with recording sink.
No Apple framework, TCP delivery or physical playback claim. Wiring checks are static.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
def text(path): return (root/path).read_text()
ports = text('App/DerPlay/Adapters/ReceiverProjectionSource.swift')
helper = ports[ports.index('final class ReceiverAudioProgramGeneration:'):ports.index('/// Opt-in for standard CarLife')]
output = text('App/Protocols/EasyConn/EasyConnVideoOutput.swift')
factory = output[output.index('    func scopedGenericProgramAudioOutput('):output.index('    func genericAudioRetirementSink(')]
contract = root/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift'
fixture = '''import Foundation
'''+helper+'''
final class AVAudioPCMBuffer { let value: Int; init(_ v: Int) { value = v } }
final class Session {
    var supportsExperimentalWiFiAudio = true
    var submitted: [(Int, UUID, @Sendable () -> Bool)] = []
    func offerWiFiAudio(_ buffer: AVAudioPCMBuffer, source: UUID, isCurrent: @escaping @Sendable () -> Bool) {
        guard isCurrent() else { return }
        submitted.append((buffer.value, source, isCurrent))
    }
}
final class Output {
    var session: Session? = Session()
'''+factory+'''}
let output = Output(), session = output.session!
let sink = output.scopedGenericProgramAudioOutput(isCurrent: { true })!
func token(_ stream: Int, _ id: UInt64 = 123) -> ReceiverAudioSetupLifetime {
    ReceiverAudioSetupLifetime(stream: stream, connectionID: id, codec: "PCM", sampleRate: 48000, channels: 2)
}
let a = token(100), b = token(102), c = token(102) // Same ID is not same SETUP lifetime.
precondition(a.stream == 100 && b.connectionID == c.connectionID && b !== c)
sink(.init(1), a); sink(.init(2), b); sink(.init(3), a)
precondition(session.submitted.count == 3 && Set(session.submitted.map { $0.1 }).count == 1)
precondition(session.submitted.allSatisfy { $0.2() })
let old = session.submitted[0].1
b.retire(); b.retire()
precondition(a.isCurrent && !b.isCurrent && c.isCurrent)
precondition(session.submitted.allSatisfy { !$0.2() })
sink(.init(4), b); precondition(session.submitted.count == 3)
sink(.init(5), c); sink(.init(6), a)
precondition(session.submitted.count == 5 && session.submitted[3].1 != old && session.submitted[3].1 == session.submitted[4].1)
precondition(session.submitted[3...4].allSatisfy { $0.2() })
a.retire(); precondition(session.submitted.allSatisfy { !$0.2() })
sink(.init(7), c); precondition(session.submitted.count == 6 && session.submitted[5].2())
c.retire(); precondition(session.submitted.allSatisfy { !$0.2() })
let independent = token(101); let lifetime = token(101)
let checks = DispatchQueue(label:"token.reads", attributes:.concurrent)
DispatchQueue.concurrentPerform(iterations: 1000) { _ in _ = lifetime.isCurrent }
checks.sync(flags:.barrier) { lifetime.retire() }
DispatchQueue.concurrentPerform(iterations: 1000) { _ in precondition(!lifetime.isCurrent) }
precondition(independent.isCurrent)
let disabled = Output(); disabled.session!.supportsExperimentalWiFiAudio = false
precondition(disabled.scopedGenericProgramAudioOutput(isCurrent:{true}) == nil)
print("PASS: actual shared program factory: same-generation sources, repeated connection ID, replacement, teardown, stale offers and 2,000 concurrent token reads")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d); (p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(contract),str(p/'main.swift'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],check=True)
media=text('App/Protocols/CarPlay/Media/CarPlayMediaSession.swift')
audio=text('App/Protocols/CarPlay/Media/CarPlayAudio.swift')
receiver=text('App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
car=text('App/Protocols/CarLife/CarLifeOutput.swift')
link=text('App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift')
assert 'connectionID: connectionID.uint64Value' in media and 'output.setupLifetime = setupLifetime' in media
assert 'self.audio.updateValue(output, forKey: streamType)?.stop()' in media
assert 'audio.removeValue(forKey: type.intValue)?.stop()' in media and 'audio.values.forEach { $0.stop() }' in media
assert audio.index('setupLifetime?.retire()') < audio.index('queue.async { self.stopOnQueue() }')
assert 'if sendsCarLifeAudio && configuration.motorcycleProfile == nil' in receiver
assert 'else if genericSiri, let program' in receiver
assert receiver.count('isCurrent: { isCurrent() && lifetime.isCurrent }') == 4
assert 'if let session, packet.isCurrent(),' in car
assert 'isCurrent() && current.isCurrent' in output
assert 'let allowed = isCurrent() && self.withLock' in link
assert 'guard setupLifetime.isCurrent else { return true }' in media
assert 'onVehicleVoice?(nil, 0)' in audio # directed call/Siri cleanup unchanged
print('PASS: SETUP lifetime propagation and retirement, standard-mode scoping, existing writer gates and voice-stop preservation (static)')

# Verify the exact queue retirement and private-voice sink factories, including
# late producers, remaining valid FIFO data, retired writer callbacks and STOP.
lane = car[car.index('private final class CarLifePCMQueue<Packet>'):car.index('/// Counts source frames')]
call = output[output.index('    func wifiCallOutput('):output.index('    // Called only on the receiver owner queue, and only for generic EasyConn.')]
nav = output[output.index('    func wifiNavigationOutput('):output.index('    // Receiver owner queue only; Session publishes')]
fixture = '''import Foundation
'''+lane+'''
final class AVAudioPCMBuffer {}
final class Session {
    var supportsExperimentalWiFiAudio = true
    var offered: [(UUID, Bool, Bool, Bool, @Sendable () -> Bool)] = []
    func offerWiFiAudio(_ buffer: AVAudioPCMBuffer?, source: UUID, navigation: Bool = false, telephony: Bool = false, isCurrent: @escaping @Sendable () -> Bool) {
        guard isCurrent() else { return }
        offered.append((source, buffer == nil, navigation, telephony, isCurrent))
    }
}
final class Output {
    var session: Session? = Session()
'''+call+nav+'''}
func token(_ id: UInt64, onRetire: (() -> Void)? = nil) -> ReceiverAudioSetupLifetime {
    ReceiverAudioSetupLifetime(stream: 100, connectionID: id, codec: "PCM", sampleRate: 48000, channels: 2, onRetire: onRetire)
}
final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func inc() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}
let counter = Counter()
let life = token(10, onRetire: { counter.inc() })
DispatchQueue.concurrentPerform(iterations: 1000) { _ in life.retire() }
precondition(counter.value == 1 && !life.isCurrent)
// All eight possible invalid subsets. If a stale head was waiting, a new
// worker owns the live suffix; stale timers cannot pop it. Preserve its clock.
for mask in 0..<8 {
    let queue = CarLifePCMQueue<Int>(limit: 60), base = DispatchTime.now()
    guard case .start(let old) = queue.offer(0, duration: 20) else { fatalError() }
    precondition(queue.resumeDeadline(worker: old, now: base) == base)
    for i in 1...2 { guard case .queued = queue.offer(i, duration: 20) else { fatalError() } }
    let (removed, replacement) = queue.pruneRetired { mask & (1 << $0) != 0 }
    precondition(removed == (0..<3).filter { mask & (1 << $0) != 0 })
    guard case .retired = queue.offer(9, duration: 1, admit: { false }) else { fatalError() }
    let live = (0..<3).filter { mask & (1 << $0) == 0 }
    if live.isEmpty {
        precondition(replacement == nil && queue.head(worker: old) == nil)
        guard case .start(let new) = queue.offer(7, duration: 60) else { fatalError() }
        precondition(new != old && queue.head(worker: new) == 7)
    } else {
        let owner = replacement ?? old
        precondition((replacement != nil) == (mask & 1 != 0))
        if replacement != nil { precondition(!queue.removeHead(worker: old)) }
        precondition(queue.resumeDeadline(worker: owner, now: base) == base)
        for i in live { precondition(queue.head(worker: owner) == i && queue.removeHead(worker: owner)) }
        precondition(queue.head(worker: owner) == nil)
    }
}
let o = Output(), s = o.session!, run = token(0)
let a = token(1), b = token(1), c = token(2)
let firstCall = o.wifiCallOutput(isCurrent: { run.isCurrent }, setupCurrent: { a.isCurrent })!
let secondCall = o.wifiCallOutput(isCurrent: { run.isCurrent }, setupCurrent: { b.isCurrent })!
let nav = o.wifiNavigationOutput(isCurrent: { run.isCurrent }, setupCurrent: { c.isCurrent })!
firstCall(.init()); nav(.init(), 1)
let callID = s.offered[0].0, navID = s.offered[1].0
precondition(callID != navID && s.offered[0].3 && s.offered[1].2)
a.retire(); precondition(!s.offered[0].4() && s.offered[1].4())
firstCall(.init()); precondition(s.offered.count == 2)
secondCall(.init()); let newID = s.offered[2].0; precondition(newID != callID)
firstCall(nil); precondition(s.offered[3].0 == callID && s.offered[3].1 && s.offered[3].4())
c.retire(); nav(.init(), 2); precondition(s.offered.count == 4)
nav(nil, 0); precondition(s.offered[4].0 == navID && s.offered[4].1)
run.retire(); secondCall(nil); secondCall(.init()); precondition(s.offered.count == 5)
print("PASS: 1,000 concurrent retire calls invoke cleanup once; all 8 queue retirement masks; distinct call/prompt SETUP gates and owner-scoped STOP")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d); (p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(contract),str(p/'main.swift'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],check=True)
assert 'onRetire: scopedAudioRetired' in media
assert 'if let rawCallMic, scopedVoice != nil' in media and 'if setupLifetime.isCurrent { receive(data) }' in media
assert 'if setupLifetime.isCurrent { sink(data) }' in media
assert 'setupCurrent(), slots.wait' in car and 'guard let self, isCurrent(), setupCurrent(),' in car
assert 'scopeSession: true' in receiver and 'scoped.scopedAudioRetired = motorcyclePXC.genericAudioRetirementSink()' in receiver
assert 'lane.pruneRetired { $0.setupLifetime?.isCurrent == false }' in car
assert 'if options.eventDrivenNavigationTail, !isCurrent() { retireInvalidWiFiAudio() }' in link
retire = link[link.index('    func retireInvalidWiFiAudio()'):link.index('    /// Called under the session lock, before the connection/session is removed.')]
assert retire.index('let candidates = withLock') < retire.index('where !candidate.current()') < retire.index('discardPending: true')
assert 'expected == nil || expected == audio.token' in retire and 'audio.pending.removeAll()' in retire
assert 'if audio.confirmed && type == 1 && !discardPending' in retire
assert 'try await conn.writeLock.write(stop.encoded(), to: conn.stream)' in retire
print('PASS: scoped voice and microphone, proactive retirement forwarding, queue admission, stale token STOP guard and existing FIFO transport (static)')

wrapper = media[media.index('                let callMic: CarPlayCallMicSource?'):media.index('                let browser:')]
fixture = '''import Foundation
typealias CarPlayCallMicSource = (@escaping (Data) -> Void, @escaping () -> Void) -> () -> Void
final class Sink {
    var receive: ((Data) -> Void)?
    var unavailable: (() -> Void)?
    var starts = 0; var stops = 0; var reads = 0; var fallbacks = 0
}
func run(scoped: Bool, direct: Bool) {
    let recorder = Sink(), lifetime = ReceiverAudioSetupLifetime(stream: 100, connectionID: 1, codec: "PCM", sampleRate: 16000, channels: 1)
    let setupLifetime = lifetime
    let scopedVoice: Int? = scoped ? 1 : nil
    let rawCallMic: CarPlayCallMicSource? = direct ? { receive, unavailable in
        recorder.starts += 1; recorder.receive = receive; recorder.unavailable = unavailable
        return { recorder.stops += 1 }
    } : nil
    let voiceMicAdmitted = true, privateVehicleVoice = true, streamType = 100, voiceOwner = UUID()
    let callPlayback: Int? = direct ? 1 : nil
    let voice: Int? = 1
    let microphone = (capturePort: Optional(9), unused: 0)
    let format = (sampleRate: 16000, unused: 0)
    let vehicleMicRequest: ((Int, Int, UUID, ((Data) -> Void)?, (() -> Void)?) -> Void)? = { _, _, _, sink, unavailable in
        if let sink { recorder.starts += 1; recorder.receive = sink; recorder.unavailable = unavailable }
        else { recorder.stops += 1 }
    }
'''+wrapper+'''
    let receive: (Data) -> Void = { _ in recorder.reads += 1 }
    let unavailable: () -> Void = { recorder.fallbacks += 1 }
    let cancel: () -> Void
    if let callMic { cancel = callMic(receive, unavailable) }
    else { mic?(receive, unavailable); cancel = { mic?(nil, nil) } }
    precondition(recorder.starts == 1)
    recorder.receive?(Data([1])); recorder.unavailable?()
    lifetime.retire()
    recorder.receive?(Data([2])); recorder.unavailable?()
    precondition(recorder.reads == (scoped ? 1 : 2) && recorder.fallbacks == (scoped ? 1 : 2))
    cancel(); precondition(recorder.stops == 1)
    if scoped {
        if let callMic { _ = callMic(receive, unavailable) } else { mic?(receive, unavailable) }
        precondition(recorder.starts == 1)
    }
}
for scoped in [false,true] { for direct in [false,true] { run(scoped:scoped,direct:direct) } }
print("PASS: four actual microphone wrapper branches: retired callbacks and new activation rejected, cancellation retained, legacy path unchanged")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d); (p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(contract),str(p/'main.swift'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],check=True)

#!/usr/bin/env python3
"""Check the EasyConn PCM routing and the sample-clock pacing contract."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
link = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift").read_text()
output = (ROOT / "App/Protocols/EasyConn/EasyConnVideoOutput.swift").read_text()
receiver = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
pxc_keys = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Protocol/PxcSteering.swift").read_text()

# Preserve both negotiated music rates all the way to the PXC start offer.
assert ': [44100, 48000]).contains(sampleRate)' in link
assert 'wifiAudio[type]?.sampleRate == sampleRate' in link
assert r'\"sampleRate\":\(sampleRate)' in link
assert 'sampleRate: Int(pcm?.sampleRate ?? 0)' in output
for rate, expected in [(44100, 132300), (48000, 144000)]:
    assert rate * 2 * 2 * 750 // 1000 == expected
    assert rate * 20 // 1000 in (882, 960)

assert "telephony: Bool = false" in link
assert "wifiAudio[type]?.telephony == telephony" in link
assert "telephony preempted media queue" in link
assert "sampleRate * channels * 2 * (navigation ? 450 : 750) / 1000" in link
assert "var nextWriteAt: UInt64 = 0" in link
assert "if frame.cmd == pcmCommand" in link
assert "Task.sleep(nanoseconds: wait)" in link
assert "if !telephony, pcm.count <= maxPending" in link
assert "guard audio.confirmed || !telephony else" in link
assert "if accepted && !audio.telephony" in link
assert 'drops["startBufferExpired"' in link
assert "audio.nextWriteAt = now" in link and "45_000_000" not in link
assert "writeStartedAt + packetDuration / 2" in link
assert "lockWaitMaxMs=" in link and "tcpWriteMaxMs=" in link
assert "func wifiCallOutput" in output
assert "telephony: true" in output
assert "let pxcCallAudio" in receiver
assert "if isCall, let pxcCallAudio" in receiver
assert "case 0x1300, 0x1301: return .hookSwitch" in pxc_keys

tail = link[link.index("private func drainNavigationTail("):link.index("/// :10922 read loop")]
assert "let count = min(current.pending.count, current.chunkBytes)" in tail
assert "current.stopCommitted = count == 0" in tail
assert tail.index("await conn.writeLock.release()", tail.index("let finishedAt")) < tail.index("nextWriteAt = startedAt")
assert "UInt64(frames) * 1_000_000_000 / UInt64(audio.sampleRate)" in tail
stop = link[link.index("private func stopWiFiAudio("):link.index("private func drainNavigationTail(")]
assert stop.index("await self.drainNavigationTail") < stop.index("PxcCmd.wifiAudioStop")


# Build267: opt in only via the existing exact generic profile marker, no new protocol field.
options = (ROOT / "App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkOptions.swift").read_text()
bridge = (ROOT / "App/Protocols/EasyConn/EasyConnPxcBridge.swift").read_text()
profile = (ROOT / "App/VehicleProfiles/MotorcycleProfile.swift").read_text()
assert "eventDrivenNavigationTail: Bool = false" in options
assert "options.eventDrivenNavigationTail = rawGenericCanvas" in bridge
assert "rawGenericCanvas: onGenericNegotiation != nil" in output
assert "profile.usesGenericEasyConnMedia ?" in receiver
assert "usesGenericEasyConnMedia: Bool { self == .easyConnGeneric || self == .automotiveEasyConn }" in profile
assert "if options.eventDrivenNavigationTail" in tail and "await waitForNavigationWriter(audio, on: conn)" in tail
assert tail.count("LinkIO.sleep(0.005)") == 1 and tail.index("} else {") < tail.index("LinkIO.sleep(0.005)")
wait = link[link.index("private func waitForNavigationWriter("):link.index("private func drainNavigationTail(")]
assert "withCheckedContinuation" in wait and "current.token == audio.token" in wait
assert "current.navigationWriterWaiter = waiter" in wait and "if !current.writing" in wait
assert "await conn.writeLock.release()" in link and "waiter?.resume(returning: audio.failed ? nil : audio.nextWriteAt)" in link
assert "cancelNavigationWriterWaitLocked()" in link[link.index("func shutdown()"):link.index("var isAlive")]
assert "cancelNavigationWriterWaitLocked()" in link[link.index("private func connectionEnded("):link.index("private func isOpen(")]


def next_write(scheduled_ms: int, actual_start_ms: int) -> int:
    return max(scheduled_ms + 20, actual_start_ms + 10)


# A modest scheduler delay does not accumulate across packets. A late lock
# acquisition can be caught up, with at least half a packet between starts.
assert next_write(45, 48) == 65
assert next_write(65, 67) == 85
assert next_write(85, 116) == 126
assert next_write(126, 126) == 146
assert 48_000 * 2 * 2 * 750 // 1000 == 144_000
assert 48_000 * 2 * 2 * 450 // 1000 == 86_400
print("PASS: EasyConn call routing, separate acknowledged pre-roll, queue bounds and sample-clock pacing (source and timing vectors)")

# Generic pre-pack admission exactly mirrors the existing transport rate policy.
import re
wire_rates=re.search(r'\(navigation \? (\[[0-9, ]+\]) : (\[[0-9, ]+\])\)\.contains\(sampleRate\)',link).groups()
packing=output[output.index('        func offerWiFiAudio(_ buffer:'):output.index('        func reportedGenericCarMicrophoneAdmission()')]
packing_rates=re.search(r'let rates = navigation \? (\[[0-9, ]+\]) : (\[[0-9, ]+\])',packing).groups()
assert wire_rates == packing_rates
assert 'if onGenericNegotiation != nil, let buffer' in packing
assert packing.index('rates.contains(where:') < packing.index('buffer.flatMap(VehiclePCM16.init)')
assert 'conn.offerWiFiAudio(pcm?.data' in packing
print('PASS: generic pre-pack rejection matches existing PXC rate admission; nil stop and dedicated mode unchanged (source wiring)')

# Compile actual generic ACK/idle admission helper, not a translated model.
import subprocess, tempfile
admission = link[link.index('struct WiFiAudioLaneAdmission {'):link.index('final class LinkSession:')]
fixture = '''import Foundation\n''' + admission + '''
for expected: UInt32? in [nil, 1, 2] {
 for current: UInt32? in [nil, 1, 2] {
  for confirmed in [false, true] {
   for failed in [false, true] {
    for retiring in [false, true] {
     let want = expected == nil || (current == expected && confirmed && !failed && !retiring)
     precondition(WiFiAudioLaneAdmission.acknowledgementPumpAllowed(expected: expected, current: current,
         confirmed: confirmed, failed: failed, retiring: retiring) == want)
    }
   }
  }
 }
}
for confirmed in [false, true] {
 let last: UInt64 = 2_000_000_000
 let limit: UInt64 = confirmed ? 350_000_000 : 1_500_000_000
 precondition(!WiFiAudioLaneAdmission.idleExpired(now: last-1, lastPCM: last, confirmed: confirmed))
 precondition(!WiFiAudioLaneAdmission.idleExpired(now: last+limit-1, lastPCM: last, confirmed: confirmed))
 precondition(WiFiAudioLaneAdmission.idleExpired(now: last+limit, lastPCM: last, confirmed: confirmed))
 precondition(!WiFiAudioLaneAdmission.idleExpired(now: last+limit, lastPCM: last+limit-1, confirmed: confirmed))
}
print("PASS: 72 ACK generation and 8 idle deadline cases (production helper)")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(fixture)
    subprocess.run(['swift',str(p)],check=True)
ack = link[link.index('private func acceptWiFiAudioAck('):link.index('private func retireIdleTTS(')]
assert 'expectedAckToken: options.eventDrivenNavigationTail ? audio.token : nil' in ack
assert 'requireIdle: true' in link
assert stop.index('WiFiAudioLaneAdmission.idleExpired') < stop.index('audio.retiring = true')
assert 'if let expectedAckToken' in link and 'current: current?.token' in link

# Execute the actual FIFO writer with a blocking stream. The existing watchdog
# closes only an opted-in socket with an outstanding write, never an idle one.
writer_file = ROOT / 'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/DashProbeClient.swift'
writer = writer_file.read_text().split('actor LinkWriteLock {', 1)[1]
assert 'recoverStalledControlWrites: Bool = false' in options
assert 'options.recoverStalledControlWrites = rawGenericCanvas' in bridge
assert 'trackControlWrites: isControl && options.recoverStalledControlWrites' in link
assert 'closeExpiredWrite(on: conn.stream, timeout: config.stallTimeout)' in link
assert link.count('conn.writeLock.writeAcquired(') == 2
fixture = '''import Foundation
protocol ByteStream: AnyObject, Sendable { func write(_ data: Data) async throws; func close() }
enum TransportError: Error { case closed }
actor LinkWriteLock {''' + writer + r'''
final class RecordingStream: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Error>?
    private var closed = false
    private var calls = 0
    private var closes = 0
    var count: Int { lock.withLock { calls } }
    var closeCount: Int { lock.withLock { closes } }
    func write(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            lock.withLock {
                calls += 1
                if closed { c.resume(throwing: TransportError.closed) }
                else { precondition(waiting == nil); waiting = c }
            }
        }
    }
    func finish() { lock.withLock { let c = waiting; waiting = nil; c?.resume() } }
    func close() { lock.withLock {
        closes += 1; closed = true; let c = waiting; waiting = nil; c?.resume(throwing: TransportError.closed)
    } }
}
func waitForWrite(_ s: RecordingStream, _ count: Int) async {
    for _ in 0..<2000 {
        if s.count == count { return }
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    preconditionFailure("writer failed to start")
}
func check(_ actual: Bool, _ expected: Bool) { precondition(actual == expected) }
func scenario() async {
    let s = RecordingStream(), lock = LinkWriteLock(trackControlWrites: true)
    check(await lock.closeExpiredWrite(on: s, timeout: 8, now: .max), false)
    let first = Task { try await lock.write(Data([1]), to: s) }
    await waitForWrite(s, 1)
    check(await lock.closeExpiredWrite(on: s, timeout: 8, now: 0), false)
    check(await lock.closeExpiredWrite(on: s, timeout: 0, now: .max), false)
    check(await lock.closeExpiredWrite(on: s, timeout: .infinity, now: .max), false)
    check(await lock.closeExpiredWrite(on: s, timeout: 8), false)
    let second = Task { try await lock.write(Data([2]), to: s) }
    check(await lock.closeExpiredWrite(on: s, timeout: 8, now: .max), true)
    check(await lock.closeExpiredWrite(on: s, timeout: 8, now: .max), false)
    for task in [first, second] {
        do { try await task.value; preconditionFailure("retired writer succeeded") }
        catch TransportError.closed {} catch { preconditionFailure("unexpected error") }
    }
    precondition(s.closeCount == 1 && s.count == 1)
    // New connection: old watchdog cannot reach the replacement; completed
    // writes and a merely acquired (idle) lock must never close the stream.
    let next = RecordingStream(), new = LinkWriteLock(trackControlWrites: true)
    await new.acquire()
    check(await new.closeExpiredWrite(on: next, timeout: 8, now: .max), false)
    let writer = Task { try await new.writeAcquired(Data([3]), to: next) }
    await waitForWrite(next, 1); next.finish()
    do { try await writer.value } catch { preconditionFailure("fresh writer failed") }
    await new.release()
    check(await new.closeExpiredWrite(on: next, timeout: 8, now: .max), false)
    precondition(next.closeCount == 0)
    let dedicated = RecordingStream(), original = LinkWriteLock()
    let normal = Task { try await original.write(Data([4]), to: dedicated) }
    await waitForWrite(dedicated, 1)
    check(await original.closeExpiredWrite(on: dedicated, timeout: 8, now: .max), false)
    dedicated.finish()
    do { try await normal.value } catch { preconditionFailure("dedicated writer changed") }
    precondition(dedicated.closeCount == 0)
}
await scenario()
print("PASS: actual FIFO whole-write watchdog, blocked/queued writer retirement, one close, fresh socket, idle and dedicated opt-out")
'''
with tempfile.TemporaryDirectory() as d:
    p = Path(d) / 'main.swift'; p.write_text(fixture)
    subprocess.run(['swift', str(p)], check=True, timeout=45)

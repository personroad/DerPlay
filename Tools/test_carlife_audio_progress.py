#!/usr/bin/env python3
"""Compile actual CarLife Link, session admission and audio pump against deterministic socket fixture.
Network.framework is unavailable on Linux: completion is explicitly delivered on the owner queue.
No fixture pretends to be a physical socket or a receiver playback ACK.
"""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = Path(os.environ.get('DERPLAY_CARLIFE_SOURCE', root / 'App/Protocols/CarLife/CarLifeOutput.swift')).read_text()
def part(start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]
pump = part('    private func scheduleAudio(', '    func callPlaybackSink(')
assert '.milliseconds(10)' not in pump, 'audio backlog still periodically polls'
assert 'waitForAudioProgress' in pump
assert 'retireIfEmpty: true, preserveMusicClock: musicPCM' in pump
assert 'wait <= lane.limit + 100_000_000' in pump
assert 'lane.nextWrite(worker: worker, after: now, duration: packet.duration,' in pump
assert 'if !retiredChannels.isEmpty { refreshProjectionReadiness() }' in source
link = part('private final class Link {', '// MARK: - Framing')
session = part('    func waitForAudioProgress(channel:', '    func audioAAC(')
lane = part('private final class CarLifePCMQueue<Packet>', '/// Counts source frames')
diagnostics = part('private final class CarLifeAudioDiagnostics', '// MARK: - Transport link')
fixture = r'''
import Foundation
final class NWConnection {
    enum SendCompletion { case contentProcessed((Error?) -> Void) }
    enum Failure: Error { case broken }
    var completions: [(Error?) -> Void] = []
    var sent: [Data] = []
    var cancelled = false
    func send(content: Data, completion: SendCompletion) {
        sent.append(content)
        if case .contentProcessed(let cb) = completion { completions.append(cb) }
    }
    func complete(error: Error? = nil) { completions.removeFirst()(error) }
    func cancel() { cancelled = true }
}
// LINK
// LANE
// DIAGNOSTICS
private final class Session {
    var active = true
    var channels: [Int: Link] = [:]
    var attempts = 0
    func audioLinkID(channel: Int) -> UUID? { channels[channel]?.id }
    // SESSION
    func audio(_ buffer: Int, stream: Int, queue: DispatchQueue, onWrite: @escaping (Bool) -> Void) -> String? {
        send(Data([UInt8(buffer)]), channel: stream == 101 ? 4 : 3, onWrite: onWrite)
    }
    func audioAAC(_ aac: Data, rate: Int, onWrite: @escaping (Bool) -> Void) -> String? {
        send(aac, channel: 3, onWrite: onWrite)
    }
    func send(_ data: Data, channel: Int, onWrite: @escaping (Bool) -> Void) -> String? {
        attempts += 1
        guard let link = channels[channel], link.ready else { return "notStreaming" }
        guard link.pendingBytes < 4 else { return "socketBacklog" }
        link.write(data, onWrite: onWrite); return nil
    }
}
private final class Diagnostics {
    var drops: [String] = [], backlogCount = 0, writes = 0
    func drop(_ reason: String, frames: Int, stream: Int, run: UUID) { drops.append(reason) }
    func written(_ frames: Int, stream: Int, run: UUID) { writes += 1 }
    func backlog(stream: Int, run: UUID) { backlogCount += 1 }
    func queued(_ wait: UInt64, stream: Int, run: UUID, scheduledWait: UInt64? = nil) {}
}
private struct QueuedAudio {
    let buffer: Int?; let aac: Data?; let aacRate = 48000
    let stream: Int; let run = UUID(); let linkID: UUID
    let offeredAt: UInt64; let duration: UInt64 = 20_000_000
    let isCurrent: () -> Bool; let frames = 960
}
private final class Output {
    let queue: DispatchQueue
    let session: Session?; let audioDiagnostics = Diagnostics()
    init(_ q: DispatchQueue, _ s: Session) { queue = q; session = s }
    func currentAACCapability(run: UUID) -> Bool? { true }
    func start(_ lane: CarLifePCMQueue<QueuedAudio>, worker: UUID) { drainAudio(lane, worker: worker) }
    // PUMP
}
@main struct Main {
    static func main() {
        let q = DispatchQueue(label: "fixture.carlife")
        let media = NWConnection(), nav = NWConnection()
        let m = Link(connection: media, channel: 3), n = Link(connection: nav, channel: 4)
        let session = Session(), out = Output(q, session)
        let lane = CarLifePCMQueue<QueuedAudio>(limit: 750_000_000)
        let navLane = CarLifePCMQueue<QueuedAudio>(limit: 450_000_000)
        func token(_ lane: CarLifePCMQueue<QueuedAudio>, _ packet: QueuedAudio) -> UUID {
            guard case .start(let id) = lane.offer(packet, duration: packet.duration) else { fatalError("no new worker") }
            return id
        }
        func packet(_ id: UUID, _ stream: Int, aac: Bool = false, age: UInt64 = 0) -> QueuedAudio {
            QueuedAudio(buffer: aac ? nil : 7, aac: aac ? Data([8,9]) : nil, stream: stream, linkID: id,
                        offeredAt: DispatchTime.now().uptimeNanoseconds - age, isCurrent: { true })
        }
        // A never-completed write must appear in timeout evidence even with no completed samples.
        q.sync {
            let blocked = NWConnection(), link = Link(connection: blocked, channel: 2)
            link.write(Data(repeating: 1, count: 64), videoPicture: true)
            link.progressAt = DispatchTime.now() - .seconds(5)
            precondition(link.stalled && link.stallEvidence.contains("pendingBytes=64") && link.stallEvidence.contains("noProgressMs=5"))
            precondition(!link.stallEvidence.contains("oldestPictureMs=none"))
            blocked.complete()
            precondition(!link.stalled && link.stallEvidence.contains("pendingBytes=0") && link.stallEvidence.contains("oldestPictureMs=none"))
        }
        print("PASS: unfinished video write is included in existing timeout evidence; completed write clears pending state")
        // Two independent channels; actual send completion wakes only its own lane.
        q.sync {
            m.ready = true; n.ready = true; session.channels = [3:m,4:n]
            m.write(Data(repeating: 0, count: 4)); n.write(Data(repeating: 0, count: 4))
            out.start(lane, worker: token(lane, packet(m.id, 102, aac: true)))
            out.start(navLane, worker: token(navLane, packet(n.id, 101)))
            precondition(session.attempts == 2 && out.audioDiagnostics.backlogCount == 2)
        }
        Thread.sleep(forTimeInterval: 0.05)
        q.sync {
            precondition(session.attempts == 2, "must not poll every 10ms")
            nav.complete()
        }
        // Wait for async owner-queue wake; bounded fixture-only observation.
        func eventually(_ test: () -> Bool) {
            let end = Date().addingTimeInterval(2)
            while !q.sync(execute: test) { precondition(Date() < end, "wake not observed"); Thread.sleep(forTimeInterval: 0.005) }
        }
        eventually { nav.sent.count == 2 }
        q.sync { precondition(nav.sent.last == Data([7]) && media.sent.count == 1); media.complete() }
        eventually { media.sent.count == 2 }
        q.sync { precondition(media.sent.last == Data([8,9])); media.complete(); nav.complete() }
        eventually { out.audioDiagnostics.writes == 2 }
        print("PASS: real pump no periodic polling; independent AAC/media and PCM/navigation completion, bytes intact")
        // Direct Link: replaced deadline cannot wake a newer waiter; success wins exactly once.
        let conn = NWConnection(), link = Link(connection: conn, channel: 3)
        var wakes = 0
        q.sync {
            link.ready = true
            precondition(!link.waitForAudioProgress(until: .now(), queue: q) { fatalError("idle wake") })
            link.write(Data([1])); link.write(Data([2]))
            precondition(link.waitForAudioProgress(until: .now() + .milliseconds(30), queue: q) { fatalError("replaced waiter woke") })
            precondition(link.waitForAudioProgress(until: .now() + .milliseconds(80), queue: q) { wakes += 1; precondition(link.pendingBytes == 1) })
            conn.complete(); conn.complete()
            precondition(wakes == 1)
        }
        Thread.sleep(forTimeInterval: 0.12)
        q.sync { precondition(wakes == 1); link.write(Data([3])); precondition(link.waitForAudioProgress(until: .now() + .milliseconds(20), queue: q) { wakes += 1 }) }
        eventually { wakes == 2 }
        q.sync { conn.complete(); precondition(wakes == 2); link.write(Data([4])); precondition(link.waitForAudioProgress(until: .now() + .milliseconds(30), queue: q) { fatalError("failed write woke waiter") }); conn.complete(error: NWConnection.Failure.broken); precondition(conn.cancelled) }
        Thread.sleep(forTimeInterval: 0.06)
        q.sync { precondition(wakes == 2) }
        print("PASS: one-shot deadline, completion accounting, replacement, cancellation/error; no double wake")
        // Existing head deadline still drops expired data without emitting packets.
        let expired = CarLifePCMQueue<QueuedAudio>(limit: 750_000_000)
        q.sync {
            m.write(Data(repeating: 1, count: 4))
            out.start(expired, worker: token(expired, packet(m.id, 102, age: 820_000_000)))
        }
        eventually { out.audioDiagnostics.drops.contains("expired") }
        q.sync { precondition(media.sent.count == 3); media.complete() }
        print("PASS: existing expiry deadline, no extra packet")
        // Old worker callback and retired physical link must not consume a new queue head.
        let old = NWConnection(), replacement = NWConnection()
        let a = Link(connection: old, channel: 3), b = Link(connection: replacement, channel: 3)
        let retiring = CarLifePCMQueue<QueuedAudio>(limit: 750_000_000)
        q.sync {
            a.ready = true; b.ready = true; session.channels[3] = a; a.write(Data(repeating: 0, count: 4))
            out.start(retiring, worker: token(retiring, packet(a.id, 102)))
            _ = retiring.clear(); session.channels[3] = b
            precondition(!session.waitForAudioProgress(channel: 3, linkID: a.id, until: .now(), queue: q) { fatalError("retired link accepted") })
            b.write(Data(repeating: 0, count: 4))
            out.start(retiring, worker: token(retiring, packet(b.id, 102)))
            old.complete()
        }
        Thread.sleep(forTimeInterval: 0.05)
        q.sync { precondition(replacement.sent.count == 1); replacement.complete() }
        eventually { replacement.sent.count == 2 }
        q.sync { precondition(replacement.sent.last == Data([7])); replacement.complete() }
        print("PASS: old worker/link cannot consume replacement audio")
        // Same physical link and run: SETUP replacement alone must invalidate
        // queued PCM/AAC after an outstanding TCP write finally completes.
        for aac in [false, true] {
            let socket = NWConnection(), current = Link(connection: socket, channel: 3)
            let pending = CarLifePCMQueue<QueuedAudio>(limit: 750_000_000)
            let oldSetup = ReceiverAudioSetupLifetime(stream: 102, connectionID: 7, codec: aac ? "AAC-LC" : "PCM", sampleRate: 48000, channels: 2)
            let newSetup = ReceiverAudioSetupLifetime(stream: 102, connectionID: 7, codec: "PCM", sampleRate: 48000, channels: 2)
            q.sync {
                current.ready = true; session.channels[3] = current
                current.write(Data(repeating: 0, count: 4))
                let stale = QueuedAudio(buffer: aac ? nil : 9, aac: aac ? Data([9,9]) : nil,
                    stream: 102, linkID: current.id, offeredAt: DispatchTime.now().uptimeNanoseconds,
                    isCurrent: { oldSetup.isCurrent })
                out.start(pending, worker: token(pending, stale))
                oldSetup.retire()
                let fresh = QueuedAudio(buffer: 6, aac: nil, stream: 102, linkID: current.id,
                    offeredAt: DispatchTime.now().uptimeNanoseconds, isCurrent: { newSetup.isCurrent })
                guard case .queued = pending.offer(fresh, duration: fresh.duration) else { fatalError("expected existing worker") }
                socket.complete()
            }
            eventually { socket.sent.count == 2 }
            q.sync { precondition(socket.sent.last == Data([6])); socket.complete() }
        }
        print("PASS: same-link PCM/AAC SETUP retirement rejects queued old packets after blocked TCP completion")
        // Synthetic monotonic time: compare the original and optimized sample
        // boundaries, FIFO and capacity; not a receiver playback simulation.
        for rate in [8000, 16000, 24000, 32000, 44100, 48000] {
            let duration = UInt64(1024) * 1_000_000_000 / UInt64(rate)
            let base = DispatchTime(uptimeNanoseconds: 10_000_000_000)
            let count = min(18, Int(750_000_000 / duration))
            let before = CarLifePCMQueue<Int>(limit: 750_000_000)
            let after = CarLifePCMQueue<Int>(limit: 750_000_000)
            func load(_ lane: CarLifePCMQueue<Int>) -> UUID {
                guard case .start(let token) = lane.offer(0, duration: duration) else { fatalError() }
                for i in 1..<count { guard case .queued = lane.offer(i, duration: duration) else { fatalError() } }
                precondition(lane.resumeDeadline(worker: token, now: base) == base)
                return token
            }
            let oldToken = load(before), token = load(after)
            var at = base
            for i in 0..<count {
                precondition(before.head(worker: oldToken) == i && after.headWithDeadline(worker: token)?.0 == i)
                precondition(after.headWithDeadline(worker: token)?.1 == at)
                precondition(before.removeHead(worker: oldToken) && after.removeHead(worker: token))
                let oldNext = before.nextWrite(worker: oldToken, after: at, duration: duration)!
                let newNext = after.nextWrite(worker: token, after: at, duration: duration, retireIfEmpty: true, preserveMusicClock: true)
                precondition(i == count - 1 ? newNext == nil : newNext == oldNext)
                at = oldNext
            }
            // Producer arriving before the former empty callback must respect
            // exactly the preserved boundary, not immediately send its packet.
            guard case .start(let fresh) = after.offer(99, duration: duration) else { fatalError("empty wake not retired") }
            precondition(after.resumeDeadline(worker: fresh, now: at - .nanoseconds(1)) == at)
            precondition(after.head(worker: token) == nil && after.head(worker: fresh) == 99)
            // Producer arrives between removal and scheduling: existing worker must continue.
            precondition(after.removeHead(worker: fresh))
            guard case .queued = after.offer(100, duration: duration) else { fatalError("lost worker") }
            let boundary = after.nextWrite(worker: fresh, after: at, duration: duration, retireIfEmpty: true, preserveMusicClock: true)!
            precondition(boundary == at + .nanoseconds(Int(duration)))
            precondition(after.head(worker: fresh) == 100)
            precondition(after.removeHead(worker: fresh))
            precondition(after.nextWrite(worker: fresh, after: boundary, duration: duration, retireIfEmpty: true, preserveMusicClock: true) == nil)
            guard case .start(let later) = after.offer(101, duration: duration) else { fatalError() }
            let late = boundary + .nanoseconds(Int(duration)) + .milliseconds(50)
            precondition(after.resumeDeadline(worker: later, now: late) == late)
            precondition(after.clear() == [101])
            precondition(after.nextWrite(worker: later, after: late, duration: duration, retireIfEmpty: true, preserveMusicClock: true) == nil)
        }
        print("PASS: six rates, same FIFO/sample boundaries, no empty wake, both producer interleavings, long gap and retirement")
        // AAC/navigation retain their original minimum sample boundary.
        for rate in [8000, 16000, 24000, 32000, 44100, 48000] {
            for frames in [160, 480, 1024, 4096] {
                let duration = UInt64(frames) * 1_000_000_000 / UInt64(rate)
                let lane = CarLifePCMQueue<Int>(limit: 750_000_000)
                let base = DispatchTime(uptimeNanoseconds: 30_000_000_000)
                guard case .start(let worker) = lane.offer(1, duration: duration) else { fatalError() }
                precondition(lane.resumeDeadline(worker: worker, now: base) == base)
                precondition(lane.removeHead(worker: worker))
                let late = base + .nanoseconds(Int(duration * 2))
                let boundary = late + .nanoseconds(Int(duration / 2))
                precondition(lane.nextWrite(worker: worker, after: late, duration: duration, retireIfEmpty: true) == nil)
                guard case .start(let fresh) = lane.offer(2, duration: duration) else { fatalError() }
                precondition(lane.resumeDeadline(worker: fresh, now: late) == boundary)
                precondition(lane.head(worker: worker) == nil && lane.head(worker: fresh) == 2)
            }
        }
        print("PASS: 24 non-music AAC/navigation pacing and idle-retirement cases")
        // Late timer callbacks must not move the nominal boundary forward.
        let unit: UInt64 = 20_000_000
        let base = DispatchTime(uptimeNanoseconds: 20_000_000_000)
        let paced = CarLifePCMQueue<Int>(limit: 750_000_000)
        guard case .start(let worker) = paced.offer(1, duration: unit) else { fatalError() }
        for i in 2...4 { guard case .queued = paced.offer(i, duration: unit) else { fatalError() } }
        precondition(paced.resumeDeadline(worker: worker, now: base) == base)
        precondition(paced.removeHead(worker: worker))
        precondition(paced.nextWrite(worker: worker, after: base + .milliseconds(15), duration: unit, preserveMusicClock: true) == base + .milliseconds(20))
        precondition(paced.removeHead(worker: worker))
        let stalled = base + .seconds(2)
        precondition(paced.nextWrite(worker: worker, after: stalled, duration: unit, preserveMusicClock: true) == stalled)
        precondition(paced.removeHead(worker: worker))
        precondition(paced.nextWrite(worker: worker, after: stalled, duration: unit, preserveMusicClock: true) == stalled + .milliseconds(20))
        print("PASS: music PCM preserves nominal boundary for late callbacks; after stall at most one immediately due packet, no rate or PCM changes")
        // Replay an idealized 44.1 kHz burst: 18 packets x 1024 samples.
        let duration = UInt64(1024) * 1_000_000_000 / 44100
        let mean = duration * 17 / 2
        precondition(mean / 1_000_000 == 197)
        let d = CarLifeAudioDiagnostics(), run = UUID()
        let past = DispatchTime.now().uptimeNanoseconds - 3_000_000_000
        d.receive(2048, stream: 102, run: run, now: past)
        d.queued(230_000_000, stream: 102, run: run, scheduledWait: 220_000_000)
        d.queued(24_000_000, stream: 102, run: run, scheduledWait: 20_000_000)
        d.queued(850_000_000, stream: 102, run: run) // drop/unsupported sample excluded from split
        d.queued(90_000_000, stream: 102, run: UUID(), scheduledWait: 0) // retired run
        d.receive(960, stream: 101, run: run, now: past)
        d.queued(30_000_000, stream: 101, run: run, scheduledWait: 10_000_000)
        let reports = d.report()
        precondition(reports.count == 2)
        let music = reports.first { $0.contains("stream=102") }!
        let navReport = reports.first { $0.contains("stream=101") }!
        precondition(music.contains("queueSamples=3") && music.contains("musicPCMScheduleSamples=2 plannedWaitAvgMs=120 extraWaitAvgMs=7 extraWaitMaxMs=10"))
        precondition(!navReport.contains("musicPCMScheduleSamples"))
        precondition(d.report().isEmpty)
        print("PASS: actual diagnostic window, planned/extra decomposition, drop and retired run isolation, navigation unchanged; ideal 18-packet burst mean 197 ms")
    }
}
'''
with tempfile.TemporaryDirectory() as d:
    f = Path(d) / 'main.swift'; binary = Path(d) / 'test'
    f.write_text(fixture.replace('// LINK', link).replace('// LANE', lane).replace('// DIAGNOSTICS', diagnostics).replace('// SESSION', session).replace('// PUMP', pump))
    subprocess.run(['swiftc', '-swift-version', '5', '-parse-as-library', str(root/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift'), str(f), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

# Build279: transport/session retirement must also retire queued video work.
import sys
subprocess.run([sys.executable, str(root/'Tools/test_carlife_video_queue_retirement.py')],check=True)

# SETUP-bound forwarding ownership (portable recording sink).
subprocess.run([sys.executable, str(root/'Tools/test_scoped_audio_setup.py')],check=True)

# Shared audio regression gate: actual generic PXC FIFO write deadline/retirement.
subprocess.run([sys.executable, str(root/'Tools/test_easyconn_audio.py')],check=True)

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
assert 'wait <= lane.limit + 100_000_000' in pump
assert 'lane.nextWrite(worker: worker, after: now, duration: packet.duration)' in pump
assert 'if !retiredChannels.isEmpty { refreshProjectionReadiness() }' in source
link = part('private final class Link {', '// MARK: - Framing')
session = part('    func waitForAudioProgress(channel:', '    func audioAAC(')
lane = part('private final class CarLifePCMQueue<Packet>', '/// Counts source frames')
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
    func queued(_ wait: UInt64, stream: Int, run: UUID) {}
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
    }
}
'''
with tempfile.TemporaryDirectory() as d:
    f = Path(d) / 'main.swift'; binary = Path(d) / 'test'
    f.write_text(fixture.replace('// LINK', link).replace('// LANE', lane).replace('// SESSION', session).replace('// PUMP', pump))
    subprocess.run(['swiftc', '-swift-version', '5', '-parse-as-library', str(f), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

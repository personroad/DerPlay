import Foundation
import XCTest
import DerPlayIntegrationContracts
@testable import DerPlayCore

final class DiscoveryAudioTests: XCTestCase {
    private final class Connection {
        var address = ""
        var closed = false
    }
    private final class Fixture: @unchecked Sendable {
        private let lock = NSLock()
        private var opened: [Connection] = []
        func open() -> Connection {
            lock.lock(); defer { lock.unlock() }
            let socket = Connection(); opened.append(socket); return socket
        }
        var sockets: [Connection] { lock.lock(); defer { lock.unlock() }; return opened }
    }
    private enum Failure: Error { case unavailable, cancelled }

    func testDiscoveryRetainsOriginalSubnetsAndPriority() {
        let candidates = DeviceDiscovery.candidates(localIP: "10.20.3.12", netmask: "255.255.0.0", previousIP: "10.20.8.40")
        XCTAssertEqual(candidates.prefix(4), ["10.20.8.40", "10.20.0.1", "10.20.3.1", "10.20.3.254"])
        XCTAssertLessThanOrEqual(candidates.count, 256)
        XCTAssertFalse(candidates.contains("10.20.3.12"))
        XCTAssertEqual(DeviceDiscovery.candidates(localIP: "10.0.0.1", netmask: "255.255.255.254", previousIP: nil), ["10.0.0.0"])
        XCTAssertTrue(DeviceDiscovery.isOnSameSubnet(localIP: "10.20.3.12", peerIP: "10.20.8.40", netmask: "255.255.0.0"))
        XCTAssertFalse(DeviceDiscovery.isOnSameSubnet(localIP: "10.20.3.12", peerIP: "10.20.8.40", netmask: "255.255.255.0"))
    }

    func testProbeChoosesPriorityNotCompletionOrderAndClosesAllLosers() throws {
        let fixture = Fixture()
        let result = try XCTUnwrap(OrderedDeviceProbe.first(addresses: ["old", "gateway", "failed", "another"], check: {},
            open: fixture.open, connect: { socket, address in
                socket.address = address
                if address == "old" { Thread.sleep(forTimeInterval: 0.03) }
                if address == "failed" { throw Failure.unavailable }
            }, close: { $0.closed = true }))
        XCTAssertEqual(result.address, "old")
        XCTAssertFalse(result.socket.closed)
        XCTAssertEqual(fixture.sockets.count, 4)
        XCTAssertTrue(fixture.sockets.filter { $0 !== result.socket }.allSatisfy(\.closed))
    }

    func testProbeBatchesAndCancellationCloseEverySuccessfulSocket() throws {
        let fixture = Fixture()
        let addresses = (0..<18).map(String.init)
        let result = try XCTUnwrap(OrderedDeviceProbe.first(addresses: addresses, check: {}, open: fixture.open,
            connect: { socket, address in
                socket.address = address; if Int(address)! < 16 { throw Failure.unavailable }
            }, close: { $0.closed = true }))
        XCTAssertEqual(result.address, "16")
        XCTAssertEqual(fixture.sockets.count, 18)
        XCTAssertTrue(fixture.sockets.filter { $0 !== result.socket }.allSatisfy(\.closed))
        let cancelled = Fixture(), owner = Thread.current
        var ownerChecks = 0
        XCTAssertThrowsError(try OrderedDeviceProbe.first(addresses: ["a", "b", "c"], check: {
            if Thread.current === owner { ownerChecks += 1; if ownerChecks == 2 { throw Failure.cancelled } }
        }, open: cancelled.open, connect: { $0.address = $1 }, close: { $0.closed = true })) {
            XCTAssertEqual($0 as? Failure, .cancelled)
        }
        XCTAssertEqual(cancelled.sockets.count, 3)
        XCTAssertTrue(cancelled.sockets.allSatisfy(\.closed))
    }

    func testAutoStartArbitratesStaleProbesAndManualStop() throws {
        var state = DeviceAutoStart<String>()
        let old = try XCTUnwrap(state.begin()); XCTAssertNil(state.begin())
        state.invalidate(); XCTAssertTrue(state.isProbing); XCTAssertNil(state.begin())
        XCTAssertFalse(state.finish(old)); XCTAssertFalse(state.isProbing)
        let current = try XCTUnwrap(state.begin()); XCTAssertFalse(state.finish(old)); XCTAssertTrue(state.isProbing)
        XCTAssertTrue(state.finish(current)); XCTAssertFalse(state.isProbing)
        state.suppressInstrument("mode:ip"); XCTAssertFalse(state.allowsInstrument("mode:ip"))
        XCTAssertTrue(state.allowsInstrument("other:ip")); state.suppressInstrument(nil); XCTAssertTrue(state.allowsInstrument("mode:ip"))
        // Manual stop before we have a network identity must suppress until
        // disconnect or a genuine later network change, not the first callback.
        state.suppressObservedAutomotive(); state.observeAutomotive("A"); XCTAssertFalse(state.allowsAutomotive("A"))
        state.observeAutomotive("A"); XCTAssertFalse(state.allowsAutomotive("A"))
        state.observeAutomotive("B"); XCTAssertTrue(state.allowsAutomotive("B"))
        state.suppressAutomotive("B"); XCTAssertFalse(state.allowsAutomotive("B"))
        state.automotiveDisconnected(); XCTAssertTrue(state.allowsAutomotive("B"))
        state.observeAutomotive("C"); state.suppressObservedAutomotive(); XCTAssertFalse(state.allowsAutomotive("C"))
        state.clearAutomotiveSuppression(); XCTAssertTrue(state.allowsAutomotive("C"))
    }

    func testStartupAddressStabilityAndBoundedRecovery() {
        var wait = NetworkStartupRecovery.Wait()
        XCTAssertFalse(wait.observe(address: nil, foreground: true))
        XCTAssertFalse(wait.observe(address: "A", foreground: true))
        XCTAssertFalse(wait.observe(address: "A", foreground: false))
        XCTAssertTrue(wait.observe(address: "A", foreground: true))
        var recovery = NetworkStartupRecovery(), watch = NetworkStartupRecovery.Watch(initialAddress: "A")
        for _ in 0..<4 { XCTAssertFalse(recovery.shouldRestart(watch: &watch, address: "A", foreground: true)) }
        XCTAssertFalse(recovery.shouldRestart(watch: &watch, address: nil, foreground: true))
        XCTAssertFalse(recovery.shouldRestart(watch: &watch, address: "A", foreground: true))
        XCTAssertFalse(recovery.shouldRestart(watch: &watch, address: "A", foreground: true))
        XCTAssertTrue(recovery.shouldRestart(watch: &watch, address: "A", foreground: true))
        XCTAssertTrue(recovery.hasRestarted)
        var second = NetworkStartupRecovery.Watch(initialAddress: "A")
        for _ in 0..<3 { XCTAssertFalse(recovery.shouldRestart(watch: &second, address: "B", foreground: false)) }
        XCTAssertTrue(recovery.shouldRestart(watch: &second, address: "B", foreground: true))
        XCTAssertEqual(recovery.restartCount, 2)
        var third = NetworkStartupRecovery.Watch(initialAddress: "B")
        for _ in 0..<5 { XCTAssertFalse(recovery.shouldRestart(watch: &third, address: "C", foreground: true)) }
        recovery.resetManualStart(); XCTAssertFalse(recovery.hasRestarted)
    }

    func testAudioRouterFansOutSameDecodedPacketInStableOrder() {
        let packet = ProjectionDecodedAudioPacket(buffer: 42, streamID: 7, browserClockMicroseconds: 123_456)
        var received: [String] = []
        let router = AudioRouter<Int>(outputs: [
            { value in
                XCTAssertEqual(value.buffer, packet.buffer)
                XCTAssertEqual(value.streamID, packet.streamID)
                XCTAssertEqual(value.browserClockMicroseconds, packet.browserClockMicroseconds)
                received.append("first")
            },
            { value in
                XCTAssertEqual(value.buffer, packet.buffer)
                received.append("second")
            }
        ])

        router.publish(packet)
        XCTAssertEqual(received, ["first", "second"])
    }

    func testAudioRouterWithNoOutputsDoesNotRetainOrTransformPackets() {
        let router = AudioRouter<Int>(outputs: [])
        router.publish(ProjectionDecodedAudioPacket(buffer: 99, streamID: 3, browserClockMicroseconds: 1))
    }

    func testAudioRouterFansOutTheSameBufferReferenceWithoutCopying() {
        final class Buffer {}
        let source = Buffer()
        var observed: [Buffer] = []
        let router = AudioRouter<Buffer>(outputs: [
            { observed.append($0.buffer) },
            { observed.append($0.buffer) }
        ])
        router.publish(ProjectionDecodedAudioPacket(
            buffer: source, streamID: 101, browserClockMicroseconds: 987_654
        ))
        XCTAssertEqual(observed.count, 2)
        XCTAssertTrue(observed[0] === source)
        XCTAssertTrue(observed[1] === source)
    }

    func testAudioRouterDoesNotRetainOrReuseDecodedBuffersAcrossPackets() {
        final class Buffer {}
        weak var previous: Buffer?
        var deliveries = 0
        let router = AudioRouter<Buffer>(outputs: [
            { packet in
                XCTAssertEqual(packet.streamID, 102)
                XCTAssertEqual(packet.browserClockMicroseconds, UInt64(deliveries / 2 + 1))
                XCTAssertTrue(packet.buffer === previous)
                deliveries += 1
            },
            { packet in
                XCTAssertTrue(packet.buffer === previous)
                deliveries += 1
            }
        ])
        for stamp in 1...100 {
            do {
                let buffer = Buffer()
                previous = buffer
                router.publish(.init(buffer: buffer, streamID: 102,
                                     browserClockMicroseconds: UInt64(stamp)))
            }
            XCTAssertNil(previous, "Router must not retain decoded buffers after delivery")
        }
        XCTAssertEqual(deliveries, 200)
    }

    func testAudioFlowRejectsInvalidFrameArithmetic() {
        var flow = AudioPlaybackFlow()
        XCTAssertFalse(flow.canEnqueue(frames: -1, sampleRate: 48000))
        XCTAssertFalse(flow.canEnqueue(frames: Int.max, sampleRate: Int.max))
        XCTAssertFalse(flow.beginPlaybackAttempt(now: .infinity))
        XCTAssertTrue(flow.beginPlaybackAttempt(now: 1))
        flow.scheduled(frames: 1920)
        flow.scheduled(frames: -1)
        flow.scheduled(frames: Int.max)
        XCTAssertEqual(flow.queuedFrames, 1920)
        XCTAssertFalse(flow.readyToResume(sampleRate: Int.max, isAAC: true))
        XCTAssertTrue(flow.readyToResume(sampleRate: 48000, isAAC: false))
        XCTAssertFalse(flow.played(frames: Int.min))
        XCTAssertTrue(flow.played(frames: Int.max))
        XCTAssertEqual(flow.queuedFrames, 0)
    }

    func testAudioQueueResetRestoresPrebufferAndRetryState() {
        var flow = AudioPlaybackFlow()
        XCTAssertTrue(flow.beginPlaybackAttempt(now: 10))
        flow.scheduled(frames: 1920)
        XCTAssertTrue(flow.readyToResume(sampleRate: 48000, isAAC: false))
        flow.clearQueue()
        XCTAssertEqual(flow.queuedFrames, 0)
        XCTAssertTrue(flow.buffering)
        XCTAssertTrue(flow.beginPlaybackAttempt(now: 10.1))
        flow.scheduled(frames: 1919)
        XCTAssertFalse(flow.readyToResume(sampleRate: 48000, isAAC: false))
        flow.scheduled(frames: 1)
        XCTAssertTrue(flow.readyToResume(sampleRate: 48000, isAAC: false))
    }

    func testAudioPrivacyAndIndependentPlaybackFlows() {
        let policy: any ProjectionAudioPolicy = DerPlayAudioPolicy()
        for browser in [false, true] { for privacy in [false, true] { for microphone in [false, true] {
            XCTAssertEqual(policy.route(browserAvailable: browser, privatePlayback: privacy, microphoneRequested: microphone),
                           browser && !privacy && !microphone ? .browser : .local)
        } } }
        var a = policy.makePlaybackFlow(), b = policy.makePlaybackFlow()
        XCTAssertTrue(a.beginPlaybackAttempt(now: 1)); XCTAssertFalse(a.beginPlaybackAttempt(now: 1.499))
        XCTAssertTrue(a.beginPlaybackAttempt(now: 1.5)); XCTAssertTrue(b.beginPlaybackAttempt(now: 1))
        a.scheduled(frames: 1919)
        XCTAssertFalse(a.readyToResume(sampleRate: 48000, isAAC: false)); a.scheduled(frames: 1)
        XCTAssertTrue(a.readyToResume(sampleRate: 48000, isAAC: false))
        XCTAssertFalse(a.readyToResume(sampleRate: 48000, isAAC: false))
        XCTAssertTrue(a.canEnqueue(frames: 94080, sampleRate: 48000))
        XCTAssertFalse(a.canEnqueue(frames: 94081, sampleRate: 48000))
        XCTAssertFalse(a.played(frames: 1919)); XCTAssertTrue(a.played(frames: 1)); XCTAssertEqual(a.underruns, 1)
        XCTAssertFalse(a.played(frames: 10)); XCTAssertEqual(a.underruns, 1)
        XCTAssertEqual(b.queuedFrames, 0)
        b.scheduled(frames: 8639); XCTAssertFalse(b.readyToResume(sampleRate: 48000, isAAC: true))
        b.scheduled(frames: 1); XCTAssertTrue(b.readyToResume(sampleRate: 48000, isAAC: true))
        b.clearQueue(); XCTAssertEqual(b.queuedFrames, 0)
    }
}

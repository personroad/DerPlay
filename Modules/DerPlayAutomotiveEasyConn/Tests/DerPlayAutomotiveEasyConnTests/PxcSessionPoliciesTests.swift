import XCTest
@testable import DerPlayAutomotiveEasyConn

final class PxcSessionPoliciesTests: XCTestCase {
    private enum Failure: Error, Equatable { case first, second }

    func testLifecycleRetainsFirstFailureAndClosesExactlyOnce() {
        var lifecycle = PxcSessionLifecycle()
        XCTAssertFalse(lifecycle.closed)
        XCTAssertFalse(lifecycle.releasingSockets)
        XCTAssertNil(lifecycle.failure)

        XCTAssertTrue(lifecycle.recordFailure(Failure.first))
        XCTAssertFalse(lifecycle.recordFailure(Failure.second))
        XCTAssertEqual(lifecycle.failure as? Failure, .first)

        XCTAssertTrue(lifecycle.beginClose())
        XCTAssertTrue(lifecycle.closed)
        XCTAssertTrue(lifecycle.releasingSockets)
        XCTAssertFalse(lifecycle.beginClose())
        XCTAssertFalse(lifecycle.recordFailure(Failure.second))

        lifecycle.finishClose()
        XCTAssertTrue(lifecycle.closed)
        XCTAssertFalse(lifecycle.releasingSockets)
        XCTAssertFalse(lifecycle.beginClose())
        XCTAssertEqual(lifecycle.failure as? Failure, .first)
    }

    func testLifecycleCanCloseWithoutPriorFailure() {
        var lifecycle = PxcSessionLifecycle()
        XCTAssertTrue(lifecycle.beginClose())
        XCTAssertFalse(lifecycle.recordFailure(Failure.first))
        lifecycle.finishClose()
        XCTAssertNil(lifecycle.failure)
        XCTAssertTrue(lifecycle.closed)
    }

    func testRoutePriorityForAllSixteenInputCombinations() {
        for available in [false, true] {
            for request in [false, true] {
                for legacy in [false, true] {
                    for fordPlain in [false, true] {
                        let actual = PxcSessionRoute.select(openCfMotoAvailable: available,
                            requestsOpenCfMoto: request, legacy: legacy, fordPlain: fordPlain)
                        let expected: PxcSessionRoute = available && (request || legacy)
                            ? .openCfMoto
                            : (legacy ? .legacyUnavailable : (fordPlain ? .nativeFordPlain : .nativeAuthenticated))
                        XCTAssertEqual(actual, expected,
                            "available=\(available) request=\(request) legacy=\(legacy) ford=\(fordPlain)")
                    }
                }
            }
        }
    }

    func testAuthenticationFailureNeverChangesAnExplicitlySelectedRoute() {
        XCTAssertEqual(PxcSessionRoute.select(openCfMotoAvailable: false,
            requestsOpenCfMoto: false, legacy: false, fordPlain: true), .nativeFordPlain)
        XCTAssertEqual(PxcSessionRoute.select(openCfMotoAvailable: false,
            requestsOpenCfMoto: false, legacy: false, fordPlain: false), .nativeAuthenticated)
    }
}

final class PxcPullStateTests: XCTestCase {
    func testCoalescingAndUnboundedDialectsRemainDistinct() {
        var pulls = PxcPullState()
        XCTAssertNil(pulls.take())
        for n in 0..<100 { XCTAssertTrue(pulls.receive(mode: .coalescing, at: Double(n))) }
        XCTAssertEqual(pulls.pending, 1)
        XCTAssertEqual(pulls.lastRequestAt, 99)
        XCTAssertEqual(pulls.take(), 0)
        XCTAssertNil(pulls.take())
        for n in 0..<100 { XCTAssertTrue(pulls.receive(mode: .everyPull, at: Double(n))) }
        XCTAssertEqual(pulls.pending, 100)
        for _ in 0..<100 { XCTAssertEqual(pulls.take(), 0) }
        XCTAssertNil(pulls.take())
    }
    func testBoundedPullRejectsOverflowWithoutChangingState() {
        var pulls = PxcPullState()
        for n in 0..<64 { XCTAssertTrue(pulls.receive(mode: .boundedEveryPull, at: Double(n))) }
        XCTAssertFalse(pulls.receive(mode: .boundedEveryPull, at: 99))
        XCTAssertEqual(pulls.pending, 64)
        XCTAssertEqual(pulls.lastRequestAt, 63)
        XCTAssertEqual(pulls.take(), 0)
        XCTAssertTrue(pulls.receive(mode: .boundedEveryPull, at: 100))
        XCTAssertEqual(pulls.pending, 64)
    }
    func testRestartInvalidatesPreviouslyTakenAndQueuedPulls() {
        var pulls = PxcPullState()
        XCTAssertTrue(pulls.receive(mode: .boundedEveryPull, at: 1))
        XCTAssertTrue(pulls.receive(mode: .boundedEveryPull, at: 2))
        let old = pulls.take()!
        XCTAssertTrue(pulls.hasQueued(generation: old))
        pulls.restart()
        XCTAssertFalse(pulls.hasQueued(generation: old))
        XCTAssertNil(pulls.take())
        XCTAssertEqual(pulls.lastRequestAt, 2)
        XCTAssertTrue(pulls.receive(mode: .boundedEveryPull, at: 3))
        XCTAssertFalse(pulls.hasQueued(generation: old))
        XCTAssertTrue(pulls.hasQueued(generation: old + 1))
        XCTAssertEqual(pulls.take(), old + 1)
    }
}

final class PxcSessionVariantTests: XCTestCase {
    func testAllHistoricalVariantPolicies() {
        let expected: [(PxcSessionVariant, Bool, Bool, Bool, Bool, Bool, Bool)] = [
            (.standard,false,false,false,false,false,false),
            (.standardHeartbeat,false,false,false,true,false,false),
            (.storr500,true,false,false,false,false,false),
            (.ns150la,true,true,true,false,true,false),
            (.ns125la,false,false,false,false,true,false),
            (.ns150gx25,true,true,true,false,true,false),
            (.yilianTravel,false,false,false,false,false,false),
            (.qj600RS,false,false,false,true,false,false),
            (.ufr150vvl,false,false,true,false,false,false),
            (.easyConnLegacy,false,false,false,false,false,false),
            (.zontes150D,true,false,true,false,false,true),
            (.cfmoto800MTX,true,false,false,true,false,false),
            (.voge250RR,false,false,true,false,false,false),
            (.nwt150Pro2025,false,false,false,false,false,false)
        ]
        XCTAssertEqual(expected.map { $0.0 }, PxcSessionVariant.allCases)
        for (variant, skip, wake, pull, heartbeat, honda, zontes) in expected {
            XCTAssertEqual(variant.skipsEasyConnDiscovery, skip)
            XCTAssertEqual(variant.usesWakeProbe, wake)
            XCTAssertEqual(variant.respondsToEveryPull, pull)
            XCTAssertEqual(variant.sendsControlHeartbeat, heartbeat)
            XCTAssertEqual(variant.packageName, honda ? "com.sundirohonda.app" : nil)
            XCTAssertEqual(variant.reverseMediaPorts.media, zontes ? 10711 : 10921)
            XCTAssertEqual(variant.reverseMediaPorts.video, zontes ? 10710 : 10920)
            let expectedMode: PxcPullState.Mode = variant == .voge250RR || variant == .ufr150vvl
                ? .boundedEveryPull : (pull ? .everyPull : .coalescing)
            XCTAssertEqual(variant.pullMode(fordPlain: false), expectedMode)
            XCTAssertEqual(variant.pullMode(fordPlain: true), .boundedEveryPull)
        }
    }
}


final class PxcTouchOwnershipTests: XCTestCase {
    private final class Socket {}
    private func touch(_ phase: AutomotiveEasyConnAdapter.TouchEvent.Phase, _ slot: Int) -> AutomotiveEasyConnAdapter.TouchEvent {
        .init(phase: phase, x: 100, y: 200, slot: slot)
    }

    func testSocketOwnershipAndMultiContactRelease() {
        let old = Socket(), next = Socket()
        var touches = PxcTouchOwnership<Socket>()
        XCTAssertFalse(touches.accept(touch(.move, 0), from: old))
        XCTAssertTrue(touches.accept(touch(.down, 0), from: old))
        XCTAssertTrue(touches.accept(touch(.down, 1), from: old))
        XCTAssertFalse(touches.accept(touch(.down, 1), from: old))
        XCTAssertFalse(touches.accept(touch(.down, 2), from: next))
        XCTAssertFalse(touches.accept(touch(.up, 0), from: next))
        XCTAssertTrue(touches.accept(touch(.up, 0), from: old))
        XCTAssertFalse(touches.accept(touch(.move, 0), from: old))
        XCTAssertFalse(touches.accept(touch(.down, 0), from: next))
        XCTAssertTrue(touches.accept(touch(.up, 1), from: old))
        XCTAssertTrue(touches.accept(touch(.down, 0), from: next))
        XCTAssertFalse(touches.release(old))
        XCTAssertTrue(touches.accept(touch(.move, 0), from: next))
        XCTAssertTrue(touches.release(next))
        XCTAssertFalse(touches.release(next))
    }

    func testReconfigurationAndShutdownReleaseExactlyOnce() {
        let old = Socket(), next = Socket()
        var touches = PxcTouchOwnership<Socket>()
        XCTAssertTrue(touches.accept(touch(.down, 42), from: old))
        XCTAssertTrue(touches.reset())
        XCTAssertFalse(touches.reset())
        XCTAssertFalse(touches.accept(touch(.up, 42), from: old))
        XCTAssertTrue(touches.accept(touch(.down, 42), from: next))
        XCTAssertFalse(touches.release(old))
        XCTAssertTrue(touches.reset())
    }
}

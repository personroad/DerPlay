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

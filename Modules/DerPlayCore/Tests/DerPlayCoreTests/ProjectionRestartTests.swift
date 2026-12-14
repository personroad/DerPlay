import XCTest
@testable import DerPlayCore

final class ProjectionRestartTests: XCTestCase {
    func testPerformanceBudgetAndPendingReason() {
        let policy = ProjectionRestartCoordinator()
        XCTAssertNil(policy.lightenIfNeeded(enabled: false, running: true))
        XCTAssertNil(policy.lightenIfNeeded(enabled: true, running: false))
        XCTAssertEqual(policy.lightenIfNeeded(enabled: true, running: true), 1)
        XCTAssertEqual(policy.request(reason: "first", foreground: false), .deferred)
        XCTAssertEqual(policy.request(reason: "second", foreground: false), .deferred)
        XCTAssertEqual(policy.takePending(), "second")
        XCTAssertNil(policy.takePending())
        XCTAssertEqual(policy.performance.restartCount, 0)
        XCTAssertTrue(policy.admitPerformanceRestart())
        XCTAssertEqual(policy.lightenIfNeeded(enabled: true, running: true), 2)
        XCTAssertNil(policy.lightenIfNeeded(enabled: true, running: true))
        XCTAssertEqual(policy.request(reason: "active", foreground: true), .restart)
        XCTAssertTrue(policy.admitPerformanceRestart())
        XCTAssertFalse(policy.admitPerformanceRestart())
        XCTAssertEqual(policy.request(reason: "exhausted", foreground: false), .exhausted)
        XCTAssertNil(policy.takePending())
        let state = policy.performance
        policy.resetManualProjection()
        XCTAssertEqual(policy.performance.restartCount, 0)
        policy.restorePerformance(state)
        XCTAssertEqual(policy.performance.lightLevel, 2)
        XCTAssertEqual(policy.performance.restartCount, 2)
    }
    func testBackgroundRecoveryAndIndependentBudget() {
        let policy = ProjectionRestartCoordinator()
        XCTAssertFalse(policy.beginBackgroundRecovery(eligible: false))
        XCTAssertTrue(policy.beginBackgroundRecovery(eligible: true))
        XCTAssertFalse(policy.beginBackgroundRecovery(eligible: true))
        XCTAssertEqual(policy.backgroundState, .awaitingVideo)
        XCTAssertTrue(policy.timeOutBackgroundRecovery())
        XCTAssertFalse(policy.timeOutBackgroundRecovery())
        XCTAssertFalse(policy.beginBackgroundRecovery(eligible: true))
        XCTAssertTrue(policy.receiveBrowserVideo())
        XCTAssertFalse(policy.receiveBrowserVideo())
        XCTAssertTrue(policy.beginBackgroundRecovery(eligible: true))
        XCTAssertTrue(policy.receiveBrowserVideo())
        XCTAssertFalse(policy.timeOutBackgroundRecovery())
        XCTAssertEqual(policy.performance.restartCount, 0)
        XCTAssertEqual(policy.request(reason: "stop", foreground: false), .deferred)
        policy.clearPending()
        XCTAssertNil(policy.takePending())
        policy.performAutomatic { XCTAssertTrue(policy.isAutomatic) }
        XCTAssertFalse(policy.isAutomatic)
        policy.performAutomatic(false) { XCTAssertFalse(policy.isAutomatic) }
        XCTAssertFalse(policy.isAutomatic)
    }
}

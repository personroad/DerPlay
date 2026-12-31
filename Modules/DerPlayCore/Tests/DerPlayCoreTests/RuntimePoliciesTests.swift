import Foundation
import XCTest
import DerPlayIntegrationContracts
@testable import DerPlayCore

final class RuntimePoliciesTests: XCTestCase {
    func testPreviewBacklogResumesOnlyAtKeyframeAndPreservesOutstandingDeliveries() {
        var flow = LocalPreviewFlow(limit: 12)
        for _ in 0..<12 { XCTAssertEqual(flow.admit(isKeyFrame: false), .deliver) }
        XCTAssertEqual(flow.admit(isKeyFrame: false), .skip)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .skip)
        for _ in 0..<6 { XCTAssertFalse(flow.consumed()) }
        XCTAssertEqual(flow.admit(isKeyFrame: true), .skip) // exactly half is still too full
        XCTAssertTrue(flow.consumed())
        XCTAssertEqual(flow.admit(isKeyFrame: false), .skip)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .deliver)
        XCTAssertEqual(flow.inFlight, 6)
        flow.resetRun()
        XCTAssertEqual(flow.inFlight, 6) // callbacks still in flight from old run
        flow.setEnabled(false)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .skip)
        flow.setEnabled(true)
        XCTAssertEqual(flow.admit(isKeyFrame: false), .deliver)
        for _ in 0..<8 { flow.consumed() }
        XCTAssertEqual(flow.inFlight, 0)
        for _ in 0..<12 { XCTAssertEqual(flow.admit(isKeyFrame: true), .deliver) }
        for _ in 0..<300 { XCTAssertEqual(flow.admit(isKeyFrame: true), .skip) }
        XCTAssertEqual(flow.inFlight, 12)
        var recoveries = 0
        for _ in 0..<12 { if flow.consumed() { recoveries += 1 } }
        XCTAssertEqual(recoveries, 1)
        XCTAssertFalse(flow.consumed())
        XCTAssertEqual(flow.admit(isKeyFrame: false), .skip)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .deliver)
    }
    func testKeyframeThrottleFailureAccountingAndSourceReset() {
        var recovery = KeyFrameRecovery()
        XCTAssertTrue(recovery.request(reason: "first", now: 1_000_000_000))
        XCTAssertEqual(recovery.pendingSince, 1_000_000_000)
        let failedSend = recovery.recordAttempt(now: 1_000_000_000)
        XCTAssertEqual(failedSend.number, 1)
        XCTAssertFalse(recovery.request(reason: "second", now: 1_249_999_999))
        XCTAssertTrue(recovery.request(reason: "second", now: 1_250_000_000))
        let second = recovery.recordAttempt(now: 1_250_000_000)
        XCTAssertEqual(recovery.lastAttemptUptime, 1_250_000_000)
        XCTAssertEqual(second.number, 2); XCTAssertEqual(second.reason, "first")
        XCTAssertTrue(recovery.finishSuccessfulAttempt(second))
        let completion = recovery.arrived(now: 1_500_000_000)
        XCTAssertEqual(completion?.elapsedMilliseconds, 500); XCTAssertEqual(completion?.attempts, 2)
        XCTAssertNil(recovery.arrived(now: 1_600_000_000))
        XCTAssertTrue(recovery.request(reason: "third", now: 2_000_000_000))
        for i in 1...8 {
            let attempt = recovery.recordAttempt(now: 2_000_000_000 + UInt64(i) * 1_000_000_000)
            XCTAssertEqual(attempt.number, i)
            XCTAssertEqual(recovery.finishSuccessfulAttempt(attempt), i < 8)
        }
        XCTAssertNil(recovery.pendingSince)
        recovery.resetSource()
        XCTAssertNil(recovery.lastAttemptUptime)
        XCTAssertTrue(recovery.request(reason: "new source", now: 10_000_000_001))
        XCTAssertEqual(recovery.recordAttempt(now: 10_000_000_001).number, 1)
        recovery.resetRun(); XCTAssertNil(recovery.pendingSince)
    }
    func testNewRecoveryAfterArrivalIsNotStrandedByPreviousThrottle() {
        var recovery = KeyFrameRecovery()
        XCTAssertTrue(recovery.request(reason: "first", now: 1_000_000_000))
        let attempt = recovery.recordAttempt(now: 1_000_000_000)
        XCTAssertTrue(recovery.finishSuccessfulAttempt(attempt))
        XCTAssertNotNil(recovery.arrived(now: 1_100_000_000))
        XCTAssertTrue(recovery.request(reason: "new decoder loss", now: 1_110_000_000))
        XCTAssertEqual(recovery.recordAttempt(now: 1_110_000_000).number, 1)
        XCTAssertFalse(recovery.request(reason: "duplicate", now: 1_120_000_000))
    }
    func testInputCoordinatesReleasesAndLocalAttribution() {
        var state = ProjectionInputState(contactCount: 2)
        let p = TouchPoint(id: 1, x: 1, y: 0.5)
        XCTAssertTrue(state.update(source: "local", points: [p], now: 1).isEmpty)
        state.configure(width: 800, height: 480)
        let down = state.update(source: "local", points: [p], now: 2)[0][0]
        XCTAssertEqual(down.x, 799); XCTAssertEqual(down.y, 240); XCTAssertTrue(down.down)
        let up = state.update(source: "local", points: [], now: 3)[0][0]
        XCTAssertEqual(up.x, down.x); XCTAssertEqual(up.y, down.y); XCTAssertFalse(up.down)
        XCTAssertEqual(state.consumeLocalTap(), 3); XCTAssertNil(state.consumeLocalTap())
        _ = state.update(source: "local", points: [p], now: 4)
        _ = state.update(source: "local", points: [], now: 5)
        _ = state.update(source: "car", points: [p], now: 6)
        XCTAssertNil(state.consumeLocalTap())
        state.resetRun()
        XCTAssertTrue(state.update(source: "car", points: [], now: 7).isEmpty)
        state.configure(width: 10000, height: 100)
        XCTAssertNil(state.configuredCanvas)
        let fallback = state.update(source: "car", points: [p], now: 8)[0][0]
        XCTAssertEqual(fallback.x, 9999); XCTAssertEqual(fallback.y, 50)
    }
    func testRejectedDuplicateSnapshotDoesNotCreateLocalTap() {
        var state = ProjectionInputState(contactCount: 2)
        state.configure(width: 800, height: 480)
        let p = TouchPoint(id: 1, x: 0.5, y: 0.5)
        XCTAssertTrue(state.update(source: "local", points: [p, p], now: 1).isEmpty)
        XCTAssertTrue(state.update(source: "local", points: [], now: 2).isEmpty)
        XCTAssertNil(state.consumeLocalTap())
    }
    func testNonfiniteTouchCannotEnterHIDSlots() {
        var state = ProjectionInputState(contactCount: 2)
        state.configure(width: 800, height: 480)
        let valid = TouchPoint(id: 1, x: 0.5, y: 0.5)
        let invalid = TouchPoint(id: 2, x: .nan, y: 0.5)
        XCTAssertTrue(state.update(source: "local", points: [invalid], now: 1).isEmpty)
        XCTAssertNil(state.consumeLocalTap())
        let down = state.update(source: "local", points: [valid], now: 2)[0][0]
        let up = state.update(source: "local", points: [TouchPoint(id: 1, x: .infinity, y: 0.5)], now: 3)[0][0]
        XCTAssertFalse(up.down)
        XCTAssertEqual(up.x, down.x)
        XCTAssertEqual(up.y, down.y)
        XCTAssertTrue(state.update(source: "local", points: [], now: 4).isEmpty)
    }
    func testListenerResourceRetirementAndReplacement() {
        final class Listener {}
        let owner = ListenerResource<Listener>(), old = Listener(), new = Listener()
        XCTAssertFalse(owner.matches(nil))
        owner.install(old); XCTAssertTrue(owner.matches(old))
        var cancelled = 0
        owner.cancel { XCTAssertTrue($0 === old); cancelled += 1 }
        owner.cancel { _ in XCTFail("duplicate cancellation") }
        owner.install(new); XCTAssertFalse(owner.matches(old)); XCTAssertTrue(owner.matches(new))
        owner.cancel { XCTAssertTrue($0 === new); cancelled += 1 }
        XCTAssertEqual(cancelled, 2)
    }
    func testVehicleSelectionPersistsLegacyKeysAndRetainsUnrelatedProfiles() throws {
        let suite = "DerPlay.Selection.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = UUID(), next = UUID()
        defaults.set(old.uuidString.lowercased(), forKey: "antBMSPeripheral")
        defaults.set("old", forKey: "antBMSName")
        defaults.set("legacy-family", forKey: "bmsFamily." + old.uuidString)
        let store = VehicleSelectionStore(defaults: defaults, keys: .init(identifier: "antBMSPeripheral", name: "antBMSName", profilePrefix: "bmsFamily."))
        XCTAssertEqual(store.identifier, old); XCTAssertEqual(store.name, "old")
        store.save(rawIdentifier: old.uuidString.lowercased(), name: "renamed")
        XCTAssertEqual(store.rawIdentifier, old.uuidString.lowercased()); XCTAssertEqual(store.profile(for: old), "legacy-family")
        store.save(id: next, name: "new", profile: "new-family")
        XCTAssertEqual(defaults.string(forKey: "antBMSPeripheral"), next.uuidString)
        store.clearSelection(); XCTAssertNil(store.identifier); XCTAssertNil(store.name)
        XCTAssertEqual(store.profile(for: next), "new-family")
        store.save(id: old, name: "restored"); store.removeProfile(for: next)
        XCTAssertEqual(store.profile(for: old), "legacy-family"); XCTAssertNil(store.profile(for: next))
        defaults.set("external UI update", forKey: "antBMSName")
        XCTAssertEqual(store.name, "external UI update")
    }
}

extension RuntimePoliciesTests {
    func testInputEndpointDispatchReleaseAndPersistentAppearance() {
        final class Endpoint: ProjectionInputEndpoint {
            var contacts: [[ProjectionPixelContact]] = []
            var controls: [ProjectionControlCommand] = []
            var playback: [ProjectionPlaybackAction] = []
            var appearance: [Bool] = []
            func sendPixelContacts(_ value: [ProjectionPixelContact]) { contacts.append(value) }
            func sendControl(_ value: ProjectionControlCommand) { controls.append(value) }
            func sendPlayback(_ value: ProjectionPlaybackAction) { playback.append(value) }
            func setNightMode(_ value: Bool) { appearance.append(value) }
        }
        let endpoint = Endpoint()
        var input = ProjectionInputState(contactCount: 2)
        input.configure(width: 800, height: 480)
        let point = TouchPoint(id: 1, x: 1, y: 1)
        ProjectionInputState.dispatch(input.update(source: "local", points: [point], now: 1), endpoint: { endpoint })
        ProjectionInputState.dispatch(input.update(source: "local", points: [], now: 2), endpoint: { endpoint })
        XCTAssertEqual(endpoint.contacts.count, 2)
        XCTAssertEqual(endpoint.contacts[0][0], .init(slot: 0, x: 799, y: 479, down: true))
        XCTAssertFalse(endpoint.contacts[1][0].down)
        XCTAssertFalse(ProjectionInputState.press(.home, endpoint: nil))
        XCTAssertTrue(ProjectionInputState.press(.home, endpoint: endpoint))
        XCTAssertEqual(endpoint.controls, [.home])
        input.applyAppearance(to: endpoint); XCTAssertTrue(endpoint.appearance.isEmpty)
        XCTAssertTrue(input.changeAppearance(true)); input.applyAppearance(to: endpoint)
        XCTAssertFalse(input.changeAppearance(true))
        input.resetRun()
        let next = Endpoint(); input.applyAppearance(to: next)
        XCTAssertEqual(endpoint.appearance, [true]); XCTAssertEqual(next.appearance, [true])
        XCTAssertEqual(ProjectionControlCommand.allCases.map(\.rawValue), ["home","back","select","knobPrevious","knobNext","previous","playPause","next","siri","hookSwitch"])
    }
}

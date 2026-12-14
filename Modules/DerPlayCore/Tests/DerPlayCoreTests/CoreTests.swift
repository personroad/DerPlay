import Foundation
import XCTest
import DerPlayIntegrationContracts
@testable import DerPlayCore

final class CoreTests: XCTestCase {
    func testGenerationInvalidatesOldCallbacksEvenOnRepeatedStop() {
        let runtime = DerPlayRuntime(); let first = runtime.generation
        XCTAssertTrue(runtime.isCurrent(first)); runtime.invalidateGeneration()
        XCTAssertFalse(runtime.isCurrent(first)); let second = runtime.generation
        runtime.invalidateGeneration(); XCTAssertFalse(runtime.isCurrent(second))
    }
    func testAsymmetricOutputOrderAndInactiveCleanup() {
        let runtime = DerPlayRuntime(); var events: [String] = []
        runtime.runOutputActions(order: ["B", "A"], actions: ["A": {events.append("A+")}, "B": {events.append("B+")}])
        let stops: [String: () -> Void] = ["A": {events.append("A-")}, "B": {events.append("B-")}, "lease": {events.append("lease-")}]
        runtime.runOutputActions(order: ["A", "lease", "B"], actions: stops)
        runtime.runOutputActions(order: ["A", "lease", "B"], actions: stops)
        XCTAssertEqual(events, ["B+", "A+", "A-", "lease-", "B-", "A-", "lease-", "B-"])
        XCTAssertFalse(DerPlayRuntime.isCompletePlan(order: ["A", "A"], actions: ["A": {}]))
        XCTAssertFalse(DerPlayRuntime.isCompletePlan(order: ["A"], actions: stops))
    }
    func testMediaPreservesBytesCodecKeyframeAndUnknownPTS() {
        let router = MediaRouter(); var received: [ProjectionVideoFrame] = []
        XCTAssertTrue(router.register(id: "browser") { received.append($0) })
        XCTAssertFalse(router.register(id: "browser") { _ in XCTFail("duplicate") })
        let frame = ProjectionVideoFrame(data: Data([0, 0, 1, 0x65]), codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true)
        router.publish(frame)
        XCTAssertEqual(received.count, 1); XCTAssertEqual(received.first?.data, frame.data)
        XCTAssertEqual(received.first?.codec, .h264); XCTAssertEqual(received.first?.isKeyFrame, true)
        XCTAssertNil(received.first?.presentationTimeNanoseconds)
        router.unregister(id: "browser"); router.publish(frame); XCTAssertEqual(received.count, 1)
    }
    func testMediaOrderAndReentrantUnregister() {
        let router = MediaRouter(); var events: [String] = []
        router.register(id: "a") { [weak router] _ in events.append("a"); router?.unregister(id: "b") }
        router.register(id: "b") { _ in events.append("b") }
        let frame = ProjectionVideoFrame(data: Data(), codec: .hevc, presentationTimeNanoseconds: 42, isKeyFrame: false)
        router.publish(frame); router.publish(frame); XCTAssertEqual(events, ["a", "b", "a"])
    }
    func testRegistryRejectsIncompatibleAndDuplicateProviders() throws {
        var registry = ProviderRegistry()
        let good = ProviderDescriptor(id: "mock-bms", version: "1.0", sdkMajor: 1, capabilities: [.vehicleData])
        try registry.register(good)
        XCTAssertThrowsError(try registry.register(good)) { XCTAssertEqual($0 as? ProviderRegistry.RegistrationError, .duplicateID) }
        XCTAssertThrowsError(try registry.register(.init(id: "future", version: "1", sdkMajor: 2, capabilities: [.projectionSource]))) { XCTAssertEqual($0 as? ProviderRegistry.RegistrationError, .incompatibleSDK) }
        XCTAssertEqual(registry.providers(for: .vehicleData), [good]); XCTAssertTrue(registry.providers(for: .projectionSource).isEmpty)
        registry.unregister(id: good.id); XCTAssertTrue(registry.providers(for: .vehicleData).isEmpty)
    }
    func testVehicleDataWithoutProjectionProvider() throws {
        var hub = VehicleDataHub(); let now = Date(timeIntervalSince1970: 100)
        let sample = try XCTUnwrap(VehicleDataSample(observedAt: now, voltage: 48, current: -5, stateOfCharge: 80))
        XCTAssertTrue(hub.update(sourceID: "bms-a", sample: sample))
        XCTAssertEqual(hub.sample(sourceID: "bms-a", now: now.addingTimeInterval(1), maximumAge: 2), sample)
        XCTAssertNil(hub.sample(sourceID: "bms-b", now: now, maximumAge: 2))
        XCTAssertNil(hub.sample(sourceID: "bms-a", now: now.addingTimeInterval(3), maximumAge: 2))
        XCTAssertNil(hub.sample(sourceID: "bms-a", now: now.addingTimeInterval(-1), maximumAge: 2))
        let older = try XCTUnwrap(VehicleDataSample(observedAt: now.addingTimeInterval(-1), voltage: 12))
        XCTAssertFalse(hub.update(sourceID: "bms-a", sample: older)); hub.remove(sourceID: "bms-a")
        XCTAssertNil(hub.sample(sourceID: "bms-a", now: now, maximumAge: 2))
        XCTAssertNil(VehicleDataSample(observedAt: now, stateOfCharge: 101)); XCTAssertNil(VehicleDataSample(observedAt: now, voltage: .nan))
    }
    func testGeometryDoesNotClaimNegotiationAndAudioDoesNotInventPTS() {
        let configured = ProjectionCanvas(width: 800, height: 480)
        let geometry = ProjectionGeometrySnapshot(configured: configured, negotiated: nil)
        XCTAssertEqual(geometry.configured, configured); XCTAssertNil(geometry.negotiated)
        let packet = ProjectionAudioPacket(data: Data([1,2]), format: "opaque", presentationTimeNanoseconds: nil)
        XCTAssertEqual(packet.data, Data([1,2])); XCTAssertNil(packet.presentationTimeNanoseconds)
    }
}

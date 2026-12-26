import Foundation
import XCTest
import DerPlayIntegrationContracts
@testable import DerPlayCore

final class CoreTests: XCTestCase {
    private final class TestSource: DerPlayProvider {
        let descriptor: ProviderDescriptor
        init(id: String = "source", sdk: Int = 1, capabilities: Set<ProviderCapability> = [.projectionSource]) {
            descriptor = .init(id: id, version: "1", sdkMajor: sdk, capabilities: capabilities)
        }
    }

    func testAudioPolicyReadsLiveHostLeaseThroughSDK() {
        var holding = false
        let policy: any ProjectionAudioPolicy = DerPlayAudioPolicy(holdsBackgroundAudioSession: { holding })
        XCTAssertFalse(policy.holdsBackgroundAudioSession())
        holding = true
        XCTAssertTrue(policy.holdsBackgroundAudioSession())
        holding = false
        XCTAssertFalse(policy.holdsBackgroundAudioSession())
    }
    func testGenerationInvalidatesOldCallbacksEvenOnRepeatedStop() {
        final class Resource {}
        let outputs = OutputLifecycle<String, Resource>(resources: Resource(), startupOrder: [], shutdownOrder: [], shutdownActions: [:])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        let first = runtime.generation
        func stop() { runtime.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in }) }
        XCTAssertTrue(runtime.isCurrent(first)); stop()
        XCTAssertFalse(runtime.isCurrent(first)); let second = runtime.generation
        stop(); XCTAssertFalse(runtime.isCurrent(second))
    }
    func testRuntimeOwnsListenerSessionsAndOrderedOutputLifecycle() throws {
        final class Resource {}
        var events: [String] = []
        let outputs = OutputLifecycle(resources: Resource(), startupOrder: ["output"], shutdownOrder: ["output", "lease"], shutdownActions: ["output": { _ in events.append("output-") }, "lease": { _ in events.append("lease-") }])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        let listener = TestSource(), connection = Resource(), session = Resource(), id = UUID()
        try runtime.installSource(listener)
        XCTAssertEqual(runtime.sourceDescriptor, listener.descriptor)
        XCTAssertThrowsError(try runtime.installSource(TestSource(id: "other")))
        XCTAssertTrue(runtime.sessions.admit(id: id, connection: connection, session: session))
        runtime.startOutputs(actions: ["output": { events.append("output+") }])
        let run = runtime.generation
        runtime.stop(cancelListener: { item in
            XCTAssertTrue(item === listener); XCTAssertFalse(runtime.isCurrent(run)); XCTAssertFalse(runtime.isSourceCurrent(listener)); events.append("listener-")
        }, resetBeforeOutputs: { events.append("before") }, resetAfterOutputs: { events.append("after") },
        cancelConnection: { item in XCTAssertTrue(item === connection); events.append("connection-") },
        stopSession: { item in XCTAssertTrue(item === session); events.append("session-") })
        XCTAssertEqual(events, ["output+", "listener-", "before", "output-", "lease-", "after", "connection-", "session-"])
        XCTAssertFalse(runtime.isSourceCurrent(listener)); XCTAssertNil(runtime.sourceDescriptor); XCTAssertEqual(runtime.sessions.connectionCount, 0)
        XCTAssertNil(runtime.sessions.session(id: id))
    }
    func testRuntimeSourceCapabilityAndReplacementWithoutVendor() throws {
        final class Resource {}
        let outputs = OutputLifecycle<String, Resource>(resources: Resource(), startupOrder: [], shutdownOrder: [], shutdownActions: [:])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        XCTAssertNil(runtime.sourceDescriptor)
        runtime.startOutputs(actions: [:]) // actual Core can run with no source installed
        XCTAssertThrowsError(try runtime.installSource(TestSource(sdk: 2)))
        XCTAssertThrowsError(try runtime.installSource(TestSource(capabilities: [.vehicleData])))
        XCTAssertNil(runtime.sourceDescriptor)
        let old = TestSource(), replacement = TestSource(id: "next")
        try runtime.installSource(old)
        XCTAssertTrue(runtime.isSourceCurrent(old))
        runtime.stop(cancelListener: { item in XCTAssertTrue(item === old) }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        try runtime.installSource(replacement)
        XCTAssertFalse(runtime.isSourceCurrent(old)); XCTAssertTrue(runtime.isSourceCurrent(replacement))
        XCTAssertEqual(runtime.sourceDescriptor, replacement.descriptor)
    }
    func testSourceDescriptorCannotInstallAcrossRuntimeRetirement() throws {
        final class Resource {}
        final class Source: DerPlayProvider {
            var onDescriptor: (() -> Void)?
            var descriptor: ProviderDescriptor {
                onDescriptor?()
                return .init(id: "source", version: "1", sdkMajor: 1, capabilities: [.projectionSource])
            }
        }
        let outputs = OutputLifecycle<String, Resource>(resources: Resource(), startupOrder: [], shutdownOrder: [], shutdownActions: [:])
        let runtime = DerPlayRuntime<Resource, Resource, Source, String, Resource>(maximumConnections: 1, outputs: outputs)
        let candidate = Source()
        candidate.onDescriptor = {
            runtime.stop(cancelListener: { _ in XCTFail("unregistered candidate") }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        }
        XCTAssertThrowsError(try runtime.installSource(candidate))
        XCTAssertNil(runtime.sourceDescriptor)
        XCTAssertFalse(runtime.isSourceCurrent(candidate))
        candidate.onDescriptor = nil
        // Clear the baseline's wrongly admitted source before testing restart.
        runtime.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        let replacement = Source()
        let nested = Source()
        replacement.onDescriptor = {
            do { try runtime.installSource(nested); XCTFail("nested registration") }
            catch { }
        }
        try runtime.installSource(replacement)
        XCTAssertTrue(runtime.isSourceCurrent(replacement))
        XCTAssertFalse(runtime.isSourceCurrent(nested))
        replacement.onDescriptor = nil
    }
    func testRuntimeRejectsReentrantStopAndSourceInstallationDuringTeardown() throws {
        final class Resource {}
        var events: [String] = []
        let outputs = OutputLifecycle(resources: Resource(), startupOrder: ["output"], shutdownOrder: ["output"], shutdownActions: ["output": { _ in events.append("output-") }])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        let old = TestSource(), replacement = TestSource(id: "replacement")
        try runtime.installSource(old)
        runtime.stop(cancelListener: { _ in
            events.append("source-")
            let stoppingRun = runtime.generation
            runtime.stop(cancelListener: { _ in events.append("duplicate source-") }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
            XCTAssertEqual(runtime.generation, stoppingRun)
            runtime.startOutputs(actions: ["output": { events.append("unexpected output+") }])
        }, resetBeforeOutputs: {
            do { try runtime.installSource(replacement); XCTFail("accepted replacement during teardown") }
            catch { }
        }, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        XCTAssertEqual(events, ["source-", "output-"])
        XCTAssertNil(runtime.sourceDescriptor)
        if runtime.sourceDescriptor == nil {
            try runtime.installSource(replacement)
            XCTAssertTrue(runtime.isSourceCurrent(replacement))
        }
    }

    func testRuntimeStartsOnlySelectedOutputsInCompatibilityOrder() {
        final class Resource {}
        var events: [String] = []
        let outputs = OutputLifecycle(resources: Resource(), startupOrder: ["a", "b", "c"],
            shutdownOrder: ["c", "b", "a"], shutdownActions: [
                "a": { _ in events.append("a-") },
                "b": { _ in events.append("b-") },
                "c": { _ in events.append("c-") }
            ])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        runtime.startSelectedOutputs(actions: [
            "a": { events.append("a+") },
            "c": { events.append("c+") }
        ], selected: ["c", "a"])
        XCTAssertEqual(events, ["a+", "c+"])
        runtime.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        XCTAssertEqual(Array(events.suffix(3)), ["c-", "b-", "a-"])
        XCTAssertTrue(OutputLifecycle<String, Resource>.isValidSelection(order: ["a", "b", "c"],
            selected: ["c", "a"], actions: ["a": {}, "c": {}]))
        XCTAssertFalse(OutputLifecycle<String, Resource>.isValidSelection(order: ["a", "b", "c"],
            selected: ["c", "c"], actions: ["c": {}]))
        XCTAssertFalse(OutputLifecycle<String, Resource>.isValidSelection(order: ["a", "b", "c"],
            selected: ["missing"], actions: ["missing": {}]))
        XCTAssertFalse(OutputLifecycle<String, Resource>.isValidSelection(order: ["a", "b", "c"],
            selected: ["a"], actions: ["a": {}, "b": {}]))
    }

    func testSelectedOutputStartupRejectsNestedStart() {
        final class Resource {}
        var events: [String] = []
        let outputs = OutputLifecycle(resources: Resource(), startupOrder: ["a", "b"],
            shutdownOrder: ["a", "b"], shutdownActions: ["a": { _ in }, "b": { _ in }])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        runtime.startSelectedOutputs(actions: [
            "a": {
                events.append("a+")
                runtime.startSelectedOutputs(actions: ["b": { events.append("nested b+") }], selected: ["b"])
            },
            "b": { events.append("b+") }
        ], selected: ["a", "b"])
        XCTAssertEqual(events, ["a+", "b+"])
    }

    func testSelectedOutputStartupStopsAtRetiredRun() {
        final class Resource {}
        var events: [String] = []
        let outputs = OutputLifecycle(resources: Resource(), startupOrder: ["a", "b"],
            shutdownOrder: ["a", "b"], shutdownActions: ["a": { _ in }, "b": { _ in }])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        runtime.startSelectedOutputs(actions: [
            "a": {
                events.append("a+")
                runtime.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
            },
            "b": { events.append("stale b+") }
        ], selected: ["a", "b"])
        XCTAssertEqual(events, ["a+"])
    }

    func testOutputStartupStopsAtRetiredRunAndRejectsNestedStart() {
        final class Resource {}
        var events: [String] = []
        let outputs = OutputLifecycle(resources: Resource(), startupOrder: ["a", "b"], shutdownOrder: ["a", "b"], shutdownActions: ["a": { _ in events.append("a-") }, "b": { _ in events.append("b-") }])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1, outputs: outputs)
        runtime.startOutputs(actions: ["a": {
            events.append("a+")
            runtime.startOutputs(actions: ["a": { events.append("nested a+") }, "b": { events.append("nested b+") }])
            runtime.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        }, "b": { events.append("stale b+") }])
        XCTAssertEqual(events, ["a+", "a-", "b-"])
        runtime.startOutputs(actions: ["a": { events.append("new a+") }, "b": { events.append("new b+") }])
        XCTAssertEqual(Array(events.suffix(2)), ["new a+", "new b+"])
    }

    func testRuntimeSuspendsSessionAdmissionAcrossAllTeardownCallbacks() throws {
        final class Resource {}
        let outputs = OutputLifecycle<String, Resource>(resources: Resource(), startupOrder: [], shutdownOrder: [], shutdownActions: [:])
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 2, outputs: outputs)
        try runtime.installSource(TestSource())
        XCTAssertTrue(runtime.sessions.admit(id: UUID(), connection: Resource(), session: Resource()))
        func rejectAdmission() {
            XCTAssertFalse(runtime.sessions.canAdmitConnection)
            XCTAssertFalse(runtime.sessions.admit(id: UUID(), connection: Resource(), session: Resource()))
            XCTAssertNil(runtime.sessions.admitControl(connection: Resource(), retirement: .onReadEnd, makeSession: { XCTFail("constructed during shutdown"); return Resource() }))
        }
        runtime.stop(cancelListener: { _ in rejectAdmission() }, resetBeforeOutputs: { rejectAdmission() }, resetAfterOutputs: { rejectAdmission() }, cancelConnection: { _ in rejectAdmission() }, stopSession: { _ in rejectAdmission() })
        XCTAssertEqual(runtime.sessions.connectionCount, 0)
        XCTAssertTrue(runtime.sessions.admit(id: UUID(), connection: Resource(), session: Resource()))
    }

    func testAsymmetricOutputOrderAndInactiveCleanup() {
        final class Resource {}
        var events: [String] = []
        let stops: [String: (Resource) -> Void] = ["A": {_ in events.append("A-")}, "B": {_ in events.append("B-")}, "lease": {_ in events.append("lease-")}]
        let lifecycle = OutputLifecycle(resources: Resource(), startupOrder: ["B", "A"], shutdownOrder: ["A", "lease", "B"], shutdownActions: stops)
        lifecycle.stop() // first startup historically stops all bundled outputs
        lifecycle.start(actions: ["A": {events.append("A+")}, "B": {events.append("B+")}])
        lifecycle.stop(); lifecycle.stop()
        XCTAssertEqual(events, ["A-", "lease-", "B-", "B+", "A+", "A-", "lease-", "B-", "A-", "lease-", "B-"])
        XCTAssertFalse(OutputLifecycle<String, Resource>.isCompletePlan(order: ["A", "A"], actions: ["A": {}]))
        XCTAssertFalse(OutputLifecycle<String, Resource>.isCompletePlan(order: ["A"], actions: stops))
    }
    func testRuntimeRetainsActualOutputResourcesWithoutOwnerCapture() {
        final class Resource { var stops = 0 }
        weak var observed: Resource?
        var runtime: DerPlayRuntime<Resource, Resource, TestSource, String, Resource>?
        do {
            let resource = Resource()
            observed = resource
            let lifecycle = OutputLifecycle(resources: resource, startupOrder: ["x"], shutdownOrder: ["x"], shutdownActions: ["x": { $0.stops += 1 }])
            runtime = DerPlayRuntime(maximumConnections: 1, outputs: lifecycle)
            XCTAssertTrue(runtime?.outputResources === resource)
        }
        XCTAssertNotNil(observed)
        runtime?.startOutputs(actions: ["x": { XCTAssertTrue(runtime?.outputResources === observed) }])
        for _ in 0..<2 {
            runtime?.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        }
        XCTAssertEqual(observed?.stops, 2)
        runtime = nil
        XCTAssertNil(observed)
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
    func testUnregisterReleasesProviderAfterRemovingItsRegistration() throws {
        final class Output: ProjectionOutputProvider {
            let descriptor = ProviderDescriptor(id: "dash", version: "1", sdkMajor: 1, capabilities: [.projectionOutput])
            var received = 0
            let onRelease: () -> Void
            init(onRelease: @escaping () -> Void = {}) { self.onRelease = onRelease }
            func consumeVideo(_ frame: ProjectionVideoFrame) { received += 1 }
            deinit { onRelease() }
        }
        let router = MediaRouter()
        let replacement = Output()
        var released = false
        try router.register(provider: Output(onRelease: { [weak router] in
            released = true
            XCTAssertEqual(router?.outputProviders, [])
            do { try router?.register(provider: replacement) }
            catch { XCTFail("replacement rejected: \(error)") }
        }))
        router.unregister(id: "dash")
        XCTAssertTrue(released)
        XCTAssertEqual(router.outputProviders, [replacement.descriptor])
        router.publish(.init(data: Data([1]), codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true))
        XCTAssertEqual(replacement.received, 1)
    }

    func testRuntimeRetiresOutputCapabilitiesBeforeProviderTeardown() throws {
        final class Resource {}
        final class Output: ProjectionOutputProvider {
            var onDescriptor: (() -> Void)?
            var receive: ((ProjectionVideoFrame) -> Void)?
            let id: String
            init(_ id: String) { self.id = id }
            var descriptor: ProviderDescriptor {
                onDescriptor?()
                return .init(id: id, version: "1", sdkMajor: 1, capabilities: [.projectionOutput])
            }
            func consumeVideo(_ frame: ProjectionVideoFrame) { receive?(frame) }
        }
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1,
            outputs: OutputLifecycle(resources: Resource(), startupOrder: [], shutdownOrder: [], shutdownActions: [:]))
        try runtime.installSource(TestSource())
        let frame = ProjectionVideoFrame(data: Data([1]), codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true)
        let old = runtime.makeMediaRouter()
        var events: [String] = []
        func stop() {
            runtime.stop(cancelListener: { _ in
                XCTAssertTrue(old.isRetired)
                XCTAssertTrue(old.outputProviders.isEmpty)
                old.publish(frame)
                let rejected = runtime.makeMediaRouter()
                XCTAssertTrue(rejected.isRetired)
                XCTAssertFalse(rejected.register(id: "nested") { _ in XCTFail("retired route") })
            }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        }
        let first = Output("a"), later = Output("b")
        first.receive = { _ in events.append("first"); stop() }
        later.receive = { _ in XCTFail("delivered after runtime retirement") }
        try old.register(provider: first)
        try old.register(provider: later)
        old.publish(frame)
        XCTAssertEqual(events, ["first"])
        old.publish(frame)
        XCTAssertThrowsError(try old.register(provider: later)) { XCTAssertEqual($0 as? MediaRouter.LifecycleError, .retired) }
        let fresh = runtime.makeMediaRouter()
        XCTAssertTrue(fresh.register(id: "fresh") { _ in events.append("fresh") })
        fresh.publish(frame)
        XCTAssertEqual(events, ["first", "fresh"])
        let retiringDescriptor = Output("retiring")
        retiringDescriptor.onDescriptor = { stop() }
        XCTAssertThrowsError(try fresh.register(provider: retiringDescriptor)) { XCTAssertEqual($0 as? MediaRouter.LifecycleError, .retired) }
        XCTAssertTrue(fresh.outputProviders.isEmpty)
        weak var released: MediaRouter?
        do { let temporary = runtime.makeMediaRouter(); released = temporary }
        XCTAssertNil(released)
    }

    func testRuntimeRetiresEveryRouteBeforeReleasingAnyProvider() throws {
        final class Resource {}
        final class Output: ProjectionOutputProvider {
            let descriptor: ProviderDescriptor
            let onRelease: () -> Void
            init(_ id: String, onRelease: @escaping () -> Void = {}) {
                descriptor = .init(id: id, version: "1", sdkMajor: 1, capabilities: [.projectionOutput])
                self.onRelease = onRelease
            }
            func consumeVideo(_ frame: ProjectionVideoFrame) { XCTFail("retired provider received a frame") }
            deinit { onRelease() }
        }
        let runtime = DerPlayRuntime<Resource, Resource, TestSource, String, Resource>(maximumConnections: 1,
            outputs: OutputLifecycle(resources: Resource(), startupOrder: [], shutdownOrder: [], shutdownActions: [:]))
        let first = runtime.makeMediaRouter(), second = runtime.makeMediaRouter()
        let frame = ProjectionVideoFrame(data: Data([1]), codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true)
        var releases = 0
        try first.register(provider: Output("first", onRelease: { [weak first, weak second] in
            releases += 1
            first?.publish(frame)
            first?.unregister(id: "first")
            XCTAssertEqual(first?.register(id: "late") { _ in XCTFail("late registration") }, false)
            XCTAssertEqual(second?.isRetired, true)
            XCTAssertEqual(second?.outputProviders.isEmpty, true)
            second?.publish(frame)
        }))
        try second.register(provider: Output("second"))
        runtime.stop(cancelListener: { _ in }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        XCTAssertEqual(releases, 1)
        XCTAssertTrue(first.isRetired && second.isRetired)
        XCTAssertTrue(first.outputProviders.isEmpty && second.outputProviders.isEmpty)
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
        var hub = VehicleDataHub<VehicleDataSample>(); let now = Date(timeIntervalSince1970: 100)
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
    func testAsyncSessionDeliveryLifetimeTracksEOFAndTerminalSeparately() {
        final class Resource {}
        let manager = SessionManager<Resource, Resource>(maximumConnections: 2)
        for mode in [SessionManager<Resource, Resource>.ControlRetirement.onTransportEnd, .onReadEnd] {
            let transport = Resource(), state = Resource()
            let (ticket, _) = manager.admitControl(connection: transport, retirement: mode, makeSession: { state })!
            let delivery = manager.deliveryLifetime(id: ticket.id)!
            XCTAssertTrue(delivery.isReceiving); XCTAssertTrue(delivery.isMediaCurrent)
            manager.finishControlRead(ticket, connection: transport, session: state, retireVerification: { _ in
                XCTAssertFalse(delivery.isReceiving)
                XCTAssertEqual(delivery.isMediaCurrent, mode == .onTransportEnd)
            }, stop: { _, _ in XCTAssertFalse(delivery.isMediaCurrent) }, cancel: { _ in })
            manager.finishControlTransport(ticket, connection: transport, session: state, retireVerification: { _ in }, stop: { _, _ in
                XCTAssertFalse(delivery.isMediaCurrent)
            })
            XCTAssertFalse(delivery.isReceiving); XCTAssertFalse(delivery.isMediaCurrent)
            XCTAssertNil(manager.deliveryLifetime(id: ticket.id))
        }
        let id = UUID()
        XCTAssertTrue(manager.admit(id: id, connection: Resource(), session: Resource()))
        let retired = manager.deliveryLifetime(id: id)!
        manager.shutdown(cancel: { _ in XCTAssertFalse(retired.isMediaCurrent) }, stop: { _ in XCTAssertFalse(retired.isReceiving) })
        XCTAssertTrue(manager.admit(id: id, connection: Resource(), session: Resource()))
        XCTAssertTrue(manager.deliveryLifetime(id: id)!.isMediaCurrent)
        XCTAssertFalse(retired.isMediaCurrent)
    }
    func testSessionAdmissionAndLegacyTwoPhaseTeardown() {
        final class Resource {}
        let manager = SessionManager<Resource, Resource>(maximumConnections: 1)
        let a = UUID(), b = UUID(), transport = Resource(), state = Resource()
        XCTAssertTrue(manager.admit(id: a, connection: transport, session: state))
        XCTAssertFalse(manager.admit(id: b, connection: Resource(), session: Resource()))
        XCTAssertTrue(manager.matches(id: a, connection: transport, session: state))
        XCTAssertFalse(manager.matches(id: a, connection: Resource(), session: state))
        manager.detachTransport(id: a)
        XCTAssertNil(manager.connection(id: a)); XCTAssertTrue(manager.session(id: a) === state)
        XCTAssertFalse(manager.admit(id: a, connection: Resource(), session: Resource()))
        let secondTransport = Resource(), secondState = Resource()
        XCTAssertTrue(manager.admit(id: b, connection: secondTransport, session: secondState))
        var events: [String] = []
        manager.shutdown(cancel: { resource in
            XCTAssertTrue(resource === secondTransport); events.append("cancel")
        }, stop: { resource in
            XCTAssertEqual(manager.connectionCount, 0)
            events.append(resource === state ? "old session" : "new session")
        })
        XCTAssertEqual(events.first, "cancel")
        XCTAssertEqual(Set(events.dropFirst()), Set(["old session", "new session"]))
        XCTAssertEqual(manager.connectionCount, 0); XCTAssertTrue(manager.sessionValues.isEmpty)
        manager.shutdown(cancel: { _ in XCTFail() }, stop: { _ in XCTFail() })
    }
    func testFullVehicleObservationMonotonicAgeAndSelectionReset() {
        struct Reading: Equatable { let cells: [Double?]; let alarms: UInt64 }
        var hub = VehicleDataHub<Reading>()
        let first = Reading(cells: [3.4, nil, 3.5], alarms: 1 << 42)
        let second = Reading(cells: [3.7], alarms: 0)
        XCTAssertTrue(hub.update(sourceID: "a", sample: first, observedAt: 100))
        XCTAssertEqual(hub.sample(sourceID: "a", now: 105, maximumAge: 5), first)
        XCTAssertNil(hub.sample(sourceID: "a", now: 105.001, maximumAge: 5))
        XCTAssertNil(hub.sample(sourceID: "a", now: 99, maximumAge: 5))
        XCTAssertEqual(hub.latest(sourceID: "a"), first)
        XCTAssertFalse(hub.update(sourceID: "a", sample: second, observedAt: 99))
        XCTAssertNil(hub.latest(sourceID: "b"))
        hub.removeAll()
        XCTAssertTrue(hub.update(sourceID: "b", sample: second, observedAt: 101))
        XCTAssertNil(hub.latest(sourceID: "a")); XCTAssertEqual(hub.latest(sourceID: "b"), second)
    }
    func testRealOutputProviderRegistrationAndRemoval() throws {
        final class Output: ProjectionOutputProvider {
            let descriptor: ProviderDescriptor
            var count = 0
            init(_ id: String, sdk: Int = 1, capabilities: Set<ProviderCapability> = [.projectionOutput]) {
                descriptor = .init(id: id, version: "0.0.1", sdkMajor: sdk, capabilities: capabilities)
            }
            func consumeVideo(_ frame: ProjectionVideoFrame) { count += 1 }
        }
        let router = MediaRouter(), output = Output("dash")
        try router.register(provider: output)
        XCTAssertThrowsError(try router.register(provider: Output("dash")))
        XCTAssertThrowsError(try router.register(provider: Output("future", sdk: 2)))
        XCTAssertThrowsError(try router.register(provider: Output("bms", capabilities: [.vehicleData])))
        XCTAssertFalse(router.register(id: "dash") { _ in XCTFail() })
        router.publish(.init(data: Data([1]), codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true))
        XCTAssertEqual(output.count, 1); XCTAssertEqual(router.outputProviders, [output.descriptor])
        router.unregister(id: "dash")
        router.publish(.init(data: Data([2]), codec: .hevc, presentationTimeNanoseconds: nil, isKeyFrame: false))
        XCTAssertEqual(output.count, 1); XCTAssertTrue(router.outputProviders.isEmpty)
        try router.register(provider: output)
    }
    func testDecodedAudioKeepsBufferIdentityStreamAndBrowserClock() {
        final class Buffer {}
        let buffer = Buffer()
        var received = 0
        let router = AudioRouter<Buffer>(outputs: [{ packet in
            XCTAssertTrue(packet.buffer === buffer)
            XCTAssertEqual(packet.streamID, 100)
            XCTAssertEqual(packet.browserClockMicroseconds, 4321)
            received += 1
        }])
        router.publish(.init(buffer: buffer, streamID: 100, browserClockMicroseconds: 4321))
        XCTAssertEqual(received, 1)
    }

}

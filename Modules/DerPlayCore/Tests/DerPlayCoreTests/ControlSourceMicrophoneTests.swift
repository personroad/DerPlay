import Foundation
import XCTest
import DerPlayIntegrationContracts
@testable import DerPlayCore

final class ControlSourceMicrophoneTests: XCTestCase {
    final class Resource {}
    func testSynchronousTerminalDuringSessionRetirementIsIgnored() {
        for mode in [SessionManager<Resource, Resource>.ControlRetirement.onReadEnd, .onTransportEnd] {
            let manager = SessionManager<Resource, Resource>(maximumConnections: 1)
            let connection = Resource(), state = Resource()
            let (ticket, _) = manager.admitControl(connection: connection, retirement: mode, makeSession: { state })!
            var stops = 0, verifications = 0, cancellations = 0
            func stop(_ session: Resource, _ eager: Bool) {
                stops += 1
                XCTAssertTrue(session === state)
                if stops == 1 {
                    manager.finishControlTransport(ticket, connection: connection, session: state,
                        retireVerification: { _ in verifications += 1 }, stop: stop)
                }
            }
            if mode == .onReadEnd {
                manager.finishControlRead(ticket, connection: connection, session: state,
                    retireVerification: { _ in verifications += 1 }, stop: stop, cancel: { _ in cancellations += 1 })
                XCTAssertEqual(cancellations, 1)
            } else {
                manager.finishControlTransport(ticket, connection: connection, session: state,
                    retireVerification: { _ in verifications += 1 }, stop: stop)
            }
            XCTAssertEqual(stops, 1)
            XCTAssertEqual(verifications, 1)
            XCTAssertEqual(manager.connectionCount, 0)
            XCTAssertTrue(manager.sessionValues.isEmpty)
        }
    }

    func testLegacyCancelCanSynchronouslyDeliverEOFAndTerminal() {
        let manager = SessionManager<Resource, Resource>(maximumConnections: 1)
        let connection = Resource(), state = Resource()
        let (ticket, _) = manager.admitControl(connection: connection, retirement: .onTransportEnd, makeSession: { state })!
        var events: [String] = []
        manager.finishControlRead(ticket, connection: connection, session: state,
            retireVerification: { _ in events.append("verify") }, stop: { _, _ in XCTFail("legacy EOF must retain media") }, cancel: { _ in
                events.append("cancel")
                manager.finishControlRead(ticket, connection: connection, session: state,
                    retireVerification: { _ in XCTFail("duplicate EOF") }, stop: { _, _ in XCTFail() }, cancel: { _ in XCTFail() })
                manager.finishControlTransport(ticket, connection: connection, session: state,
                    retireVerification: { _ in events.append("terminal verify") }, stop: { _, eager in
                        XCTAssertFalse(eager); events.append("stop")
                    })
            })
        XCTAssertEqual(events, ["verify", "cancel", "terminal verify", "stop"])
        XCTAssertEqual(manager.connectionCount, 0)
        XCTAssertTrue(manager.sessionValues.isEmpty)
    }

    func testControlReadAndTransportRetirementModes() throws {
        let manager = SessionManager<Resource, Resource>(maximumConnections: 1)
        let transport = Resource(), state = Resource()
        let (legacy, _) = try XCTUnwrap(manager.admitControl(connection: transport, retirement: .onTransportEnd, makeSession: { state }))
        XCTAssertNil(manager.admitControl(connection: Resource(), retirement: .onReadEnd, makeSession: { XCTFail("capacity must be checked first"); return Resource() }))
        var events: [String] = []
        func verification(_ s: Resource) { XCTAssertTrue(s === state); events.append("verify") }
        func stop(_ s: Resource, _ retire: Bool) { XCTAssertTrue(s === state); events.append(retire ? "eager" : "legacy") }
        func cancel(_ t: Resource) { XCTAssertTrue(t === transport); events.append("cancel") }
        XCTAssertFalse(manager.isControlReceiving(legacy, connection: Resource(), session: state))
        manager.finishControlRead(legacy, connection: transport, session: state, retireVerification: verification, stop: stop, cancel: cancel)
        XCTAssertEqual(events, ["verify", "cancel"])
        XCTAssertFalse(manager.isControlReceiving(legacy, connection: transport, session: state))
        XCTAssertTrue(manager.isControlTransportCurrent(legacy, connection: transport, session: state))
        XCTAssertFalse(manager.isControlTransportCurrent(legacy, connection: Resource(), session: state))
        XCTAssertEqual(manager.connectionCount, 0)
        // An independent new session cannot be removed by the previous terminal event.
        let newTransport = Resource(), newState = Resource()
        let (next, _) = try XCTUnwrap(manager.admitControl(connection: newTransport, retirement: .onReadEnd, makeSession: { newState }))
        manager.finishControlTransport(legacy, connection: transport, session: state, retireVerification: verification, stop: stop)
        XCTAssertEqual(events, ["verify", "cancel", "verify", "legacy"])
        XCTAssertTrue(manager.isControlReceiving(next, connection: newTransport, session: newState))
        manager.finishControlTransport(legacy, connection: transport, session: state, retireVerification: { _ in XCTFail() }, stop: { _, _ in XCTFail() })
        manager.finishControlRead(next, connection: newTransport, session: newState, retireVerification: { _ in events.append("new verify") }, stop: { _, eager in XCTAssertTrue(eager); events.append("new stop") }, cancel: { _ in events.append("new cancel") })
        XCTAssertEqual(events.suffix(3), ["new verify", "new stop", "new cancel"])
        XCTAssertTrue(manager.sessionValues.isEmpty)
        XCTAssertFalse(manager.isControlTransportCurrent(next, connection: newTransport, session: newState))
    }
    func testShutdownRejectsOldControlCallbacksInEitherMode() throws {
        for mode in [SessionManager<Resource, Resource>.ControlRetirement.onReadEnd, .onTransportEnd] {
            let manager = SessionManager<Resource, Resource>(maximumConnections: 1)
            let connection = Resource(), session = Resource()
            let (ticket, _) = try XCTUnwrap(manager.admitControl(connection: connection, retirement: mode, makeSession: { session }))
            manager.shutdown(cancel: { _ in }, stop: { _ in })
            XCTAssertFalse(manager.isControlTransportCurrent(ticket, connection: connection, session: session))
            manager.finishControlRead(ticket, connection: connection, session: session, retireVerification: { _ in XCTFail() }, stop: { _, _ in XCTFail() }, cancel: { _ in XCTFail() })
            manager.finishControlTransport(ticket, connection: connection, session: session, retireVerification: { _ in XCTFail() }, stop: { _, _ in XCTFail() })
        }
    }
    func testWholeShutdownRetiresTicketsBeforeSynchronousCallbacks() throws {
        for mode in [SessionManager<Resource, Resource>.ControlRetirement.onReadEnd, .onTransportEnd] {
            let manager = SessionManager<Resource, Resource>(maximumConnections: 2)
            let connection = Resource(), session = Resource(), other = Resource()
            let (ticket, _) = try XCTUnwrap(manager.admitControl(connection: connection, retirement: mode, makeSession: { session }))
            let (legacy, _) = try XCTUnwrap(manager.admitControl(connection: other, retirement: .onTransportEnd, makeSession: { Resource() }))
            manager.detachTransport(id: legacy.id)
            var events: [String] = []
            manager.shutdown(cancel: { _ in
                events.append("cancel")
                XCTAssertFalse(manager.isControlReceiving(ticket, connection: connection, session: session))
                XCTAssertFalse(manager.isControlTransportCurrent(ticket, connection: connection, session: session))
                XCTAssertNil(manager.admitControl(connection: Resource(), retirement: mode, makeSession: { Resource() }))
                manager.finishControlTransport(ticket, connection: connection, session: session,
                    retireVerification: { _ in events.append("unexpected verification") }, stop: { _, _ in events.append("unexpected terminal stop") })
            }, stop: { _ in
                events.append("stop")
                XCTAssertTrue(manager.sessionValues.isEmpty)
                XCTAssertFalse(manager.admit(id: UUID(), connection: Resource(), session: Resource()))
            })
            XCTAssertEqual(events, ["cancel", "stop", "stop"])
            XCTAssertTrue(manager.sessionValues.isEmpty)
            XCTAssertEqual(manager.connectionCount, 0)
            XCTAssertNotNil(manager.admitControl(connection: Resource(), retirement: mode, makeSession: { Resource() }))
        }
    }

    func testSessionFactoryCannotAdmitAcrossShutdown() {
        let manager = SessionManager<Resource, Resource>(maximumConnections: 1)
        let connection = Resource(), state = Resource()
        var discarded = 0
        let result = manager.admitControl(connection: connection, retirement: .onReadEnd, makeSession: {
            manager.shutdown(cancel: { _ in XCTFail("unadmitted transport") }, stop: { _ in XCTFail("unadmitted session") })
            return state
        }, discardSession: { XCTAssertTrue($0 === state); discarded += 1 })
        XCTAssertNil(result)
        XCTAssertEqual(discarded, 1)
        XCTAssertEqual(manager.connectionCount, 0)
        XCTAssertTrue(manager.sessionValues.isEmpty)
        XCTAssertNotNil(manager.admitControl(connection: Resource(), retirement: .onReadEnd, makeSession: { Resource() }))
    }

    func testSourceLeaseRejectsSupersededSourceAndDelayedUIRevision() throws {
        let lease = ProjectionSourceLease(), a = UUID(), b = UUID()
        let first = lease.begin(a); XCTAssertTrue(lease.accepts(a)); XCTAssertFalse(lease.accepts(nil))
        let second = lease.begin(b); XCTAssertNil(lease.end(a)); XCTAssertFalse(lease.isCurrent(first)); XCTAssertTrue(lease.isCurrent(second))
        let ended = try XCTUnwrap(lease.end(b)); XCTAssertNil(lease.currentSource); XCTAssertFalse(lease.accepts(b)); XCTAssertTrue(lease.isCurrent(ended))
        lease.invalidate(); XCTAssertFalse(lease.isCurrent(ended))
    }
    func testCompatibilityPlaybackPrivacyDoesNotExpandCaptureOrChangeOutputOnlyProfiles() {
        let policy = DerPlayAudioPolicy()
        for port in [nil, 0, -1, 1, 65535, 65536] as [Int?] {
            let privatePort = (port ?? 0) > 0
            for name in ["compatibility", " COMPATIBILITY "] {
                let primary = policy.microphone(streamType: 100, audioType: name,
                    inputRequested: false, dataPort: port, isAAC: false, channels: 1)
                XCTAssertFalse(primary.requested)
                XCTAssertNil(primary.capturePort)
                XCTAssertEqual(primary.privatePlayback, privatePort)
                XCTAssertEqual(policy.route(browserAvailable: true, privatePlayback: primary.privatePlayback,
                    microphoneRequested: primary.requested), privatePort ? .local : .browser)
                let alternate = policy.microphone(streamType: 101, audioType: name,
                    inputRequested: false, dataPort: port, isAAC: false, channels: 1)
                XCTAssertFalse(alternate.requested)
                XCTAssertNil(alternate.capturePort)
                XCTAssertFalse(alternate.privatePlayback)
                XCTAssertEqual(policy.route(browserAvailable: true, privatePlayback: alternate.privatePlayback,
                    microphoneRequested: alternate.requested), .browser)
            }
            for name in ["media", "alert"] {
                let output = policy.microphone(streamType: 100, audioType: name,
                    inputRequested: false, dataPort: port, isAAC: false, channels: 2)
                XCTAssertFalse(output.requested)
                XCTAssertNil(output.capturePort)
                XCTAssertFalse(output.privatePlayback)
                XCTAssertEqual(policy.route(browserAvailable: true, privatePlayback: output.privatePlayback,
                    microphoneRequested: output.requested), .browser)
                XCTAssertEqual(policy.route(browserAvailable: false, privatePlayback: output.privatePlayback,
                    microphoneRequested: false), .local)
            }
        }
    }

    func testMicrophoneDecisionPreservesLegacyCaptureAndProtectsPrivatePlaybackAcrossInputs() {
        let policy: any ProjectionAudioPolicy = DerPlayAudioPolicy()
        for stream in [100, 101, 102, 110] { for name in ["telephony", "SpeechRecognition", "default", "media", "alert", "compatibility", " COMPATIBILITY ", "", " TELEPHONY ", "unknown"] {
            for input in [false, true] { for port in [nil, -1, 0, 1, 65535, 65536] as [Int?] { for aac in [false, true] { for channels in [1, 2] {
                let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let requested = stream == 100 && ["telephony", "speechrecognition", "default"].contains(normalized) && (input || (port ?? 0) > 0)
                let expectedPort = requested && !aac && channels == 1 ? port.flatMap { UInt16(exactly: $0) }.flatMap { $0 > 0 ? $0 : nil } : nil
                let privatePlayback = input || ["telephony", "speechrecognition"].contains(normalized)
                    || (stream == 100 && normalized == "compatibility" && (port ?? 0) > 0)
                let result = policy.microphone(streamType: stream, audioType: name, inputRequested: input, dataPort: port, isAAC: aac, channels: channels)
                XCTAssertEqual(result, .init(requested: requested, privatePlayback: privatePlayback, capturePort: expectedPort))
                XCTAssertEqual(policy.route(browserAvailable: true, privatePlayback: result.privatePlayback, microphoneRequested: result.requested), requested || privatePlayback ? .local : .browser)
            } } } }
        } }
    }
}

extension ControlSourceMicrophoneTests {
    func testOutputBackpressureRetainsQueueAndRecoversAtKeyframe() {
        var flow: any ProjectionOutputFlow = VideoOutputFlow()
        for _ in 0..<6 { XCTAssertEqual(flow.admit(isKeyFrame: false), .deliver) }
        XCTAssertEqual(flow.queued, 6)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .requestKeyFrame)
        XCTAssertEqual(flow.admit(isKeyFrame: false), .skip)
        flow.consumed()
        XCTAssertEqual(flow.admit(isKeyFrame: false), .skip)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .deliver)
        XCTAssertEqual(flow.queued, 6)
        XCTAssertEqual(flow.admit(isKeyFrame: true), .requestKeyFrame)
        flow.resetReferenceLoss(); flow.consumed()
        XCTAssertEqual(flow.admit(isKeyFrame: false), .deliver)
        for _ in 0..<6 { flow.consumed() }
        XCTAssertEqual(flow.queued, 0)
        // The separate automotive gate has its own admission and reset policy.
        flow.recordExternalAdmission(); XCTAssertEqual(flow.queued, 1)
        flow.resetReferenceLoss(); XCTAssertEqual(flow.queued, 1)
        flow.consumed(); XCTAssertEqual(flow.queued, 0)
    }
}

extension ControlSourceMicrophoneTests {
    func testVehicleDiscoveryRetainsOriginalSelectionAndCap() {
        XCTAssertEqual(VehicleDiscoveryPolicy.resolvedName(advertised: "", known: "previous", peripheral: "other"), "previous")
        XCTAssertEqual(VehicleDiscoveryPolicy.resolvedName(advertised: "real", known: "previous", peripheral: nil), "real")
        XCTAssertEqual(VehicleDiscoveryPolicy.resolvedName(advertised: nil, known: nil, peripheral: nil), "")
        for foreground in [false, true] { for broadcast in [false, true] {
            XCTAssertEqual(VehicleDiscoveryPolicy.scansAllServices(foreground: foreground, broadcastOnly: broadcast), foreground || broadcast)
        } }
        for name in ["CJ01abc", "cj01ABC", "", "BMS"] { for family in [false, true] { for selected in [false, true] {
            for service in [false, true] { for known in [false, true] { for count in [0, 99, 100] {
                let expected = (family || selected || service) && !name.uppercased().hasPrefix("CJ01") && (known || selected || count < 100)
                XCTAssertEqual(VehicleDiscoveryPolicy.admits(name: name, recognizedFamily: family, selected: selected,
                    supportedService: service, known: known, resultCount: count), expected)
            } } }
        } } }
    }
}

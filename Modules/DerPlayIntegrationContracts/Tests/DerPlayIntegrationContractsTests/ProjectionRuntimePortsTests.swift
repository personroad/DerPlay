import Foundation
import XCTest
@testable import DerPlayIntegrationContracts

final class ProjectionRuntimePortsTests: XCTestCase {
    func testRelayPreservesBytesCodecKeyFrameAndUnknownPTS() {
        let bytes = Data([0, 0, 0, 1, 0x65])
        let relay = ProjectionFrameRelay()
        let port: ProjectionVideoFrameSourcePort = relay
        var received: [ProjectionVideoFrame] = []
        port.onFrame = { received.append($0) }
        relay.publish(.init(data: bytes, codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true))
        relay.publish(.init(data: bytes, codec: .hevc, presentationTimeNanoseconds: 123, isKeyFrame: false))
        XCTAssertEqual(received.map(\.data), [bytes, bytes])
        XCTAssertEqual(received.map(\.codec), [.h264, .hevc])
        XCTAssertEqual(received.map(\.isKeyFrame), [true, false])
        XCTAssertNil(received[0].presentationTimeNanoseconds)
        XCTAssertEqual(received[1].presentationTimeNanoseconds, 123)
        port.onFrame = nil
        relay.publish(received[0])
        XCTAssertEqual(received.count, 2)
    }

    func testCanvasUsesLegacyEdgeInclusiveHIDPixels() {
        let canvas = ProjectionCanvas(width: 1280, height: 720)!
        XCTAssertEqual(canvas.touchPixels(x: 1, y: 1)?.x, 1279)
        XCTAssertEqual(canvas.touchPixels(x: 1, y: 1)?.y, 719)
        XCTAssertEqual(canvas.touchPixels(x: 0.5, y: 0.5)?.x, 640)
        XCTAssertEqual(canvas.touchPixels(x: -1, y: 2)?.y, 719)
        XCTAssertEqual(canvas.touchPixels(x: -1, y: 2)?.x, 0)
        XCTAssertNil(canvas.touchPixels(x: .nan, y: 1))
    }

    private func point(_ id: UInt32, _ x: Double = 0.25, _ phase: ProjectionTouchPhase = .moved) -> ProjectionTouchContact {
        ProjectionTouchContact(contactID: id, x: x, y: 0.5, phase: phase)!
    }

    func testSnapshotsPreserveOrderCoordinatesAndRelease() {
        var received: [[ProjectionTouchContact]] = []
        let bridge = ProjectionTouchSnapshotBridge { received.append($0) }
        XCTAssertTrue(bridge.replaceSnapshot([point(9), point(2)]))
        XCTAssertTrue(bridge.replaceSnapshot([point(2, 0.75), point(3)]))
        XCTAssertTrue(bridge.replaceSnapshot([]))
        XCTAssertEqual(received.map { $0.map(\.contactID) }, [[9, 2], [2, 3], []])
        XCTAssertEqual(received[0].map(\.phase), [.began, .began])
        XCTAssertEqual(received[1].map(\.phase), [.moved, .began])
        XCTAssertEqual(received[1].map(\.x), [0.75, 0.25])
    }

    func testPhaseSinkRetainsUnmentionedContactsAndCancels() {
        var received: [[ProjectionTouchContact]] = []
        let bridge = ProjectionTouchSnapshotBridge { received.append($0) }
        let port: ProjectionTouchSinkPort = bridge
        port.sendTouches([point(1, 0.5, .began), point(2, 0.5, .began)])
        port.sendTouches([point(1, 0.7, .cancelled)])
        XCTAssertEqual(received.last?.map(\.contactID), [2])
        XCTAssertFalse(bridge.replaceSnapshot([point(2), point(2)]))
        XCTAssertEqual(received.count, 2)
        bridge.reset()
        XCTAssertTrue(bridge.replaceSnapshot([point(2)]))
        XCTAssertEqual(received.last?.first?.phase, .began)
    }
}

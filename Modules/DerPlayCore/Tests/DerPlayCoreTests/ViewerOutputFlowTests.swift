import XCTest
import DerPlayCore
import DerPlayIntegrationContracts

final class ViewerOutputFlowTests: XCTestCase {
    func testBrowserByteBoundariesAndGOPRecovery() {
        var flow: any ProjectionViewerFlow = ViewerOutputFlow()
        let mib = 1024 * 1024
        XCTAssertTrue(flow.reserve(bytes: 2 * mib))
        XCTAssertFalse(flow.acceptsAudio)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: false), .deliver) // strictly greater
        XCTAssertTrue(flow.reserve(bytes: 1))
        XCTAssertEqual(flow.admitVideo(isKeyFrame: true), .deliver)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: false), .requestKeyFrame)
        XCTAssertEqual(flow.gaps, 1)
        flow.complete(bytes: mib + 1)
        XCTAssertTrue(flow.acceptsAudio)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: true), .skip) // exactly half
        flow.complete(bytes: 1)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: false), .skip)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: true), .deliver)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: false), .deliver)
        XCTAssertTrue(flow.reserve(bytes: 15 * mib + 1)) // exactly 16 MiB
        XCTAssertFalse(flow.reserve(bytes: 1))
        XCTAssertEqual(flow.admitVideo(isKeyFrame: false), .requestKeyFrame)
        XCTAssertEqual(flow.gaps, 2)
        flow.resetReferenceLoss()
        XCTAssertFalse(flow.reserve(bytes: 1)) // decoder reset must not forget bytes
        XCTAssertEqual(flow.admitVideo(isKeyFrame: false), .requestKeyFrame)
        XCTAssertEqual(flow.gaps, 3)
        flow.complete(bytes: 16 * mib)
        XCTAssertTrue(flow.acceptsAudio)
        XCTAssertEqual(flow.admitVideo(isKeyFrame: true), .deliver)
    }
    func testPerViewerIsolationAndInvalidByteCounts() {
        var a = ViewerOutputFlow(), b = ViewerOutputFlow()
        XCTAssertTrue(a.reserve(bytes: 16 * 1024 * 1024))
        XCTAssertFalse(a.reserve(bytes: Int.max))
        XCTAssertFalse(a.reserve(bytes: -1))
        a.complete(bytes: -1)
        XCTAssertFalse(a.acceptsAudio)
        XCTAssertTrue(b.acceptsAudio)
        XCTAssertEqual(b.admitVideo(isKeyFrame: false), .deliver)
        XCTAssertEqual(a.admitVideo(isKeyFrame: false), .requestKeyFrame)
        XCTAssertEqual(b.gaps, 0)
        b.complete(bytes: Int.max)
        XCTAssertEqual(b.pendingBytes, 0)
    }
}

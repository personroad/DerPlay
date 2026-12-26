import XCTest
import DerPlayAutomotiveEasyConn

final class AdapterBoundaryTests: XCTestCase {
    func testOutputBoundsRejectOversizedAndTinyCanvases() {
        XCTAssertTrue(AutomotiveEasyConnAdapter.allowsOutput(width: 1280, height: 720))
        XCTAssertFalse(AutomotiveEasyConnAdapter.allowsOutput(width: 100, height: 720))
        XCTAssertFalse(AutomotiveEasyConnAdapter.allowsOutput(width: 4096, height: 4096))
    }

    func testCanvasFittingPreservesEvenDimensionsAndPixelBudget() {
        let fitted = AutomotiveEasyConnAdapter.fittedSourceCanvas(width: 3840, height: 2160)
        XCTAssertNotNil(fitted)
        XCTAssertEqual((fitted?.width ?? 1) % 2, 0)
        XCTAssertEqual((fitted?.height ?? 1) % 2, 0)
        XCTAssertTrue(AutomotiveEasyConnAdapter.allowsOutput(width: fitted!.width, height: fitted!.height))
    }

    func testExplicitUltraWidePresetsPreserveExistingSettingsAndAutoFit() {
        typealias A = AutomotiveEasyConnAdapter
        XCTAssertEqual(A.Canvas.ultraWideSource.rawValue, 7)
        XCTAssertEqual(A.Canvas.autoMatch.rawValue, 8)
        XCTAssertEqual(A.Canvas.instrumentWide.rawValue, 10)
        XCTAssertEqual(A.Canvas.ultraWide3840.rawValue, 11)
        XCTAssertEqual(A.Canvas.experimental4032.rawValue, 12)
        XCTAssertEqual(A.Canvas.ultraWide3840.dimensions.width, 3840)
        XCTAssertEqual(A.Canvas.ultraWide3840.dimensions.height, 720)
        XCTAssertEqual(A.Canvas.experimental4032.dimensions.width, 4032)
        XCTAssertEqual(A.Canvas.experimental4032.dimensions.height, 752)
        XCTAssertEqual(A.Canvas.experimental4032.sourceFPS(preferred: 60), 30)
        XCTAssertEqual(A.Canvas.ultraWide3840.sourceFPS(preferred: 60), 60)
        XCTAssertEqual(A.fittedSourceCanvas(width: 4032, height: 756)?.width, 3840)
        XCTAssertEqual(A.fittedSourceCanvas(width: 4032, height: 756)?.height, 720)
    }

    func testTouchParserRejectsMalformedPayload() {
        let adapter = AutomotiveEasyConnAdapter()
        XCTAssertNil(adapter.parseTouch(Data([0, 0, 1]), channel: .business))
        XCTAssertNil(adapter.parseTouch(Data([9, 0, 0, 0, 0, 0, 0, 0, 0, 0]), channel: .business))
    }

    func testNormalizedTouchRejectsLetterboxBars() {
        XCTAssertNil(AutomotiveEasyConnAdapter.normalizedTouch(
            x: 10, y: 100, outputWidth: 1280, outputHeight: 720,
            sourceWidth: 800, sourceHeight: 600
        ))
        XCTAssertNotNil(AutomotiveEasyConnAdapter.normalizedTouch(
            x: 640, y: 360, outputWidth: 1280, outputHeight: 720,
            sourceWidth: 800, sourceHeight: 600
        ))
    }
    func testPublicIntegrationSurfaceCanBeConsumedByAppTarget() {
        let adapter = AutomotiveEasyConnAdapter(maxFPS: 60)
        XCTAssertEqual(adapter.maxFPS, 60)
        XCTAssertEqual(adapter.handshake.title, "标准 PXC")
        XCTAssertGreaterThan(adapter.canvas.dimensions.width, 0)
        XCTAssertGreaterThan(adapter.canvas.title.count, 0)
        XCTAssertGreaterThan(AutomotiveEasyConnAdapter.title.count, 0)
        XCTAssertGreaterThan(AutomotiveEasyConnAdapter.detail.count, 0)
        XCTAssertGreaterThan(AutomotiveEasyConnAdapter.instructions.count, 0)

        let network = AutomotiveEasyConnAdapter.NetworkKey(
            ssid: "Dash-01", bssid: "02:11:22:33:44:55"
        )
        XCTAssertNotNil(network)
        let history = AutomotiveEasyConnAdapter.SentProfiles.load()
        XCTAssertLessThanOrEqual(history.count, 12)
        if let record = history.first {
            XCTAssertTrue(record.isValid)
            XCTAssertGreaterThan(record.detail.count, 0)
            XCTAssertGreaterThan(record.width, 0)
        }
        let policy = adapter.mediaPolicy(width: 1280, height: 720, peerFPS: 60, peerBitrate: 6_000_000)
        XCTAssertEqual(policy.fps, 60)
        XCTAssertEqual(policy.bitrate, 6_000_000)

        var gate = AutomotiveEasyConnAdapter.InputGate()
        let admission = gate.admit(queued: 0, keyframe: true, now: 1)
        XCTAssertTrue(admission.accept)
        XCTAssertTrue(admission.generation >= 0)

        var congestion = AutomotiveEasyConnAdapter.CongestionPolicy()
        _ = congestion.observe(now: 1, writeSeconds: 0.001, fps: 30,
                               current: 4_000_000, ceiling: 8_000_000)

        let touch = AutomotiveEasyConnAdapter().parseTouch(
            Data([0, 0, 100, 0, 100, 0, 0, 0, 0, 0]), channel: .business
        )
        XCTAssertNotNil(touch)
        var tracker = AutomotiveEasyConnAdapter.TouchTracker()
        _ = tracker.update(touch!, point: (0.5, 0.5))
        _ = tracker.reset()
    }

}

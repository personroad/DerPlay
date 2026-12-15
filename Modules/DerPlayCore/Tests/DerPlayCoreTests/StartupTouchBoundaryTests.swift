import XCTest
import DerPlayCore

final class StartupTouchBoundaryTests: XCTestCase {
    func testFingerCannotReenterUntilLiftAndOtherFingerRemainsActive() {
        var boundary = StartupTouchBoundary()
        let inside = TouchPoint(id: 1, x: 0.5, y: 0.5)
        let outside = TouchPoint(id: 1, x: 0.95, y: 0.5)
        let other = TouchPoint(id: 2, x: 0.5, y: 0.5)
        func apply(_ points: [TouchPoint]) -> [TouchPoint] {
            boundary.filter(points, width: 101, height: 101, x: 10, y: 10, areaWidth: 80, areaHeight: 80)
        }
        XCTAssertEqual(apply([inside, other]), [inside, other])
        XCTAssertEqual(apply([outside, other]), [other])
        XCTAssertEqual(apply([inside, other]), [other])
        XCTAssertEqual(apply([other]), [other])
        XCTAssertEqual(apply([inside, other]), [inside, other])
    }
    func testInvalidRasterAndNonfiniteCoordinateRemainRejectedUntilLift() {
        var boundary = StartupTouchBoundary()
        let point = TouchPoint(id: 1, x: 0.5, y: 0.5)
        let invalid = TouchPoint(id: 2, x: .nan, y: 0.5)
        let recovered = TouchPoint(id: 2, x: 0.5, y: 0.5)
        XCTAssertTrue(boundary.filter([point], width: 0, height: 101, x: 0, y: 0, areaWidth: 101, areaHeight: 101).isEmpty)
        XCTAssertTrue(boundary.filter([point, invalid], width: 101, height: 101, x: 0, y: 0, areaWidth: 101, areaHeight: 101).isEmpty)
        XCTAssertTrue(boundary.filter([point, recovered], width: 101, height: 101, x: 0, y: 0, areaWidth: 101, areaHeight: 101).isEmpty)
        XCTAssertTrue(boundary.filter([], width: 101, height: 101, x: 0, y: 0, areaWidth: 101, areaHeight: 101).isEmpty)
        XCTAssertEqual(boundary.filter([point, recovered], width: 101, height: 101, x: 0, y: 0, areaWidth: 101, areaHeight: 101), [point, recovered])
    }
}

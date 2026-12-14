import XCTest
@testable import DerPlayIntegrationContracts

private struct TestMode: ProjectionModeProviding {
    let projectionModeID = ProjectionModeID("easyconn.generic")
    let projectionModeTitle = "亿连 PXC"
    let projectionModeDetail = "OpenCfMoto PXC"
    let projectionModeFamily = ProjectionModeFamily.easyConn
    let projectionModeIsExperimental = true
}

final class ProjectionContractsTests: XCTestCase {
    func testModeCatalogProducesStableDescriptors() {
        let result = ProjectionModeCatalog.snapshot(from: [TestMode()])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id.rawValue, "easyconn.generic")
        XCTAssertEqual(result[0].family, .easyConn)
        XCTAssertTrue(result[0].isExperimental)
    }

    func testCanvasRejectsInvalidDimensions() {
        XCTAssertNil(ProjectionCanvas(width: 0, height: 480))
        XCTAssertNil(ProjectionCanvas(width: 9000, height: 480))
        XCTAssertEqual(ProjectionCanvas(width: 1280, height: 720)?.aspectRatio ?? 0, 16.0 / 9.0, accuracy: 0.0001)
    }

    func testTouchRejectsOutOfRangeAndNonFiniteCoordinates() {
        XCTAssertNil(ProjectionTouchContact(contactID: 1, x: -0.1, y: 0.5, phase: .began))
        XCTAssertNil(ProjectionTouchContact(contactID: 1, x: .nan, y: 0.5, phase: .began))
        XCTAssertNotNil(ProjectionTouchContact(contactID: 1, x: 0, y: 1, phase: .ended))
    }
}

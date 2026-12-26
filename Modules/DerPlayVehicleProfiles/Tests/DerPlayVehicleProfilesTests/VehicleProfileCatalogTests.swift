import XCTest
@testable import DerPlayVehicleProfiles

final class VehicleProfileCatalogTests: XCTestCase {
    func testStableDerPlayProfileIDsAndOrder() {
        XCTAssertEqual(DerPlayVehicleProfileID.allCases.map(\.rawValue), [
            "easyConnGeneric", "easyConnGenericLegacy", "easyConnGenericAuto", "automotiveEasyConn"
        ])
        XCTAssertEqual(DerPlayVehicleProfileCatalog.definitions.map { $0.id.rawValue }, DerPlayVehicleProfileID.allCases.map(\.rawValue))
    }

    func testGenericProfilesPreserveCanvasAndPXCPresetValues() {
        let standard = try! XCTUnwrap(DerPlayVehicleProfileCatalog.definition(for: .easyConnGeneric))
        XCTAssertEqual(standard.width, 800)
        XCTAssertEqual(standard.height, 480)
        XCTAssertEqual(standard.fps, 30)
        XCTAssertEqual(standard.pxcPolicy.bitrate, 3_000_000)
        XCTAssertEqual(standard.pxcPolicy.negotiatedFPSLimit, 30)
        XCTAssertTrue(standard.pxcPolicy.automaticBikeProfile)
        XCTAssertTrue(standard.pxcPolicy.usesEasyConnCore)

        let legacy = try! XCTUnwrap(DerPlayVehicleProfileCatalog.definition(for: .easyConnGenericLegacy))
        XCTAssertEqual(legacy.pxcPolicy.variant, .easyConnLegacy)
        XCTAssertEqual(legacy.pxcPolicy.bitrate, 6_000_000)
        XCTAssertFalse(legacy.pxcPolicy.automaticBikeProfile)
        XCTAssertNil(legacy.pxcPolicy.negotiatedFPSLimit)

        let automatic = try! XCTUnwrap(DerPlayVehicleProfileCatalog.definition(for: .easyConnGenericAuto))
        XCTAssertEqual(automatic.pxcPolicy.variant, .easyConnLegacy)
        XCTAssertEqual(automatic.pxcPolicy.bitrate, 6_000_000)
        XCTAssertTrue(automatic.pxcPolicy.automaticBikeProfile)
    }

    func testAutomotiveProfileUsesOpenCfMotoAndKeepsExistingPresentation() {
        let profile = try! XCTUnwrap(DerPlayVehicleProfileCatalog.definition(for: .automotiveEasyConn))
        XCTAssertEqual(profile.title, "亿连")
        XCTAssertEqual(profile.width, 800)
        XCTAssertEqual(profile.height, 480)
        XCTAssertEqual(profile.pxcPolicy.bitrate, 4_000_000)
        XCTAssertEqual(profile.pxcPolicy.negotiatedFPSLimit, 30)
        XCTAssertTrue(profile.pxcPolicy.automaticBikeProfile)
        XCTAssertTrue(profile.pxcPolicy.usesEasyConnCore)
    }

    func testCanvasChoicesAndSSIDMemoryRemainStable() {
        XCTAssertEqual(EasyConnGenericCanvas.allCases.map(\.rawValue), Array(0...6))
        XCTAssertEqual(EasyConnGenericCanvas.allCases.map(\.dimensions.width), [800, 800, 1024, 1280, 480, 600, 800])
        XCTAssertEqual(EasyConnGenericCanvas.allCases.map(\.dimensions.height), [480, 384, 600, 720, 720, 1024, 480])

        let suite = "DerPlay.VehicleProfiles.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(EasyConnGenericCanvas.autoMatch.resolvedDimensions(ssid: "bike", defaults: defaults).width, 800)
        EasyConnGenericCanvasMemory.save(width: 1072, height: 2336, ssid: " bike ", defaults: defaults)
        let learned = EasyConnGenericCanvas.autoMatch.resolvedDimensions(ssid: "bike", defaults: defaults)
        XCTAssertEqual(learned.width, 1072)
        XCTAssertEqual(learned.height, 2336)
        XCTAssertNil(EasyConnGenericCanvasMemory.learned(ssid: "other", defaults: defaults))
        EasyConnGenericCanvasMemory.save(width: 5000, height: 2336, ssid: "bike", defaults: defaults)
        XCTAssertEqual(EasyConnGenericCanvasMemory.learned(ssid: "bike", defaults: defaults)?.width, 1072)
        for (w,h) in [(800,300),(1281,721),(5000,2336),(65535,65535)] {
            EasyConnGenericCanvasMemory.save(width: w, height: h, ssid: "bike", defaults: defaults, rawRequest: true)
            let raw = EasyConnGenericCanvasMemory.learned(ssid: "bike", defaults: defaults, rawRequest: true)
            XCTAssertEqual(raw?.width, w); XCTAssertEqual(raw?.height, h)
        }
        EasyConnGenericCanvasMemory.save(width: 65536, height: 1, ssid: "bike", defaults: defaults, rawRequest: true)
        XCTAssertEqual(EasyConnGenericCanvasMemory.learned(ssid: "bike", defaults: defaults, rawRequest: true)?.width, 65535)
        XCTAssertEqual(EasyConnGenericCanvasMemory.learned(ssid: "bike", defaults: defaults)?.width, 1072)
    }
}

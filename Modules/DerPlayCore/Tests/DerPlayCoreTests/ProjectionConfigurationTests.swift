import Foundation
import XCTest
@testable import DerPlayCore

final class ProjectionConfigurationTests: XCTestCase {
    func testDisplayCatalogAndPixelBudget() {
        typealias P = ProjectionConfigurationPolicy
        XCTAssertEqual(P.resolutions.map(\.label), ["480P", "720P", "1080P", "2K", "4K"])
        XCTAssertEqual(P.defaultResolutionIndex, 1)
        XCTAssertEqual(P.aspectRatios.map(\.title), ["16:9", "16:10", "4:3", "3:2", "1:1", "21:9", "32:9", "3:1", "4:1", "3:4", "9:16", "9:19", "9:20", "1:3", "1:4"])
        for resolution in P.resolutions {
            for ratio in P.aspectRatios {
                for (maxWidth, maxHeight) in [(3840, 2160), (2160, 3840)] {
                    let area = resolution.width * resolution.height
                    let aspect = min(max(Double(ratio.width) / Double(ratio.height), 320 / Double(maxHeight)), Double(maxWidth) / 320)
                    let h = max(320, 320 / aspect, min(Double(maxHeight), Double(maxWidth) / aspect, (Double(area) / aspect).squareRoot()))
                    let expected = (min(maxWidth, max(320, Int(h * aspect / 2) * 2)), min(maxHeight, max(320, Int(h / 2) * 2)))
                    let actual = P.fixedDisplaySize(area: area, ratio: ratio, maxWidth: maxWidth, maxHeight: maxHeight)
                    XCTAssertEqual(actual.0, expected.0); XCTAssertEqual(actual.1, expected.1)
                }
            }
        }
    }

    func testValidationAndUTF8Credentials() {
        typealias P = ProjectionConfigurationPolicy
        XCTAssertTrue(P.supportsDisplay(width: 3840, height: 2160, fps: 60, physicalWidthMM: 200))
        XCTAssertTrue(P.supportsDisplay(width: 2160, height: 3840, fps: 35, physicalWidthMM: 100))
        for (w, h, fps, mm) in [(319, 480, 30, 200), (801, 480, 30, 200), (3840, 2162, 30, 200), (800, 480, 31, 200), (800, 480, 25, 200), (800, 480, 30, 401), (Int.max, Int.max, 30, 200)] {
            XCTAssertFalse(P.supportsDisplay(width: w, height: h, fps: fps, physicalWidthMM: mm))
        }
        XCTAssertEqual(P.wifiIssue(ssid: "", password: "short"), .missingName)
        XCTAssertEqual(P.wifiIssue(ssid: String(repeating: "界", count: 11), password: "short"), .nameTooLong)
        XCTAssertNil(P.wifiIssue(ssid: String(repeating: "x", count: 32), password: ""))
        XCTAssertEqual(P.wifiIssue(ssid: "test", password: "1234567"), .invalidPassword)
        XCTAssertNil(P.wifiIssue(ssid: "test", password: "12345678"))
        XCTAssertNil(P.wifiIssue(ssid: "test", password: String(repeating: "界", count: 21)))
        XCTAssertEqual(P.wifiIssue(ssid: "test", password: String(repeating: "界", count: 22)), .invalidPassword)
    }

    func testRequestedRasterDoesNotUseProductLimits() {
        typealias P = ProjectionConfigurationPolicy
        for (w,h) in [(1,1),(800,300),(1281,720),(4096,1080),(5000,2336),(65535,65535)] {
            XCTAssertTrue(P.supportsRequestedDisplay(width: w, height: h, fps: 30, physicalWidthMM: 200))
            XCTAssertFalse(P.supportsDisplay(width: w, height: h, fps: 30, physicalWidthMM: 200))
        }
        for (w,h) in [(0,720),(-1,720),(65536,720),(Int.max,Int.max)] {
            XCTAssertFalse(P.supportsRequestedRaster(width: w, height: h))
        }
        XCTAssertFalse(P.supportsRequestedDisplay(width: 800, height: 300, fps: 31, physicalWidthMM: 200))
    }

    func testExperimentalAutomotiveDisplayIsExplicitAndBounded() {
        typealias P = ProjectionConfigurationPolicy
        XCTAssertFalse(P.supportsDisplay(width: 4032, height: 752, fps: 30, physicalWidthMM: 200))
        XCTAssertTrue(P.supportsExperimentalAutomotiveDisplay(width: 4032, height: 752, fps: 30, physicalWidthMM: 200))
        for (w, h, fps, mm) in [(4032, 756, 30, 200), (4032, 752, 60, 200), (4096, 752, 30, 200), (4032, 752, 30, 401), (Int.max, Int.max, 30, 200)] {
            XCTAssertFalse(P.supportsExperimentalAutomotiveDisplay(width: w, height: h, fps: fps, physicalWidthMM: mm))
        }
    }

    func testHistoricalSettingsRoundTripAndMigration() {
        let suite = "DerPlay.display.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DisplaySettingsStore(defaults: defaults)
        let initial = store.load(defaultIconWidthMM: 200)
        XCTAssertEqual(initial.resolutionIndex, 1); XCTAssertEqual(initial.aspectRatioIndex, 0)
        XCTAssertEqual(initial.frameRateIndex, 2); XCTAssertEqual(initial.codecIndex, 1)
        XCTAssertEqual(initial.iconWidthMM, 200); XCTAssertTrue(initial.carButton)
        defaults.set(30, forKey: "displayMaxFPS")
        store.applyBrowserDefaultIfNeeded()
        XCTAssertTrue(defaults.bool(forKey: "videoOutputEnabled"))
        XCTAssertEqual(defaults.integer(forKey: "displayMaxFPS"), 60)
        store.save(resolutionIndex: 3, aspectRatioTitle: "9:16", sizeModeIndex: 1, frameRateIndex: 1, codecIndex: 2,
                   iconWidthMM: 250, browserPerformance: "quality", autoRestart: true, showTouches: true, carButton: false)
        store.applyBrowserDefaultIfNeeded()
        XCTAssertEqual(defaults.integer(forKey: "displayResolutionIndex"), 3)
        XCTAssertEqual(defaults.string(forKey: "displayAspectRatio"), "9:16")
        XCTAssertEqual(defaults.integer(forKey: "displayMaxFPS"), 30)
        XCTAssertEqual(defaults.string(forKey: "videoCodec"), "h265")
        XCTAssertEqual(defaults.integer(forKey: "displaySizeMode"), 1)
        let loaded = DisplaySettingsStore(defaults: defaults).load(defaultIconWidthMM: 200)
        XCTAssertEqual(loaded.aspectRatioIndex, 11); XCTAssertEqual(loaded.frameRateIndex, 1)
        XCTAssertEqual(loaded.codecIndex, 2); XCTAssertEqual(loaded.iconWidthMM, 250)
        XCTAssertEqual(loaded.browserPerformance, "quality"); XCTAssertTrue(loaded.autoRestart); XCTAssertTrue(loaded.showTouches); XCTAssertFalse(loaded.carButton)
        defaults.set(99, forKey: "displayResolutionIndex"); defaults.set("unknown", forKey: "displayAspectRatio")
        defaults.set(99, forKey: "displayMaxFPS"); defaults.set("unknown", forKey: "videoCodec")
        let fallback = store.load(defaultIconWidthMM: 200)
        XCTAssertEqual(fallback.resolutionIndex, 4); XCTAssertEqual(fallback.aspectRatioIndex, 0)
        XCTAssertEqual(fallback.frameRateIndex, 2); XCTAssertEqual(fallback.codecIndex, 1)
    }
}

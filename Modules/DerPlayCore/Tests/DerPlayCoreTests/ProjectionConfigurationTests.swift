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

    func testResolutionTierSupportsLocalPhoneCanvasAsStandardBaseline() {
        typealias P = ProjectionConfigurationPolicy
        // iPhone-class native raster after even-pixel alignment.
        let native = P.alignedReportedRaster(width: 1179, height: 2556)!
        let low = P.tieredRaster(width: native.width, height: native.height, tier: .low)!
        let standard = P.tieredRaster(width: native.width, height: native.height, tier: .standard)!
        let high = P.tieredRaster(width: native.width, height: native.height, tier: .high)!
        XCTAssertEqual(standard.width, native.width)
        XCTAssertEqual(standard.height, native.height)
        XCTAssertLessThan(low.width * low.height, standard.width * standard.height)
        XCTAssertGreaterThan(high.width * high.height, standard.width * standard.height)
        XCTAssertEqual(Double(low.width) / Double(low.height), Double(native.width) / Double(native.height), accuracy: 0.002)
        XCTAssertEqual(Double(high.width) / Double(high.height), Double(native.width) / Double(native.height), accuracy: 0.002)
    }

    func testResolutionTierUsesPeerRasterAsStandardAndPreservesAspect() {
        typealias P = ProjectionConfigurationPolicy
        let landscape2K = (2560, 1440)
        XCTAssertEqual(P.tieredRaster(width: landscape2K.0, height: landscape2K.1, tier: .low)?.width, 1920)
        XCTAssertEqual(P.tieredRaster(width: landscape2K.0, height: landscape2K.1, tier: .low)?.height, 1080)
        XCTAssertEqual(P.tieredRaster(width: landscape2K.0, height: landscape2K.1, tier: .standard)?.width, 2560)
        XCTAssertEqual(P.tieredRaster(width: landscape2K.0, height: landscape2K.1, tier: .standard)?.height, 1440)
        XCTAssertEqual(P.tieredRaster(width: landscape2K.0, height: landscape2K.1, tier: .high)?.width, 3840)
        XCTAssertEqual(P.tieredRaster(width: landscape2K.0, height: landscape2K.1, tier: .high)?.height, 2160)

        let portrait = (1080, 2210)
        let low = P.tieredRaster(width: portrait.0, height: portrait.1, tier: .low)!
        let standard = P.tieredRaster(width: portrait.0, height: portrait.1, tier: .standard)!
        let high = P.tieredRaster(width: portrait.0, height: portrait.1, tier: .high)!
        XCTAssertEqual(standard.width, 1080); XCTAssertEqual(standard.height, 2210)
        XCTAssertEqual(low.width, 720); XCTAssertEqual(high.width, 1440)
        XCTAssertEqual(low.height % 2, 0); XCTAssertEqual(high.height % 2, 0)
        XCTAssertEqual(Double(low.width) / Double(low.height), Double(portrait.0) / Double(portrait.1), accuracy: 0.001)
        XCTAssertEqual(Double(high.width) / Double(high.height), Double(portrait.0) / Double(portrait.1), accuracy: 0.001)

        let fourK = P.tieredRaster(width: 3840, height: 2160, tier: .high)!
        XCTAssertEqual(fourK.width, 3840); XCTAssertEqual(fourK.height, 2160)
        XCTAssertEqual(P.fallbackRaster(tier: .low).width, 800)
        XCTAssertEqual(P.fallbackRaster(tier: .standard).width, 1280)
        XCTAssertEqual(P.fallbackRaster(tier: .high).width, 1920)
        XCTAssertNil(P.tieredRaster(width: 0, height: 1080, tier: .standard))
        let nonStandardPeer = P.tieredRaster(width: 1024, height: 600, tier: .standard)!
        XCTAssertEqual(nonStandardPeer.width, 1024); XCTAssertEqual(nonStandardPeer.height, 600)
        let nonStandardLow = P.tieredRaster(width: 1024, height: 600, tier: .low)!
        XCTAssertEqual(nonStandardLow.width, 820); XCTAssertEqual(nonStandardLow.height, 480)
        let nonStandardHigh = P.tieredRaster(width: 1024, height: 600, tier: .high)!
        XCTAssertEqual(nonStandardHigh.width, 1844); XCTAssertEqual(nonStandardHigh.height, 1080)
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

    func testFreshDisplayDefaultsAfterBrowserSetup() {
        let suite = "DerPlay.display.fresh.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DisplaySettingsStore(defaults: defaults)
        store.applyBrowserDefaultIfNeeded()
        let selection = store.load()
        XCTAssertEqual(selection.resolutionIndex, 1)
        XCTAssertEqual(selection.aspectRatioIndex, 0)
        XCTAssertEqual(selection.sizeModeIndex, 0)
        XCTAssertEqual(selection.frameRateIndex, 0)
        XCTAssertEqual(selection.codecIndex, 0)
        XCTAssertNil(defaults.object(forKey: "displayMaxFPS"))
        XCTAssertTrue(defaults.bool(forKey: "videoOutputEnabled"))
    }

    func testHistoricalSettingsRoundTripAndMigration() {
        let suite = "DerPlay.display.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DisplaySettingsStore(defaults: defaults)
        let initial = store.load()
        XCTAssertEqual(initial.resolutionIndex, 1); XCTAssertEqual(initial.aspectRatioIndex, 0)
        defaults.set(4, forKey: "displayResolutionIndex")
        XCTAssertEqual(store.load().resolutionIndex, 1, "legacy fixed-pixel index must not be misread as a new quality tier")
        XCTAssertEqual(initial.frameRateIndex, 0); XCTAssertEqual(initial.codecIndex, 0)
        XCTAssertEqual(initial.sizeModeIndex, 0)
        XCTAssertTrue(initial.carButton)
        defaults.set(30, forKey: "displayMaxFPS")
        store.applyBrowserDefaultIfNeeded()
        XCTAssertTrue(defaults.bool(forKey: "videoOutputEnabled"))
        XCTAssertEqual(defaults.integer(forKey: "displayMaxFPS"), 30, "first-run browser setup must preserve explicit FPS")
        defaults.set(250, forKey: "widthPhysicalMM")
        store.save(resolutionIndex: 3, aspectRatioTitle: "9:16", sizeModeIndex: 1, frameRateIndex: 1, codecIndex: 2,
                   browserPerformance: "quality", autoRestart: true, showTouches: true, carButton: false)
        store.applyBrowserDefaultIfNeeded()
        XCTAssertEqual(defaults.integer(forKey: "displayResolutionTier"), 2)
        XCTAssertEqual(defaults.string(forKey: "displayAspectRatio"), "9:16")
        XCTAssertEqual(defaults.integer(forKey: "displayMaxFPS"), 30)
        XCTAssertEqual(defaults.string(forKey: "videoCodec"), "h265")
        XCTAssertEqual(defaults.integer(forKey: "displaySizeMode"), 1)
        let loaded = DisplaySettingsStore(defaults: defaults).load()
        XCTAssertEqual(loaded.aspectRatioIndex, 11); XCTAssertEqual(loaded.frameRateIndex, 1)
        XCTAssertEqual(loaded.codecIndex, 2); XCTAssertNil(defaults.object(forKey: "widthPhysicalMM"))
        XCTAssertEqual(loaded.browserPerformance, "quality"); XCTAssertTrue(loaded.autoRestart); XCTAssertTrue(loaded.showTouches); XCTAssertFalse(loaded.carButton)
        defaults.set(99, forKey: "displayResolutionTier"); defaults.set("unknown", forKey: "displayAspectRatio")
        defaults.set(99, forKey: "displayMaxFPS"); defaults.set("unknown", forKey: "videoCodec")
        let fallback = store.load()
        XCTAssertEqual(fallback.resolutionIndex, 2); XCTAssertEqual(fallback.aspectRatioIndex, 0)
        XCTAssertEqual(fallback.frameRateIndex, 0); XCTAssertEqual(fallback.codecIndex, 0)
    }
}

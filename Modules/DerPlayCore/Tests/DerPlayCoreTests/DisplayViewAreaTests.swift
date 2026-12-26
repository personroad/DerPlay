import XCTest
import DerPlayCore

final class DisplayViewAreaTests: XCTestCase {
    private func withDefaults(_ run: (UserDefaults) -> Void) {
        let suite = "DerPlayCore.DisplayViewAreaTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        run(defaults)
    }

    func testLegacyOutputRecordsAndKoveDefault() {
        withDefaults { defaults in
            XCTAssertEqual(DisplayViewArea.load(output: 46, defaults: defaults), .init(bottom: 30))
            XCTAssertEqual(DisplayViewArea.load(output: 0, defaults: defaults), .full)
            defaults.set([4, 6, 8, 10], forKey: "carPlayViewArea.10")
            let area = DisplayViewArea.load(output: 10, defaults: defaults)
            XCTAssertEqual(area, .init(left: 4, right: 6, top: 8, bottom: 10))
            XCTAssertEqual(area.rect(width: 800, height: 480), .init(x: 4, y: 8, width: 790, height: 462))
            DisplayViewArea.full.save(output: 10, defaults: defaults)
            XCTAssertNil(defaults.object(forKey: "carPlayViewArea.10"))
            DisplayViewArea.full.save(output: 46, defaults: defaults)
            XCTAssertEqual(defaults.array(forKey: "carPlayViewArea.46") as? [Int], [0,0,0,0])
            XCTAssertEqual(DisplayViewArea.load(output: 46, defaults: defaults), .full)
        }
    }

    func testInstrumentScopeAndAdvancedDefault() {
        withDefaults { defaults in
            let a = "cfmoto800NKAdvanced.bike-A", b = "cfmoto800NKAdvanced.bike-B"
            XCTAssertEqual(DisplayViewArea.load(output: 67, instrument: a, defaults: defaults), .init(top: 22))
            DisplayViewArea.full.save(output: 67, instrument: a, defaults: defaults)
            XCTAssertEqual(defaults.array(forKey: "carPlayViewArea.67." + a) as? [Int], [0,0,0,0])
            XCTAssertEqual(DisplayViewArea.load(output: 67, instrument: a, defaults: defaults), .full)
            XCTAssertEqual(DisplayViewArea.load(output: 67, instrument: b, defaults: defaults), .init(top: 22))
            let saved = DisplayViewArea.Settings(area: .full, protocolOverride: .init(width: 720, height: 712, safeArea: .init(x:0,y:22,width:720,height:690),drawOutside: true))
            saved.save(output: 67, instrument: b, defaults: defaults)
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 67, instrument: b, defaults: defaults), saved)
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 67, instrument: a, defaults: defaults), .init(area: .full))
            XCTAssertNil(defaults.object(forKey: "carPlayViewArea.67"))
            DisplayViewArea(top: 22).save(output: 67, instrument: b, defaults: defaults)
            XCTAssertNil(defaults.object(forKey: "carPlayViewArea.67." + b))
            XCTAssertEqual(DisplayViewArea.load(output: 67, instrument: b, defaults: defaults), .init(top: 22))
            XCTAssertEqual(DisplayViewArea.load(output: 46, defaults: defaults), .init(bottom:30))
        }
    }

    func testProtocolOverrideAndExplicitWallpaperRecords() {
        withDefaults { defaults in
            let safe = DisplayViewArea.Rect(x: 0, y: 0, width: 640, height: 480)
            var override = DisplayViewArea.ProtocolOverride(width: 800, height: 480, safeArea: safe, drawOutside: true)
            let original = DisplayViewArea.Settings(area: .full, protocolOverride: override)
            original.save(output: 9, defaults: defaults)
            XCTAssertEqual(defaults.array(forKey: "carPlayViewArea.9")?.count, 11)
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 9, defaults: defaults), original)
            override.sharedWallpaper = true
            let wallpaper = DisplayViewArea.Settings(area: .full, protocolOverride: override)
            wallpaper.save(output: 9, defaults: defaults)
            XCTAssertEqual(defaults.array(forKey: "carPlayViewArea.9")?.count, 12)
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 9, defaults: defaults), wallpaper)
            XCTAssertFalse(override.isApplicable(to: .full, width: 1000, height: 480))
        }
    }

    func testLocalSplitAndPhysicalRegionsPreserveRecordShapes() {
        withDefaults { defaults in
            var split = DisplayViewArea.LocalSplit(side: 2, percent: 25, details: true)
            let adaptive = DisplayViewArea.Settings(area: .full, localSplit: split)
            adaptive.save(output: 11, defaults: defaults)
            XCTAssertEqual(defaults.array(forKey: "carPlayViewArea.11") as? [Int], [0,0,0,0,-1,2,25,1])
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 11, defaults: defaults), adaptive)
            split.regions = .init(width: 800, height: 480,
                                  main: .init(x: 0, y: 0, width: 600, height: 480),
                                  battery: .init(x: 600, y: 0, width: 200, height: 400),
                                  status: .init(x: 600, y: 400, width: 200, height: 80))
            let physical = DisplayViewArea.Settings(area: .full, localSplit: split)
            physical.save(output: 11, defaults: defaults)
            XCTAssertEqual(defaults.array(forKey: "carPlayViewArea.11")?.count, 22)
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 11, defaults: defaults), physical)
            split.regions = .init(width: 800, height: 480,
                                  main: .init(x: 0, y: 0, width: 700, height: 480),
                                  battery: .init(x: 600, y: 0, width: 200, height: 480), status: nil)
            DisplayViewArea.Settings(area: .full, localSplit: split).save(output: 11, defaults: defaults)
            XCTAssertEqual(DisplayViewArea.loadSettings(output: 11, defaults: defaults), physical)
        }
    }
}

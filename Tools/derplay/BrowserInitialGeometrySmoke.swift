import Foundation
struct BrowserDisplay: Equatable {
    let width: Int, height: Int
    let screenWidth: Int?, screenHeight: Int?
    let devicePixelRatio: Double
    let refreshHz: Int
    let supportsH265: Bool
    let fullscreen: Bool
    let peer: String
}
@main struct BrowserInitialGeometrySmoke {
    static func main() {
        let d = UserDefaults.standard
        let keys = ["carScreens", "carScreenDefault", "derplay.carLife.lastNegotiation"]
        let saved = keys.map { d.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { d.set(value, forKey: key) } }
        keys.forEach { d.removeObject(forKey: $0) }
        let bounds: [DisplayGeometry.Size] = [.init(width: 1280, height: 720), .init(width: 1920, height: 1080)]
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message); count += 1
        }
        func ratio() -> (width: Int, height: Int)? {
            BrowserInitialGeometry.savedRatio(history: CarScreenStore.preferred(), landscapeBounds: bounds)
        }
        func display(_ w: Int, _ h: Int, _ sw: Int, _ sh: Int) -> BrowserDisplay {
            .init(width: w, height: h, screenWidth: sw, screenHeight: sh, devicePixelRatio: 1, refreshHz: 30, supportsH265: true, fullscreen: false, peer: "synthetic")
        }
        func raster() -> DisplayGeometry.Size? {
            guard let r = ratio() else { return nil }
            return DisplayGeometry.fitPreservingRatio(ratioWidth: r.width, ratioHeight: r.height, landscapeBounds: bounds)?.size
        }
        check(ratio() == nil, "no history => initial default path")
        let a = CarScreenStore.recordCurrent(display(900, 1200, 1080, 1920))
        check(ratio()?.width == 900 && ratio()?.height == 1200, "use actual viewport, not physical screen")
        check(raster() == .init(width: 720, height: 960), "portrait raster")
        let b = CarScreenStore.recordCurrent(display(1000, 1000, 1200, 1200))
        check(ratio()?.width == 1000 && ratio()?.height == 1000, "latest screen")
        check(raster() == .init(width: 720, height: 720), "square raster")
        CarScreenStore.setDefault(a.key)
        check(ratio()?.width == 900 && ratio()?.height == 1200, "explicit profile remains respected")
        CarScreenStore.remove(a.key)
        check(ratio()?.width == 1000, "removed preferred profile uses remaining recent profile")
        let b2 = CarScreenStore.recordCurrent(display(1200, 800, 1200, 1200))
        check(b2.key == b.key, "same physical screen updated")
        check(ratio()?.width == 1200 && ratio()?.height == 800, "last viewport updated on same profile")
        check(raster() == .init(width: 1080, height: 720), "landscape raster")
        check(d.data(forKey: "carScreens") != nil, "real persisted record exists")
        CarScreenStore.remove(b.key)
        check(ratio() == nil, "deletion returns default")
        var invalid = a; invalid.width = 0
        check(BrowserInitialGeometry.savedRatio(history: invalid, landscapeBounds: bounds) == nil, "invalid zero dimension")
        invalid.width = 17000
        check(BrowserInitialGeometry.savedRatio(history: invalid, landscapeBounds: bounds) == nil, "out of range")
        invalid.width = 1; invalid.height = 16000
        check(BrowserInitialGeometry.savedRatio(history: invalid, landscapeBounds: bounds) == nil, "unencodable ratio")
        d.set(Data([0xff]), forKey: "carScreens")
        check(ratio() == nil, "invalid persisted JSON")
        CarScreenStore.recordCarLifeNegotiation(a)
        check(ratio() == nil, "CarLife history isolated")
        print("BrowserInitialGeometrySmoke: \(count)/\(count) PASS")
    }
}

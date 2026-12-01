import Foundation
@main struct Smoke {
    static func main() {
        var count = 0
        func check(_ value: @autoclosure () -> Bool) { precondition(value()); count += 1 }
        typealias S = CarPlayGeometrySession
        let suite = "r327.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = S.Store(defaults: defaults)
        let modes = ["local", "browser"] + (1...11).map { "output-\($0)" }
        let observed = S.nativeLandscapeDisplay(width: 1179, height: 2556)
        check(observed.display?.region.width == 2556)
        check(observed.display?.region.height == 1179)
        check(observed.viewArea == nil && observed.safeArea == nil)
        check(S.nativeLandscapeDisplay(width: .infinity, height: 100).display == nil)
        check(S.nativeLandscapeDisplay(width: 10.5, height: 100).display == nil)
        check(S.nativeLandscapeDisplay(width: 0, height: 100).display == nil)
        for (i,mode) in modes.enumerated() {
            check(store.read(mode) == .absent)
            let d = S.Definition(layout: .localRight, localPixels: 100+i)
            check(store.save(d, mode: mode))
            check(store.read(mode) == .defined(d))
        }
        for (i,mode) in modes.enumerated() {
            let snap = S.Snapshot(mode: mode, observed: observed, definition: store.read(mode), rasterWidth: 1280, rasterHeight: 720)
            check(snap.localCandidate?.local?.width == 100+i)
            check(snap.rasterWidth == 1280 && snap.rasterHeight == 720)
            check(snap.protocolCandidate?.viewArea == nil)
            let external = S.Snapshot(mode: mode, observed: .init(), definition: store.read(mode), rasterWidth: 1280, rasterHeight: 720)
            check(external.localCandidate == nil)
        }
        check(!store.save(.init(layout: .full, localPixels: 1), mode: "local"))
        check(store.read("bad.mode") == .invalid)
        defaults.set("corrupt", forKey: "derplay.officialGeometry.v1.local")
        check(store.read("local") == .invalid)
        let absent = S.Snapshot(mode: "future", observed: observed, definition: .absent, rasterWidth: 800, rasterHeight: 480)
        check(absent.protocolCandidate == nil && absent.localCandidate == nil)
        print("PASS \(count) assertions")
    }
}

import Foundation
@main struct Smoke {
    static func main() throws {
        typealias G = ModeRegionGeometry
        let canvas = G.Region(x: 0, y: 0, width: 1920, height: 720)
        let safe = G.Region(x: 100, y: 20, width: 1720, height: 680)
        let op = G.Region(x: 200, y: 40, width: 1280, height: 640)
        let measured = G.Regions(canvas: .init(region: canvas, origin: .measured), safe: .init(region: safe, origin: .measured))
        var n = 0
        func check(_ result: Bool, _ name: String) { precondition(result, name); n += 1; print("PASS \(name)") }
        let snap = G.Snapshot(observed: measured, protocolPolicy: .init(operation: op, drawOutsideSafeArea: false), localPolicy: .init())
        check(measured.valid, "measured valid")
        check(snap.observed.operation == nil, "unknown remains unknown")
        check(snap.protocolRegions?.operation?.origin == .configured, "explicit override provenance")
        check(snap.localRegions?.operation == nil, "local independent")
        let wire = G.carPlayViewArea(snap)!
        check(wire["widthPixels"] as? Int == 1920, "canvas wire")
        check((wire["safeArea"] as? [String: Any])?["drawUIOutsideSafeArea"] as? Bool == false, "background flag")
        check(wire["operation"] == nil, "no invented wire field")
        check(G.carPlayViewArea(.init(observed: .init(), protocolPolicy: .init(), localPolicy: .init())) == nil, "unknown not serialized")
        check(G.Policy(operation: .init(x: Int.max, y: 0, width: 1, height: 1)).resolve(measured) == nil, "overflow input rejected")
        check(G.Policy(canvas: .init(x: 0, y: 0, width: 800, height: 480)).resolve(measured) == nil, "stale incompatible regions rejected")
        check(G.Policy(operation: .init(x: 0, y: 0, width: 50, height: 50)).resolve(measured) != nil, "no forced safe nesting")
        var store = G.Store()
        let session = UUID(); let scope = G.Scope(mode: "local", session: session)
        check(store.set(snap, for: scope), "store valid")
        for mode in ["browser", "carLife", "airPlay", "tailing", "ninebot", "zeeho", "ninebotSeven", "ninebot43", "zeehoSEPlus", "zeehoAE2", "cfmoto5", "cfmoto62", "future"] {
            check(store.get(.init(mode: mode, session: session)) == nil, "isolation \(mode)")
            check(store.set(snap, for: .init(mode: mode, session: session)), "supports \(mode)")
        }
        check(store.get(.init(mode: "local", session: UUID())) == nil, "session isolation")
        let decoded = try JSONDecoder().decode(G.Snapshot.self, from: JSONEncoder().encode(snap))
        check(decoded == snap, "round trip")
        store.remove(scope); check(store.get(scope) == nil, "session removal")
        print("\(n)/\(n) PASS")
    }
}

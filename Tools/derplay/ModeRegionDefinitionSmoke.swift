import Foundation
@main struct DefinitionSmoke {
    static func main() {
        typealias G = ModeRegionGeometry
        let suite = "derplay.regionDefinition.smoke.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = G.DefinitionStore(defaults: defaults)
        let keys = [DerPlayProtocolPreferences.scope(output: 0, browserEnabled: false), DerPlayProtocolPreferences.scope(output: 0, browserEnabled: true)] + (1...11).map { DerPlayProtocolPreferences.scope(output: $0, browserEnabled: true) }
        let canvas = G.Region(x: 0, y: 0, width: 1920, height: 720)
        let safe = G.Region(x: 100, y: 20, width: 1720, height: 680)
        let observed = G.Regions(canvas: .init(region: canvas, origin: .negotiated))
        let definition = G.Definitions(protocolPolicy: .init(safe: safe, drawOutsideSafeArea: false), localPolicy: .init())
        var count = 0
        func check(_ ok: Bool, _ name: String) { precondition(ok, name); count += 1; print("PASS \(name)") }
        check(Set(keys).count == 13, "canonical modes distinct")
        for mode in keys {
            check(store.read(mode: mode) == .absent, "unset \(mode)")
            check(store.save(definition, mode: mode), "save \(mode)")
        }
        let reopened = G.DefinitionStore(defaults: UserDefaults(suiteName: suite)!)
        for mode in keys { check(reopened.read(mode: mode) == .defined(definition), "reopen \(mode)") }
        check(store.remove(mode: keys[0]), "clear local")
        check(store.read(mode: keys[0]) == .absent && store.read(mode: keys[1]) == .defined(definition), "clear isolated")
        check(store.read(mode: "future-mode") == .absent, "future isolated")
        check(store.save(definition, mode: "future-mode"), "future allowed")
        check(!store.save(definition, mode: "invalid.mode") && store.read(mode: "invalid.mode") == .invalid, "invalid key")
        check(!store.save(.init(protocolPolicy: .init(canvas: .init(x: 1, y: 0, width: 1920, height: 720))), mode: keys[1]), "nonzero canvas rejected")
        check(!store.save(.init(protocolPolicy: .init(canvas: .init(x: 0, y: 0, width: 800, height: 480), safe: safe)), mode: keys[1]), "out of canvas rejected")
        check(store.read(mode: keys[1]) == .defined(definition), "invalid write preserves previous value")
        let snapshot = definition.snapshot(observed: observed)!
        check(snapshot.observed.safe == nil, "no fabricated observation")
        check(snapshot.protocolRegions?.safe?.region == safe && snapshot.localRegions?.safe == nil, "independent resolution")
        check((G.carPlayViewArea(snapshot)?["safeArea"] as? [String: Any])?["drawUIOutsideSafeArea"] as? Bool == false, "configured flag")
        check(definition.snapshot(observed: .init(canvas: .init(region: .init(x: 0, y: 0, width: 800, height: 480), origin: .negotiated))) == nil, "actual canvas mismatch rejected")
        defaults.set(Data([0, 1]), forKey: "derplay.regionDefinitions.v1.\(keys[1])")
        check(store.read(mode: keys[1]) == .invalid, "malformed persisted record not treated as absent")
        check(store.read(mode: keys[2]) == .defined(definition), "corruption isolated")
        print("\(count)/\(count) PASS")
    }
}

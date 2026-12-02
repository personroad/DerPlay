import Foundation
@main struct Smoke {
 static func main() throws {
  typealias S = CarPlayGeometrySession
  typealias P = S.PaneItem
  var count = 0
  func check(_ b: Bool) { precondition(b); count += 1 }
  let items: [P] = [
    .init(content: .carPlayMain, source: .phoneMainVideo, renderer: .phone, role: .primary),
    .init(content: .navigationMap, source: .phoneNavigationVideo, renderer: .phone, role: .auxiliary),
    .init(content: .navigationGuidance, source: .phoneMetadata, renderer: .receiver, role: .auxiliary),
    .init(content: .music, source: .phoneMetadata, renderer: .receiver, role: .auxiliary),
    .init(content: .phone, source: .phoneMetadata, renderer: .receiver, role: .auxiliary),
    .init(content: .batteryBMS, source: .vehicle, renderer: .receiver, role: .instrument),
    .init(content: .tirePressure, source: .vehicle, renderer: .receiver, role: .instrument),
    .init(content: .speed, source: .vehicle, renderer: .receiver, role: .instrument),
    .init(content: .customControls, source: .receiver, renderer: .receiver, role: .auxiliary),
    .init(content: .vehicleInterface, source: .receiver, renderer: .receiver, role: .vehicleInterface),
    .init(content: .camera, source: .vehicle, renderer: .receiver, role: .vehicleInterface),
    .init(content: .warning, source: .vehicle, renderer: .receiver, role: .overlay)]
  let base = S.Definition(layout: .localRight, localPixels: 100, advanced: .init(paneContent: .phoneMetadata))
  let prefs = S.PanePreferences(items: items)
  check(prefs.valid)
  let next = try CarPlayGeometryEditor.replacePanes(base, preferences: prefs)
  check(next.valid); check(next.protocolPolicy == base.protocolPolicy); check(next.localPolicy == base.localPolicy); check(next.advanced == base.advanced); check(next.layout == base.layout); check(next.localPixels == base.localPixels)
  let suite = "r345.\(UUID())"; let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = S.Store(defaults: defaults)
  for mode in ["local", "browser"] + (1...11).map({"output-\($0)"}) { check(store.save(next, mode: mode)); check(store.read(mode) == .defined(next)) }
  check(store.save(base, mode: "browser")); check(store.read("local") == .defined(next)); check(store.read("browser") == .defined(base))
  let old = try JSONDecoder().decode(S.Definition.self, from: JSONEncoder().encode(base)); check(old == base && old.panes == nil)
  let cleared = try CarPlayGeometryEditor.replacePanes(next, preferences: nil); check(cleared == base)
  for item in items { check(item.valid); var wrong = item; wrong.renderer = item.renderer == .phone ? .receiver : .phone; check(!wrong.valid) }
  for invalid in [S.PanePreferences(items: [items[0],items[0]]), .init(items: Array(repeating: items[0], count: 13)), .init(items: [.init(content: .music, source: .vehicle, renderer: .receiver, role: .auxiliary)])] {
    check(!invalid.valid); do { _ = try CarPlayGeometryEditor.replacePanes(base, preferences: invalid); fatalError("accepted invalid") } catch { count += 1 }
  }
  check(S.PanePreferences(items: []).valid)
  check(store.reset("local")); check(store.read("local") == .absent); check(store.read("browser") == .defined(base))
  print("PASS \(count) assertions")
 }
}

import Foundation
@main struct Smoke {
 static func main() throws {
  typealias E = CarPlayGeometryEditor
  typealias S = CarPlayGeometrySession
  var count = 0
  func check(_ value: Bool) { precondition(value); count += 1 }
  let suite = "r329.\(UUID())"; let defaults = UserDefaults(suiteName: suite)!
  defer { defaults.removePersistentDomain(forName: suite) }
  let store = S.Store(defaults: defaults)
  let base = S.Definition(layout: .localRight, localPixels: 100)
  let next = try E.replaceProtocol(base, display: "0,0,1280,720", viewArea: "0,0,1280,720", safeArea: "100,0,1080,720", drawOutside: "1")
  check(next.valid); check(next.layout == base.layout); check(next.localPixels == 100); check(next.localPolicy == base.localPolicy)
  check(E.text(next.protocolPolicy.safeArea) == "100,0,1080,720"); check(next.protocolPolicy.drawOutsideSafeArea == true)
  for mode in ["local", "browser"] + (1...11).map({"output-\($0)"}) { check(store.save(next, mode: mode)); check(store.read(mode) == .defined(next)) }
  for bad in ["1,2,3", "1,,3,4", "0,0,0,720", "-1,0,10,10", "0,0,999999999999999999999,2", "0,0,1.5,2"] { do { _ = try E.parse(bad); fatalError("accepted bad input") } catch { count += 1 } }
  for bad in ["1,0,1280,720", "0,0,100,100"] { do { _ = try E.replaceProtocol(next, display: bad, viewArea: "0,0,1280,720", safeArea: "100,0,1080,720", drawOutside: "1"); fatalError("accepted bad geometry") } catch { count += 1 } }
  do { _ = try E.replaceProtocol(next, display: "", viewArea: "", safeArea: "", drawOutside: "2"); fatalError("accepted invalid flag") } catch { count += 1 }
  let cleared = try E.replaceProtocol(next, display: "", viewArea: "", safeArea: "", drawOutside: "")
  check(cleared == base); check(store.read("local") == .defined(next)); check(store.reset("local")); check(store.read("local") == .absent); check(store.read("browser") == .defined(next)); check(!store.reset("bad.mode"))
  defaults.set("bad", forKey: "derplay.officialGeometry.v1.local"); check(store.read("local") == .invalid); check(store.reset("local")); check(store.read("local") == .absent)
  print("PASS \(count) assertions")
 }
}

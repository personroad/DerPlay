import Foundation
@main struct Smoke {
 static func main() throws {
  typealias E = CarPlayGeometryEditor
  typealias S = CarPlayGeometrySession
  typealias G = CarPlayDisplayGeometry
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

  // R343: local composition edits are independent of CarPlay wire geometry.
  let wireBefore = next.protocolPolicy
  let canvas = "0,0,1920,1080"
  let left = try E.replaceLocal(next, display: canvas, layout: "localLeft", localPixels: "320")
  check(left.valid); check(left.protocolPolicy == wireBefore); check(left.localPolicy.display?.width == 1920)
  check(left.layout == .localLeft && left.localPixels == 320)
  let leftPlan = G.Composition.plan(display: left.localPolicy.display!, layout: left.layout, localPixels: left.localPixels)!
  check(leftPlan.local?.width == 320 && leftPlan.local?.x == 0)
  check(leftPlan.carPlay.x == 320 && leftPlan.carPlay.width == 1600)
  let right = try E.replaceLocal(left, display: canvas, layout: "localRight", localPixels: "400")
  let rightPlan = G.Composition.plan(display: right.localPolicy.display!, layout: right.layout, localPixels: right.localPixels)!
  check(rightPlan.local?.x == 1520 && rightPlan.local?.width == 400)
  check(rightPlan.carPlay.x == 0 && rightPlan.carPlay.width == 1520)
  let top = try E.replaceLocal(left, display: canvas, layout: "localTop", localPixels: "180")
  let topPlan = G.Composition.plan(display: top.localPolicy.display!, layout: top.layout, localPixels: top.localPixels)!
  check(topPlan.local?.height == 180 && topPlan.local?.y == 0 && topPlan.carPlay.y == 180)
  let bottom = try E.replaceLocal(left, display: canvas, layout: "localBottom", localPixels: "200")
  let bottomPlan = G.Composition.plan(display: bottom.localPolicy.display!, layout: bottom.layout, localPixels: bottom.localPixels)!
  check(bottomPlan.local?.y == 880 && bottomPlan.local?.height == 200)
  let full = try E.replaceLocal(bottom, display: canvas, layout: "full", localPixels: "0")
  check(full.layout == .full && full.localPixels == 0)
  check(full.protocolPolicy == wireBefore)
  check(E.layoutTitle(.localRight).contains("右"))
  for (display, layout, pixels) in [(canvas, "localLeft", "0"), (canvas, "localRight", "1920"), (canvas, "localTop", "1080"), ("1,0,1920,1080", "localLeft", "100"), (canvas, "unknown", "100"), (canvas, "full", "10"), (canvas, "localLeft", "-1"), (canvas, "localBottom", "16384")] {
    do { _ = try E.replaceLocal(next, display: display, layout: layout, localPixels: pixels); fatalError("accepted invalid local layout") } catch { count += 1 }
  }
  check(store.save(left, mode: "local")); check(store.read("local") == .defined(left))
  check(store.read("browser") == .defined(next)); check(store.save(right, mode: "browser")); check(store.read("local") == .defined(left))
  // Advanced candidates persist by mode, with backward compatible optional decoding.
  var prefs = S.AdvancedPreferences(physicalSize: .init(widthMM: 210, heightMM: 100), statusBar: .bottom, appearance: .dark, mapAppearance: .light, cornerClipping: false, focusTransfer: true, dynamicResize: true, paneContent: .phoneMetadata)
  let advanced = try E.replaceAdvanced(left, preferences: prefs)
  check(advanced.valid); check(advanced.protocolPolicy == left.protocolPolicy); check(advanced.localPolicy == left.localPolicy); check(advanced.layout == left.layout)
  check(store.save(advanced, mode: "local")); check(store.read("local") == .defined(advanced)); check(store.read("browser") == .defined(right))
  let baseJSON = try JSONEncoder().encode(left)
  check(!(String(data: baseJSON, encoding: .utf8)!.contains("advanced")))
  let decoded = try JSONDecoder().decode(S.Definition.self, from: baseJSON)
  check(decoded == left && decoded.advanced == nil)
  let clearedAdvanced = try E.replaceAdvanced(advanced, preferences: nil)
  check(clearedAdvanced == left)
  prefs.cornerClipping = true
  do { _ = try E.replaceAdvanced(left, preferences: prefs); fatalError("accepted conflicting mask") } catch { count += 1 }
  prefs.cornerClipping = false
  for bad in [0.0, -1.0, Double.infinity, Double.nan] {
    prefs.physicalSize = .init(widthMM: bad, heightMM: 100)
    do { _ = try E.replaceAdvanced(left, preferences: prefs); fatalError("accepted invalid physical size") } catch { count += 1 }
  }
  prefs.physicalSize = nil
  for content in [S.AdvancedPreferences.PaneContent.receiverUI, .phoneMetadata, .phoneNavigationStream] {
    prefs.paneContent = content
    let candidate = try E.replaceAdvanced(left, preferences: prefs)
    check(candidate.advanced?.paneContent == content); check(candidate.protocolPolicy == left.protocolPolicy)
  }
  print("PASS \(count) assertions")
 }
}

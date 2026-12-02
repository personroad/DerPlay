import Foundation
@main struct Smoke {
 static func main() throws {
  typealias S = CarPlayGeometrySession
  typealias E = CarPlayGeometryEditor
  var n = 0
  func check(_ b: Bool) { precondition(b, "assertion \(n+1)"); n += 1 }
  func reject(_ f: () throws -> S.Definition) { do { _ = try f(); preconditionFailure("accepted invalid") } catch { n += 1 } }
  let base = S.Definition()
  var d = try E.editPane(base,content:.music,source:"phoneMetadata",renderer:"receiver",role:"overlay")
  d = try E.editPane(d,content:.carPlayMain,source:"phoneMainVideo",renderer:"phone",role:"primary")
  d = try E.editPaneRegion(d,content:.music,input:"20,20,40,40")
  d = try E.editPaneRegion(d,content:.carPlayMain,input:"0,0,80,80")
  let legacy = d
  func snap(_ w: Int = 100) -> S.Snapshot { .init(mode:"local",observed:S.nativeLandscapeDisplay(width:Double(w),height:100),definition:.defined(d),rasterWidth:100,rasterHeight:100) }
  check(snap().layerCandidate == nil)
  d = try E.editPaneLayer(d,content:.carPlayMain,order:"-1",touch:"receive")
  check(snap().layerCandidate == nil)
  for (z,t) in [("-1","block"),("1025","receive"),("-1025","receive"),("1",""),("","receive"),("a","block"),("1","unknown")] { reject { try E.editPaneLayer(d,content:.music,order:z,touch:t) } }
  reject { try E.editPaneLayer(d,content:.speed,order:"3",touch:"receive") }
  for policy in ["receive","passthrough","block"] {
   d = try E.editPaneLayer(d,content:.music,order:"2",touch:policy)
   let plan = snap().layerCandidate!
   check(plan.backToFront.map(\.content) == [.carPlayMain,.music])
   for x in -1...100 { for y in -1...100 {
    let expected: S.LayerPlan.Hit
    if x < 0 || y < 0 || x >= 100 || y >= 100 { expected = .outside }
    else if (20..<60).contains(x) && (20..<60).contains(y) && policy == "block" { expected = .blocked(.music) }
    else if (20..<60).contains(x) && (20..<60).contains(y) && policy == "receive" { expected = .target(.music,x:x-20,y:y-20) }
    else if x < 80 && y < 80 { expected = .target(.carPlayMain,x:x,y:y) }
    else { expected = .none }
    check(plan.hit(x:x,y:y) == expected)
   }}
  }
  check(snap(70).layerCandidate == nil)
  let before = d.panes!.items[0].layer
  d = try E.editPane(d,content:.music,source:"phoneMetadata",renderer:"receiver",role:"auxiliary")
  check(d.panes!.items[0].layer == before)
  d = try E.editPaneRegion(d,content:.music,input:"21,21,39,39")
  check(d.panes!.items[0].layer == before)
  check(d.protocolPolicy == legacy.protocolPolicy && d.localPolicy == legacy.localPolicy)
  let suite = "r349.\(UUID())"; let defaults = UserDefaults(suiteName:suite)!; defer { defaults.removePersistentDomain(forName:suite) }
  let store = S.Store(defaults:defaults)
  check(store.save(d,mode:"local")); check(store.save(legacy,mode:"browser")); check(store.read("local") == .defined(d)); check(store.read("browser") == .defined(legacy))
  let decoded = try JSONDecoder().decode(S.Definition.self,from:JSONEncoder().encode(legacy)); check(decoded == legacy && decoded.panes!.items.allSatisfy { $0.layer == nil })
  d = try E.editPaneLayer(d,content:.music,order:"",touch:""); check(snap().layerCandidate == nil); check(d.panes!.items[0].region != nil)
  d = try E.editPaneRegion(d,content:.music,input:""); check(snap().layerCandidate?.backToFront.count == 1)
  d = try E.editPaneLayer(d,content:.carPlayMain,order:"0",touch:"passthrough"); check(snap().layerCandidate?.hit(x:0,y:0) == S.LayerPlan.Hit.none)
  print("PASS \(n) assertions")
 }
}

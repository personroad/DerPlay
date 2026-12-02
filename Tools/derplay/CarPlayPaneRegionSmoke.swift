import Foundation
@main struct Smoke {
 static func main() throws {
  typealias S = CarPlayGeometrySession
  typealias E = CarPlayGeometryEditor
  var n = 0
  func check(_ b: Bool) { precondition(b); n += 1 }
  func reject(_ f: () throws -> S.Definition) { do { _ = try f(); preconditionFailure("accepted invalid") } catch { n += 1 } }
  let base = S.Definition()
  var d = try E.editPane(base,content:.music,source:"phoneMetadata",renderer:"receiver",role:"auxiliary")
  d = try E.editPane(d,content:.carPlayMain,source:"phoneMainVideo",renderer:"phone",role:"primary")
  let legacy = try JSONDecoder().decode(S.Definition.self,from: JSONEncoder().encode(d)); check(legacy == d); check(legacy.panes?.items.allSatisfy { $0.region == nil } == true)
  reject { try E.editPaneRegion(d,content:.speed,input:"0,0,10,10") }
  for invalid in ["-1,0,1,1","0,0,0,1","16384,0,1,1","1,2,3","a,0,1,1","9223372036854775807,0,1,1"] { reject { try E.editPaneRegion(d,content:.music,input:invalid) } }
  d = try E.editPaneRegion(d,content:.music,input:"600,0,200,200")
  d = try E.editPaneRegion(d,content:.carPlayMain,input:"0,0,800,480")
  check(d.valid); check(d.protocolPolicy == base.protocolPolicy); check(d.localPolicy == base.localPolicy); check(d.layout == base.layout)
  let r = d.panes!.items[0].region
  d = try E.editPane(d,content:.music,source:"phoneMetadata",renderer:"receiver",role:"overlay"); check(d.panes!.items[0].region == r)
  func snap(_ w: Int, _ h: Int) -> S.Snapshot { .init(mode:"local",observed:S.nativeLandscapeDisplay(width:Double(w),height:Double(h)),definition:.defined(d),rasterWidth:800,rasterHeight:480) }
  check(snap(800,480).paneRegionCandidates?.count == 2); check(snap(800,480).paneRegionCandidates?[.music] == r); check(snap(799,480).paneRegionCandidates == nil); check(snap(0,0).paneRegionCandidates == nil)
  reject { try E.replaceLocal(d,display:"0,0,799,480",layout:"full",localPixels:"0") }
  d = try E.replaceLocal(d,display:"0,0,800,480",layout:"full",localPixels:"0")
  reject { try E.editPaneRegion(d,content:.music,input:"700,0,200,200") }
  check(snap(0,0).paneRegionCandidates?.count == 2)
  let suite = "r347.\(UUID())"; let defaults = UserDefaults(suiteName:suite)!; defer { defaults.removePersistentDomain(forName:suite) }
  let store = S.Store(defaults:defaults); check(store.save(d,mode:"local")); check(store.save(base,mode:"browser")); check(store.read("local") == .defined(d)); check(store.read("browser") == .defined(base))
  d = try E.editPaneRegion(d,content:.music,input:" "); check(d.panes!.items[0].region == nil); check(d.panes!.items[0].role == .overlay); check(d.panes!.items[1].region != nil)
  d = try E.editPane(d,content:.carPlayMain,source:"",renderer:"",role:""); check(d.panes!.items.count == 1); check(snap(800,480).paneRegionCandidates?.isEmpty == true)
  check(store.read("local") != .defined(d))
  // Every content kind can be bound independently, including overlapping overlays.
  let combinations: [(S.PaneItem.Content,String,String)] = [(.carPlayMain,"phoneMainVideo","phone"),(.navigationMap,"phoneNavigationVideo","phone"),(.navigationGuidance,"phoneMetadata","receiver"),(.music,"phoneMetadata","receiver"),(.phone,"phoneMetadata","receiver"),(.batteryBMS,"vehicle","receiver"),(.tirePressure,"vehicle","receiver"),(.speed,"vehicle","receiver"),(.customControls,"receiver","receiver"),(.vehicleInterface,"vehicle","receiver"),(.camera,"vehicle","receiver"),(.warning,"vehicle","receiver")]
  d = base
  for (i,c) in combinations.enumerated() {
   d = try E.editPane(d,content:c.0,source:c.1,renderer:c.2,role:"auxiliary")
   d = try E.editPaneRegion(d,content:c.0,input:"\(i),0,100,100")
   check(d.panes!.items.count == i+1); check(d.panes!.items[i].region?.x == i)
  }
  check(snap(800,480).paneRegionCandidates?.count == 12)
  check(store.save(d,mode:"output-1")); check(store.read("output-1") == .defined(d)); check(store.read("browser") == .defined(base))
  print("PASS \(n) assertions")
 }
}

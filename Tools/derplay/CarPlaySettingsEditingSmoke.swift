import Foundation
@main struct Smoke {
 static func main() throws {
  typealias E = CarPlayGeometryEditor
  typealias S = CarPlayGeometrySession
  var n = 0
  func check(_ b: Bool) { precondition(b); n += 1 }
  func reject(_ f: () throws -> S.Definition) { do { _ = try f(); preconditionFailure("accepted invalid input") } catch { n += 1 } }
  let base = S.Definition(layout: .localRight, localPixels: 100)
  var d = base
  let inputs: [(E.AdvancedField,String)] = [(.physicalSize,"120.5,70"),(.statusBar,"bottom"),(.appearance,"dark"),(.mapAppearance,"light"),(.cornerClipping,"1"),(.focusTransfer,"0"),(.dynamicResize,"1")]
  for (field,input) in inputs { d = try E.editAdvanced(d,field:field,input:input); check(d.valid); check(!E.advancedText(field,d.advanced).isEmpty); check(d.layout == base.layout && d.protocolPolicy == base.protocolPolicy && d.localPolicy == base.localPolicy) }
  check(d.advanced?.physicalSize?.widthMM == 120.5)
  for input in ["0,10","nan,2","inf,2","1,","1,2,3","bad"] { reject { try E.editAdvanced(d,field:.physicalSize,input:input) } }
  reject { try E.editAdvanced(d,field:.statusBar,input:"right") }
  reject { try E.editAdvanced(d,field:.dynamicResize,input:"yes") }
  reject { try E.replaceProtocol(d,display:"",viewArea:"",safeArea:"",drawOutside:"1") }
  let advanced = d.advanced
  d = try E.editPane(d,content:.music,source:"phoneMetadata",renderer:"receiver",role:"auxiliary")
  d = try E.editPane(d,content:.navigationMap,source:"phoneNavigationVideo",renderer:"phone",role:"instrument")
  check(d.panes?.items.count == 2); check(d.advanced == advanced)
  reject { try E.editPane(d,content:.music,source:"phoneMetadata",renderer:"phone",role:"auxiliary") }
  reject { try E.editPane(d,content:.music,source:"",renderer:"receiver",role:"auxiliary") }
  d = try E.editPane(d,content:.music,source:"phoneMetadata",renderer:"receiver",role:"primary")
  check(d.panes?.items.count == 2); check(d.panes?.items.first?.role == .primary)
  let suite = "r346.\(UUID())"; let defaults = UserDefaults(suiteName:suite)!; defer { defaults.removePersistentDomain(forName:suite) }
  let store = S.Store(defaults:defaults); check(store.save(d,mode:"local")); check(store.save(base,mode:"browser")); check(store.read("local") == .defined(d)); check(store.read("browser") == .defined(base))
  for content in [S.PaneItem.Content.music,.navigationMap] { d = try E.editPane(d,content:content,source:"",renderer:"",role:"") }
  check(d.panes == nil); check(d.advanced == advanced)
  for (field,_) in inputs { d = try E.editAdvanced(d,field:field,input:"") }
  check(d == base); check(store.read("local") != .defined(base))
  print("PASS \(n) assertions")
 }
}

import Foundation
@main struct Smoke {
 static func main() {
  typealias W = CarPlayGeometryWire
  typealias S = CarPlayGeometrySession
  typealias G = CarPlayDisplayGeometry
  var count = 0
  func check(_ b: @autoclosure () -> Bool) { precondition(b()); count += 1 }
  let full = G.Rect(x:0,y:0,width:1280,height:720)
  let safe = G.Rect(x:100,y:20,width:1080,height:680)
  let partial = G.Rect(x:100,y:0,width:1180,height:720)
  func snapshot(_ result:S.Store.Result, width:Int = 1280, observed:G.Geometry = .init()) -> S.Snapshot {
    .init(mode:"local",observed:observed,definition:result,rasterWidth:width,rasterHeight:720)
  }
  func decide(_ s:S.Snapshot?, dynamic:Bool = false) -> W.Decision { W.decide(s,width:1280,height:720,dynamic:dynamic) }
  check(decide(nil) == .unchanged)
  check(decide(snapshot(.absent)) == .unchanged)
  check(decide(snapshot(.invalid)) == .invalid)
  check(decide(snapshot(.defined(.init(layout:.localLeft,localPixels:50)))) == .unchanged)
  for flag in [true,false] {
    let p = G.Policy(display:full,viewArea:full,safeArea:safe,drawOutsideSafeArea:flag)
    let d = S.Definition(protocolPolicy:p)
    let s = snapshot(.defined(d))
    check(decide(s) == .safeArea(safe,drawOutside:flag))
    let fields = W.safeFields(decide(s))!
    check(fields.count == 5)
    check(fields["originXPixels"] as? Int == 100)
    check(fields["originYPixels"] as? Int == 20)
    check(fields["widthPixels"] as? Int == 1080)
    check(fields["heightPixels"] as? Int == 680)
    check(fields["drawUIOutsideSafeArea"] as? Bool == flag)
    check(decide(s,dynamic:true) == .dynamicConflict)
    check(decide(snapshot(.defined(d),width:1920)) == .requiresCoordinatedResize)
    check(W.safeFields(decide(s,dynamic:true)) == nil)
  }
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:partial,safeArea:safe))))) == .requiresCoordinatedResize)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:full,safeArea:.init(x:1000,y:0,width:500,height:720)))))) == .invalid)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:full))))) == .invalid)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:full,safeArea:safe))))) == .safeArea(safe,drawOutside:true))
  check(W.safeFields(.unchanged) == nil && W.safeFields(.invalid) == nil && W.safeFields(.requiresCoordinatedResize) == nil)
  print("PASS \(count) assertions")
 }
}

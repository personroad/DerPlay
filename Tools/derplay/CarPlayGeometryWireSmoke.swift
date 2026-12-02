import Foundation
@main struct Smoke {
 static func main() {
  typealias W = CarPlayGeometryWire
  typealias S = CarPlayGeometrySession
  typealias G = CarPlayDisplayGeometry
  var count = 0
  func check(_ b: @autoclosure () -> Bool) {
    if !b() { fatalError("assertion \(count + 1) failed") }
    count += 1
  }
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
    check(W.viewFields(decide(s)) == nil)
    check(decide(s,dynamic:true) == .dynamicConflict)
    check(decide(snapshot(.defined(d),width:1920)) == .requiresCoordinatedResize)
    check(W.safeFields(decide(s,dynamic:true)) == nil)
  }
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:partial,safeArea:safe))))) == .viewArea(partial,safeArea:safe,drawOutside:true))
  let partialFields = W.viewFields(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:partial,safeArea:safe))))))!
  check(partialFields["originXPixels"] as? Int == 100)
  check(partialFields["widthPixels"] as? Int == 1180)
  check((partialFields["safeArea"] as? [String: Any])?["originXPixels"] as? Int == 100)
  check((partialFields["safeArea"] as? [String: Any])?["widthPixels"] as? Int == 1080)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:full,safeArea:.init(x:1000,y:0,width:500,height:720)))))) == .invalid)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:full))))) == .unchanged)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init())))) == .unchanged)
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,viewArea:full,safeArea:safe))))) == .safeArea(safe,drawOutside:true))
  check(W.safeFields(.unchanged) == nil && W.safeFields(.invalid) == nil && W.safeFields(.requiresCoordinatedResize) == nil)
  check(W.viewFields(.unchanged) == nil && W.viewFields(.invalid) == nil && W.viewFields(.requiresCoordinatedResize) == nil)
  // R373/R390: startup path uses the encoded raster as display, may declare a
  // partial View Area, and safe-only policy never infers physical display pixels.
  let physical = G.Rect(x:0,y:0,width:2556,height:1179)
  let measured = G.Geometry(display:.init(region:physical,origin:.measured))
  let safeOnly = S.Definition(protocolPolicy:.init(safeArea:safe))
  for observed in [G.Geometry(), measured] {
    let s = snapshot(.defined(safeOnly), observed:observed)
    check(decide(s) == .safeArea(safe,drawOutside:true))
    check(s.observed == observed)
    check(decide(s,dynamic:true) == .dynamicConflict)
    check(decide(snapshot(.defined(safeOnly),width:1920,observed:observed)) == .requiresCoordinatedResize)
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:full,safeArea:safe))),observed:observed)) == .safeArea(safe,drawOutside:true))
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(viewArea:full,safeArea:safe))),observed:observed)) == .safeArea(safe,drawOutside:true))
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(viewArea:partial,safeArea:safe))),observed:observed)) == .viewArea(partial,safeArea:safe,drawOutside:true))
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(viewArea:partial))),observed:observed)) == .viewArea(partial,safeArea:partial,drawOutside:true))
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(safeArea:.init(x:1200,y:0,width:100,height:720)))),observed:observed)) == .invalid)
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(display:physical,safeArea:safe))),observed:observed)) == .requiresCoordinatedResize)
    check(decide(snapshot(.defined(.init(protocolPolicy:.init(drawOutsideSafeArea:false))),observed:observed)) == .invalid)
  }
  let negotiated = G.Geometry(display:.init(region:full,origin:.negotiated),viewArea:.init(region:partial,origin:.negotiated))
  check(decide(snapshot(.defined(safeOnly),observed:negotiated)) == .requiresCoordinatedResize)
  let negotiatedFull = G.Geometry(display:.init(region:full,origin:.negotiated),viewArea:.init(region:full,origin:.negotiated))
  check(decide(snapshot(.defined(safeOnly),observed:negotiatedFull)) == .safeArea(safe,drawOutside:true))
  let negotiatedMatchingPartial = G.Geometry(display:.init(region:full,origin:.negotiated),viewArea:.init(region:partial,origin:.negotiated))
  check(decide(snapshot(.defined(.init(protocolPolicy:.init(viewArea:partial,safeArea:safe))),observed:negotiatedMatchingPartial)) == .viewArea(partial,safeArea:safe,drawOutside:true))
  let invalidObserved = G.Geometry(viewArea:.init(region:full,origin:.measured))
  check(decide(snapshot(.defined(safeOnly),observed:invalidObserved)) == .invalid)
  // R378/R390: local full canvas follows the effective wire decision.
  func permits(_ measured:G.Rect?, _ decision:W.Decision, dynamic:Bool = false, width:Int = 1280) -> Bool {
    W.permitsLocalFullCanvas(measured:measured,width:width,height:720,decision:decision,dynamic:dynamic)
  }
  for fallback in [W.Decision.unchanged, .invalid, .requiresCoordinatedResize] {
    check(permits(safe,fallback))
    check(!permits(nil,fallback))
    check(!permits(safe,fallback,dynamic:true))
  }
  check(!permits(safe,.dynamicConflict,dynamic:true))
  check(permits(safe,.safeArea(safe,drawOutside:true)))
  check(!permits(safe,.safeArea(safe,drawOutside:false)))
  check(!permits(safe,.safeArea(full,drawOutside:true)))
  check(!permits(safe,.safeArea(partial,drawOutside:true)))
  check(permits(safe,.safeArea(.init(x:120,y:30,width:1040,height:650),drawOutside:true)))
  check(!permits(safe,.viewArea(partial,safeArea:safe,drawOutside:true)))
  check(!permits(nil,.safeArea(safe,drawOutside:true)))
  check(!permits(.init(x:-1,y:0,width:1280,height:720),.unchanged))
  check(!permits(.init(x:0,y:0,width:0,height:720),.unchanged))
  check(!permits(safe,.unchanged,width:1000))
  check(!permits(safe,.safeArea(.init(x:120,y:30,width:0,height:650),drawOutside:true)))
  check(permits(full,.unchanged))
  check(!permits(full,.safeArea(full,drawOutside:false)))
  check(!permits(safe,.safeArea(safe,drawOutside:true),dynamic:true))
  // Startup evidence strings remain machine-readable and now include View Area.
  let measuredEvidence = W.startupEvidence(measured: safe, width: 1280, height: 720, decision: .safeArea(safe, drawOutside: false), dynamic: false)
  check(measuredEvidence.contains("plannedViewXYWH=0,0,1280,720"))
  check(measuredEvidence.contains("plannedSafeXYWH=100,20,1080,680"))
  let partialEvidence = W.startupEvidence(measured: safe, width: 1280, height: 720, decision: .viewArea(partial, safeArea: safe, drawOutside: true), dynamic: false)
  check(partialEvidence.contains("plannedViewXYWH=100,0,1180,720"))
  check(partialEvidence.contains("policy=explicitViewArea"))
  print("PASS \(count) assertions")
 }
}

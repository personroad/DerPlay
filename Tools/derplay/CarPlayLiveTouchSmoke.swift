import Foundation
@main struct Smoke {
 static func main() {
  typealias S = CarPlayGeometrySession
  typealias P = S.PaneItem
  let display = S.G.Rect(x:0,y:0,width:1200,height:800)
  let region = S.G.Rect(x:100,y:50,width:800,height:600)
  let main = P(content:.carPlayMain,source:.phoneMainVideo,renderer:.phone,role:.primary,region:region,layer:.init(z:0,touch:.receive))
  func plan(_ touch:P.Layer.Touch) -> S.LayerPlan {
   let b = P(content:.batteryBMS,source:.vehicle,renderer:.receiver,role:.overlay,region:.init(x:600,y:100,width:400,height:400),layer:.init(z:1,touch:touch))
   return S.LayerPlan.make(display:display,panes:.init(items:[main,b]))!
  }
  var n = 0
  func check(_ b:Bool) { precondition(b,"assertion \(n+1)"); n += 1 }
  let m = S.LiveTouchMapping(plan:plan(.passthrough))!
  let videoSize = CGSize(width:1600,height:900)
  check(S.LiveTouchMapping(plan:plan(.block)) == nil)
  check(S.LiveTouchMapping(plan:plan(.receive)) == nil)
  let bounds = CGRect(x:5,y:7,width:400,height:300)
  check(m.pixel(point:CGPoint(x:405,y:307),videoSize:videoSize,bounds:bounds,clamp:false) == nil)
  check(m.pixel(point:CGPoint(x:4,y:7),videoSize:videoSize,bounds:bounds,clamp:false) == nil)
  check(m.pixel(point:CGPoint(x:CGFloat.nan,y:7),videoSize:videoSize,bounds:bounds,clamp:true) == nil)
  check(m.pixel(point:.zero,videoSize:videoSize,bounds:.zero,clamp:true) == nil)
  let edge = m.pixel(point:CGPoint(x:10000,y:-10000),videoSize:videoSize,bounds:bounds,clamp:true)!
  check(edge.0 == 899 && edge.1 == 50)
  // The compositor accepts additional read-only cards; touch must use that same plan.
  func extended(_ content:P.Content, _ region:S.G.Rect, _ touch:P.Layer.Touch) -> S.LayerPlan {
   let b = P(content:.batteryBMS,source:.vehicle,renderer:.receiver,role:.overlay,region:.init(x:600,y:100,width:400,height:400),layer:.init(z:1,touch:.passthrough))
   let card = P(content:content,source:.phoneMetadata,renderer:.receiver,role:.auxiliary,region:region,layer:.init(z:2,touch:touch))
   return S.LayerPlan.make(display:display,panes:.init(items:[main,b,card]))!
  }
  let outside = S.G.Rect(x:900,y:50,width:300,height:600)
  for content in [P.Content.music,.phone,.navigationGuidance] {
   let p = extended(content,outside,.passthrough)
   let mapping = S.LiveTouchMapping(plan:p)
   check(mapping?.plan == p)
   check(mapping?.main == region)
   let q = mapping!.pixel(point:CGPoint(x:205,y:157),videoSize:videoSize,bounds:bounds,clamp:false)!
   var r = S.TouchRouter(plan:mapping!.plan)
   check(r.begin(id:7,x:q.0,y:q.1)?.content == .carPlayMain)
   check(r.cancel(id:7)?.phase == .cancelled)
   check(S.LiveTouchMapping(plan:extended(content,region,.passthrough)) == nil)
   check(S.LiveTouchMapping(plan:extended(content,outside,.block)) == nil)
  }
  var router = S.TouchRouter(plan:m.plan)
  for x in 0..<40 { for y in 0..<30 {
   let p = CGPoint(x:5+x*10,y:7+y*10)
   let q = m.pixel(point:p,videoSize:videoSize,bounds:bounds,clamp:false)!
   // Both live-pane and ordinary touch paths use the same aspect-fit image rectangle.
   let normalized = FullscreenSafeAreaGeometry.normalizedTouch(p,videoSize:videoSize,in:bounds)!
   let expectedX = 100 + min(799,Int(normalized.x * 800))
   let expectedY = 50 + min(599,Int(normalized.y * 600))
   check(q.0 == expectedX && q.1 == expectedY)
   let e = router.begin(id:1,x:q.0,y:q.1)!
   check(e.content == .carPlayMain && e.x == q.0-100 && e.y == q.1-50)
   let moved = router.move(id:1,x:edge.0,y:edge.1)!
   check(moved.x == 799 && moved.y == 0)
   check(router.cancel(id:1)?.phase == .cancelled)
  }}
  check(router.activeCount == 0)
  let v = FullscreenSafeAreaGeometry.normalizedTouch(CGPoint(x:205,y:157),videoSize:videoSize,in:bounds)!
  check(v.x == 0.5 && v.y == 0.5)
  let topBar = m.pixel(point:CGPoint(x:205,y:10),videoSize:videoSize,bounds:bounds,clamp:false)!
  check(topBar.0 == 500 && topBar.1 == 50)
  let bottomBar = m.pixel(point:CGPoint(x:205,y:300),videoSize:videoSize,bounds:bounds,clamp:false)!
  check(bottomBar.0 == 500 && bottomBar.1 == 649)
  let imageTop = m.pixel(point:CGPoint(x:205,y:44.5),videoSize:videoSize,bounds:bounds,clamp:false)!
  check(imageTop.0 == 500 && imageTop.1 == 50)
  print("PASS \(n) assertions")
 }
}

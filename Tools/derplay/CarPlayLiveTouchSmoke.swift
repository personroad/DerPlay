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
  check(S.LiveTouchMapping(plan:plan(.block)) == nil)
  check(S.LiveTouchMapping(plan:plan(.receive)) == nil)
  let bounds = CGRect(x:5,y:7,width:400,height:300)
  check(m.pixel(point:CGPoint(x:405,y:307),bounds:bounds,clamp:false) == nil)
  check(m.pixel(point:CGPoint(x:4,y:7),bounds:bounds,clamp:false) == nil)
  check(m.pixel(point:CGPoint(x:CGFloat.nan,y:7),bounds:bounds,clamp:true) == nil)
  check(m.pixel(point:.zero,bounds:.zero,clamp:true) == nil)
  let edge = m.pixel(point:CGPoint(x:10000,y:-10000),bounds:bounds,clamp:true)!
  check(edge.0 == 899 && edge.1 == 50)
  var router = S.TouchRouter(plan:m.plan)
  for x in 0..<40 { for y in 0..<30 {
   let p = CGPoint(x:5+x*10,y:7+y*10)
   let q = m.pixel(point:p,bounds:bounds,clamp:false)!
   // Floating point multiplication may land just below an integer boundary.
   check(abs(q.0-(100+x*20)) <= 1 && abs(q.1-(50+y*20)) <= 1)
   let e = router.begin(id:1,x:q.0,y:q.1)!
   check(e.content == .carPlayMain && e.x == q.0-100 && e.y == q.1-50)
   let moved = router.move(id:1,x:edge.0,y:edge.1)!
   check(moved.x == 799 && moved.y == 0)
   check(router.cancel(id:1)?.phase == .cancelled)
  }}
  check(router.activeCount == 0)
  let v = FullscreenSafeAreaGeometry.normalizedTouch(CGPoint(x:205,y:157),videoSize:CGSize(width:1600,height:900),in:bounds)!
  check(v.x == 0.5 && v.y == 0.5)
  print("PASS \(n) assertions")
 }
}

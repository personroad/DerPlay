import Foundation
@main struct Smoke {
 static func main() {
  typealias S = CarPlayGeometrySession
  typealias R = S.TouchRouter
  typealias P = S.PaneItem
  var n = 0
  func check(_ b: Bool) { precondition(b, "assertion \(n+1)"); n += 1 }
  let display = S.G.Rect(x:0,y:0,width:100,height:100)
  let main = P(content:.carPlayMain,source:.phoneMainVideo,renderer:.phone,role:.primary,region:display,layer:.init(z:0,touch:.receive))
  func plan(_ touch: P.Layer.Touch) -> S.LayerPlan {
   let music = P(content:.music,source:.phoneMetadata,renderer:.receiver,role:.overlay,region:.init(x:20,y:20,width:40,height:40),layer:.init(z:1,touch:touch))
   return S.LayerPlan.make(display:display,panes:.init(items:[main,music]))!
  }
  func event(_ id:Int,_ content:P.Content,_ phase:R.Phase,_ x:Int,_ y:Int) -> R.Event { .init(id:id,content:content,phase:phase,x:x,y:y) }
  var r = R(plan:plan(.receive))
  check(r.begin(id:1,x:30,y:40) == event(1,.music,.began,10,20))
  check(r.begin(id:2,x:0,y:0) == event(2,.carPlayMain,.began,0,0))
  check(r.begin(id:1,x:0,y:0) == nil)
  check(r.move(id:1,x:99,y:0) == event(1,.music,.moved,39,0))
  check(r.move(id:2,x:30,y:30) == event(2,.carPlayMain,.moved,30,30))
  check(r.end(id:1,x:Int.min,y:Int.max) == event(1,.music,.ended,0,39))
  check(r.move(id:1,x:0,y:0) == nil)
  check(r.end(id:1,x:0,y:0) == nil)
  check(r.cancel(id:2) == event(2,.carPlayMain,.cancelled,30,30))
  check(r.activeCount == 0)
  check(r.replacePlan(plan(.block)).isEmpty)
  check(r.begin(id:3,x:30,y:30) == nil)
  check(r.move(id:3,x:0,y:0) == nil)
  check(r.begin(id:3,x:0,y:0) == nil)
  check(r.end(id:3,x:0,y:0) == nil)
  check(r.activeCount == 0)
  check(r.begin(id:3,x:0,y:0) == event(3,.carPlayMain,.began,0,0))
  check(r.begin(id:4,x:-1,y:0) == nil)
  check(r.move(id:4,x:1,y:1) == nil)
  check(r.replacePlan(plan(.passthrough)) == [event(3,.carPlayMain,.cancelled,0,0)])
  check(r.activeCount == 0)
  check(r.begin(id:4,x:30,y:30) == event(4,.carPlayMain,.began,30,30))
  check(r.begin(id:2,x:99,y:99) == event(2,.carPlayMain,.began,99,99))
  check(r.replacePlan(plan(.passthrough)) == [event(2,.carPlayMain,.cancelled,99,99),event(4,.carPlayMain,.cancelled,30,30)])
  check(r.replacePlan(nil).isEmpty)
  check(r.begin(id:9,x:0,y:0) == nil)
  check(r.cancelAll().isEmpty && r.activeCount == 0)
  _ = r.replacePlan(plan(.receive))
  for i in 0..<32 { check(r.begin(id:i,x:20,y:20) == event(i,.music,.began,0,0)) }
  check(r.begin(id:32,x:0,y:0) == nil && r.activeCount == 32)
  check(r.move(id:32,x:0,y:0) == nil)
  check(r.cancelAll().map(\.id) == Array(0..<32))
  check(r.activeCount == 0)
  for x in -1...100 { for y in -1...100 {
   let hit = plan(.receive).hit(x:x,y:y)
   let start = r.begin(id:0,x:x,y:y)
   if case let .target(c,lx,ly) = hit { check(start == event(0,c,.began,lx,ly)); check(r.cancel(id:0) == event(0,c,.cancelled,lx,ly)) }
   else { check(start == nil); check(r.cancel(id:0) == nil) }
  }}
  check(r.activeCount == 0)
  print("PASS \(n) assertions")
 }
}

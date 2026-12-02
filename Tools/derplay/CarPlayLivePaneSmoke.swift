import Foundation
@main struct Smoke {
 static func main() {
  typealias S = CarPlayGeometrySession
  typealias R = CarPlayDisplayGeometry.Rect
  let display = R(x:0,y:0,width:1200,height:600)
  let main = R(x:0,y:0,width:900,height:600)
  let battery = R(x:900,y:0,width:300,height:600)
  var n = 0
  func check(_ b: Bool) { precondition(b,"assertion \(n+1)"); n += 1 }
  func item(_ content:S.PaneItem.Content,_ region:R,_ z:Int,_ touch:S.PaneItem.Layer.Touch) -> S.PaneItem {
   .init(content:content,source:content == .carPlayMain ? .phoneMainVideo : content == .batteryBMS ? .vehicle : .phoneMetadata,renderer:content == .carPlayMain ? .phone : .receiver,role:.auxiliary,region:region,layer:.init(z:z,touch:touch))
  }
  func plan(_ items:[S.PaneItem], actual:R = display) -> S.LivePanePlan? {
   S.LayerPlan.make(display:display,panes:.init(items:items)).flatMap { S.LivePanePlan.make($0,actualDisplay:actual) }
  }
  let m = item(.carPlayMain,main,0,.receive), b = item(.batteryBMS,battery,1,.passthrough)
  check(plan([m,b]) == .init(main:main,battery:battery))
  check(plan([b,m]) == plan([m,b]))
  check(plan([m]) == nil); check(plan([b]) == nil); check(plan([]) == nil)
  check(plan([m,b],actual:.init(x:0,y:0,width:1199,height:600)) == nil)
  check(plan([m,b,item(.music,battery,2,.passthrough)]) == nil)
  check(plan([m,item(.music,battery,1,.passthrough)]) == nil)
  for mt in [S.PaneItem.Layer.Touch.receive,.passthrough,.block] {
   for bt in [S.PaneItem.Layer.Touch.receive,.passthrough,.block] {
    for z in [-1,0,1] {
     check((plan([item(.carPlayMain,main,0,mt),item(.batteryBMS,battery,z,bt)]) != nil) == (mt == .receive && bt == .passthrough && z == 1))
    }
   }
  }
  check(plan([m,item(.batteryBMS,main,1,.passthrough)]) != nil)
  check(plan([m,item(.batteryBMS,.init(x:1199,y:0,width:2,height:600),1,.passthrough)]) == nil)
  var missing = b; missing.layer = nil; check(plan([m,missing]) == nil)
  func extended(_ items:[S.PaneItem]) -> S.LivePanePlan? {
   S.LayerPlan.make(display:display,panes:.init(items:items)).flatMap { S.liveCardSurfacePlan($0,actualDisplay:display) }
  }
  check(extended([m,b]) == plan([m,b]))
  check(extended([m,b,item(.music,battery,2,.passthrough)]) == plan([m,b]))
  check(extended([m,b,item(.music,main,2,.passthrough)]) == nil)
  check(extended([m,b,item(.phone,battery,2,.block)]) == nil)
  check(extended([m,b,item(.music,battery,-1,.passthrough)]) == nil)
  check(extended([m,b,item(.music,battery,2,.passthrough),item(.phone,battery,3,.passthrough)]) != nil)
  print("PASS \(n) assertions")
 }
}

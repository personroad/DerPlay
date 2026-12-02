import Foundation
@main struct Smoke {
 static func main() throws {
  typealias E = CarPlayPaneLayoutEditor
  typealias R = E.Rect
  let d = R(x:0,y:0,width:1280,height:720)
  let r = R(x:100,y:100,width:300,height:200)
  var n = 0
  func check(_ value: Bool) { precondition(value); n += 1 }
  check(E.scale(display:d,width:640,height:360) == 0.5)
  check(E.scale(display:d,width:640,height:1000) == 0.5)
  check(E.scale(display:d,width:1000,height:360) == 0.5)
  for v in [0.0,-1,.infinity,.nan] { check(E.scale(display:d,width:v,height:360) == nil); check(E.scale(display:d,width:640,height:v) == nil) }
  check(E.adjusted(r,in:d,dx:20,dy:30,operation:.move) == R(x:120,y:130,width:300,height:200))
  check(E.adjusted(r,in:d,dx:20,dy:30,operation:.resize) == R(x:100,y:100,width:320,height:230))
  check(E.adjusted(r,in:d,dx:-1e100,dy:-1e100,operation:.move) == R(x:0,y:0,width:300,height:200))
  check(E.adjusted(r,in:d,dx:1e100,dy:1e100,operation:.move) == R(x:980,y:520,width:300,height:200))
  check(E.adjusted(r,in:d,dx:-1e100,dy:-1e100,operation:.resize) == R(x:100,y:100,width:1,height:1))
  check(E.adjusted(r,in:d,dx:1e100,dy:1e100,operation:.resize) == R(x:100,y:100,width:1180,height:620))
  check(E.adjusted(r,in:d,dx:.nan,dy:0,operation:.move) == nil)
  check(E.adjusted(r,in:d,dx:0,dy:.infinity,operation:.resize) == nil)
  check(E.adjusted(R(x:1200,y:0,width:100,height:100),in:d,dx:0,dy:0,operation:.move) == nil)
  for x in stride(from:-1500,through:1500,by:75) { for y in stride(from:-800,through:800,by:80) {
    let a = E.adjusted(r,in:d,dx:Double(x),dy:Double(y),operation:.move)!
    let b = E.adjusted(r,in:d,dx:Double(x),dy:Double(y),operation:.resize)!
    check(d.contains(a) && a.width == r.width && a.height == r.height)
    check(d.contains(b) && b.x == r.x && b.y == r.y)
  }}
  var def = CarPlayGeometrySession.Definition()
  def = try CarPlayGeometryEditor.replaceLocal(def,display:"0,0,1280,720",layout:"full",localPixels:"0")
  def = try CarPlayGeometryEditor.editPane(def,content:.music,source:"phoneMetadata",renderer:"receiver",role:"auxiliary")
  def = try CarPlayGeometryEditor.editPane(def,content:.carPlayMain,source:"phoneMainVideo",renderer:"phone",role:"primary")
  let next = try CarPlayGeometryEditor.editPaneRegion(def,content:.music,input:CarPlayGeometryEditor.text(r))
  check(next.protocolPolicy == def.protocolPolicy && next.localPolicy == def.localPolicy)
  check(next.panes!.items[1] == def.panes!.items[1]); check(next.panes!.items[0].region == r)
  let cleared = try CarPlayGeometryEditor.editPaneRegion(next,content:.music,input:"")
  check(cleared == def)
  print("PASS \(n) assertions")
 }
}

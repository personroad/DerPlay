#!/usr/bin/env python3
"""Actual extracted geometry and touch state; no UIKit/physical-dash claims."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
def part(s,a,b):
 i=s.index(a);return s[i:s.index(b,i)]
ui=(r/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
geo=part(ui,'    private struct MotionGeometry {','    private var motionGeometry:').replace('private struct','struct',1)
transport=(r/'App/Protocols/EasyConn/EasyConnDiscoveryTransport.swift').read_text()
touch=part(transport,'struct EasyConnNormalizedTouch:','#if canImport(Network)')
core=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
canvas=part((core/'Video/VideoTypes.swift').read_text(),'public struct VideoCanvas:','\n}',)+'\n}\n'
dash=part((core/'Link/LinkTypes.swift').read_text(),'public struct DashTouch:','\n}')+'\n}\n'
fixture='import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'+geo+canvas+dash+touch+'''
let sizes: [(CGFloat, CGFloat)] = [(320,568),(393,852),(852,393),(1024,1366),(1366,1024)]
for (w,h) in sizes {
 let width = min(w - 32, CGFloat(376))
 let row = CGRect(x: (w - width) / 2, y: h - 200, width: width, height: 168)
 let start=CGRect(x:row.midX-75,y:row.maxY-70,width:150,height:56)
 let g=MotionGeometry(bounds:CGRect(x:0,y:0,width:w,height:h),height:row.minY-12,home:start,card:row,menuBottom:row.midY-8)
 precondition(g.cardFrame(at:0)==row)
 for i in 0...100 {let p=CGFloat(i)/100;let c=g.cardFrame(at:p),m=g.menuFrame(at:p)
  precondition(c.minX == row.minX && c.width == row.width)
  precondition(abs(c.maxY - row.maxY) < 0.00001)
  precondition(abs(m.maxY - g.menuBottom) < 0.00001)
  precondition(g.home == start && m.maxY <= start.minY)
 }
}
print("PASS: 505 model geometry states; fixed bottom/progress/primary slot")
for (w,h) in [(1080,2340),(1280,720),(2016,752),(720,1280),(800,480)] {
 let c=VideoCanvas(width:w,height:h,requestedWidth:1080,requestedHeight:2340)
 var t=EasyConnTouchState()
 func d(_ a:DashTouch.Action,_ x:Int,_ y:Int,_ id:Int=0)->DashTouch{.init(action:a,pointerId:id,x:x,y:y)}
 precondition(t.update(d(.down,w/2,64965),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.move,w/2,h/2),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.up,0,0),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.down,w/2,h/2),canvas:c,strictBounds:true)?.count==1)
 precondition(t.update(d(.down,0,0,1),canvas:c,strictBounds:true)?.count==2)
 precondition(t.update(d(.move,w,h/2),canvas:c,strictBounds:true)?.map{$0.id}==[1])
 precondition(t.update(d(.move,w/2,h/2),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.up,65535,65535,1),canvas:c,strictBounds:true)==[])
 precondition(t.update(d(.down,w-1,h-1),canvas:c,strictBounds:true)?.first?.y==1)
 t.reset();precondition(t.count==0 && t.update(d(.move,0,0),canvas:c,strictBounds:true)==nil)
 precondition(t.update(d(.down,w/2,64965),canvas:c)?.first?.y==1) // legacy untouched
}
precondition(Int(Int16(bitPattern:64965)) == -571)
print("PASS: five actual logged rasters, invalid down/move/up, multitouch, reset, dedicated historical mapping")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
assert 'button.frame = geometry.home' in ui and 'panel.frame = geometry.menuFrame(at: progress)' in ui
assert 'panelMaterial' not in ui[ui.index('final class ConnectionControlLayer:'):]
controller=(r/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
bridge=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
assert 'guard let canvas = rawGenericCanvas ? acknowledgedCanvas : canvas' in bridge
assert 'options.clampTouchesToCanvas = false' in bridge
assert 'if let profile = outputMode.motorcycleProfile, !genericEasyConn' in controller
assert 'let autoMatch = followsCarScreen && legacyGenericEasyConnRaster == nil' in controller
assert 'self.sharedRasterSettingChanged()' in controller
assert 'func retireLegacyGenericEasyConnRaster()' in controller
assert 'openHomeSettings(connectionOnly: false)' in controller
assert 'switchSettingsRoot(connectionOnly: connectionOnly, navigation: navigation)' in controller

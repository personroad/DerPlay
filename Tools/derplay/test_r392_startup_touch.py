"""Portable production boundary and serialized geometry tests; not peer acceptance."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
class StartupTouchTests(unittest.TestCase):
    def test_boundary_and_wire(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)
            controls=(ROOT/'App/CarPlayControls.swift').read_text()
            (p/'Controls.swift').write_text('import Foundation\nstruct TouchPoint:'+controls.split('struct TouchPoint:',1)[1])
            (p/'main.swift').write_text('''import Foundation
var boundary = StartupTouchBoundary()
func point(_ id: Int, _ x: Double, _ y: Double = 0.5) -> TouchPoint { .init(id:id,x:x,y:y) }
func filter(_ points: [TouchPoint]) -> [TouchPoint] { boundary.filter(points,width:1280,height:720,x:320,y:0,areaWidth:960,areaHeight:720) }
precondition(filter([point(1,0.1)]).isEmpty)
precondition(filter([point(1,0.5)]).isEmpty)
precondition(filter([]).isEmpty)
let a = point(1,0.5)
precondition(filter([a]) == [a])
var slots = TouchSlots(count:2)
precondition(slots.update(source:"local",points:[a]).first!.down)
let cross = filter([point(1,0.1)])
precondition(cross.isEmpty)
let released = slots.update(source:"local",points:cross)
precondition(released.count == 1 && !released[0].down && released[0].x == a.x)
precondition(filter([point(1,0.9)]).isEmpty)
precondition(filter([]).isEmpty)
precondition(filter([point(1,320.0/1279)]).count == 1)
precondition(filter([point(1,319.0/1279)]).isEmpty)
precondition(filter([point(2,.nan),point(3,1.1),point(4,0.9)]) == [point(4,0.9)])
var single = TouchSlots(count:1)
_ = single.update(source:"local",points:[a])
let swap = single.update(source:"local",points:[point(2,0.8)])
precondition(swap.count == 1 && !swap[0].down)
precondition(single.update(source:"local",points:[point(2,0.8)]).first!.down)
let safe:[String:Any] = ["originXPixels":320,"originYPixels":10,"widthPixels":950,"heightPixels":700]
var view:[String:Any] = ["originXPixels":320,"originYPixels":0,"widthPixels":960,"heightPixels":720]
view["safeArea"] = safe
let display:[String:Any] = ["widthPixels":1280,"heightPixels":720,"viewAreas":[view],"initialViewArea":0,"uuid":"private-test"]
let body = try PropertyListSerialization.data(fromPropertyList:["displays":[display]],format:.binary,options:0)
let evidence = CarPlayGeometryWire.declarationEvidence(body)
precondition(evidence == "displayXYWH=0,0,1280,720 areas=1 initial=0 viewXYWH=320,0,960,720 safeXYWH=320,10,950,700")
precondition(!evidence.contains("private-test"))
precondition(CarPlayGeometryWire.declarationEvidence(Data()) == "unavailable")
let raster = CarPlayGeometryWire.Rect(x:0,y:0,width:1704,height:786)
let measured = CarPlayGeometryWire.Rect(x:118,y:0,width:1468,height:746)
precondition(CarPlayGeometryWire.previewOperation(measured:measured,width:1704,height:786,decision:.unchanged,dynamic:false) == measured)
precondition(CarPlayGeometryWire.previewOperation(measured:nil,width:1704,height:786,decision:.unchanged,dynamic:false) == nil)
precondition(CarPlayGeometryWire.previewOperation(measured:raster,width:1704,height:786,decision:.unchanged,dynamic:false) == nil)
precondition(CarPlayGeometryWire.previewOperation(measured:measured,width:1704,height:786,decision:.unchanged,dynamic:true) == nil)
for view in [CarPlayGeometryWire.Rect(x:300,y:0,width:1404,height:786), .init(x:0,y:0,width:1404,height:786), .init(x:0,y:200,width:1704,height:586), .init(x:0,y:0,width:1704,height:586)] {
    let safe = CarPlayGeometryWire.Rect(x:view.x+10,y:view.y+10,width:view.width-20,height:view.height-20)
    precondition(CarPlayGeometryWire.previewOperation(measured:measured,width:1704,height:786,decision:.viewArea(view,safeArea:safe,drawOutside:true),dynamic:false) == safe)
    precondition(CarPlayGeometryWire.previewOperation(measured:nil,width:1704,height:786,decision:.safeArea(safe,drawOutside:true),dynamic:false) == safe)
    precondition(CarPlayGeometryWire.previewOperation(measured:nil,width:1704,height:786,decision:.viewArea(view,safeArea:raster,drawOutside:true),dynamic:false) == nil)
}
print("R392 boundary and serialized geometry plus R396 preview operation: passed")
''')
            files=['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryWire.swift']
            exe=p/'smoke'
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),str(p/'Controls.swift'),str(p/'main.swift'),'-o',str(exe)],check=True,timeout=90)
            subprocess.run([str(exe)],check=True,timeout=30)
    def test_wiring(self):
        s=(ROOT/'App/NativeReceiver.swift').read_text()
        self.assertIn('self.configureStartupTouchView(configuration)',s)
        self.assertIn('self.configureStartupTouchView(resolved)',s)
        self.assertIn('startupTouchBoundary = StartupTouchBoundary(); startupTouchView = nil',s)
        self.assertLess(s.index('self.startupTouchBoundary.filter'),s.index('self.touchSlots.update'))
        self.assertIn('CarPlayGeometryWire.declarationEvidence(body)',s)

    def test_preview_crop_integration(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        surface=(ROOT/'App/H264Surface.swift').read_text()
        self.assertIn('sessionPreviewOperation = usesLocalPhoneGeometry ? CarPlayGeometryWire.previewOperation(',s)
        self.assertIn('sessionPreviewOperation = nil',s)
        self.assertIn('relativeTolerance: 0.000001',s)
        self.assertIn('inlineVideoContainer.clipsToBounds = true',s)
        self.assertIn('appliedInlineCrop == crop',s)
        self.assertIn('multiplier: CGFloat(plan.width) / CGFloat(crop.width)',s)
        self.assertIn('multiplier: CGFloat(plan.height) / CGFloat(crop.height)',s)
        self.assertIn('multiplier: CGFloat(crop.x) / CGFloat(crop.width)',s)
        self.assertIn('multiplier: CGFloat(crop.y) / CGFloat(crop.height)',s)
        self.assertIn('videoSurface.setPreviewClip(false)',s.split('private func installFullscreenSurface',1)[1].split('private func ',1)[0])
        self.assertIn('parent.bounds.contains(touch.location(in: parent))',surface)
        self.assertIn('normalizedTouch(point, videoSize: presentationSize, in: bounds)',surface)

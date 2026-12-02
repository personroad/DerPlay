"""Shared wallpaper is opt-in; no claim of peer acceptance or UIKit runtime."""
import unittest, subprocess, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
class SharedWallpaperTests(unittest.TestCase):
    def test_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp)
            (p/'main.swift').write_text('''import Foundation
 typealias G = CarPlayDisplayGeometry
 typealias W = CarPlayGeometryWire
 typealias S = CarPlayGeometrySession
 let raster = G.Rect(x:0,y:0,width:1280,height:720)
 func snap(_ d:S.Definition, mode:String = "local") -> S.Snapshot { .init(mode:mode,observed:.init(),definition:.defined(d),rasterWidth:1280,rasterHeight:720) }
 func decide(_ s:S.Snapshot, dynamic:Bool = false) -> W.Decision { W.decide(s,width:1280,height:720,dynamic:dynamic) }
 func operation(_ s:S.Snapshot, dynamic:Bool = false) -> G.Rect? { W.sharedOperation(s,decision:decide(s,dynamic:dynamic),width:1280,height:720) }
 for layout in [G.Layout.localLeft,.localRight,.localTop,.localBottom] {
   let d = try CarPlayGeometryEditor.startupPreset(.init(),raster:raster,layout:layout,pixels:180,sharedWallpaper:true)
   let plan = G.Composition.plan(display:raster,layout:layout,localPixels:180)!
   precondition(d.protocolPolicy.display == raster && d.protocolPolicy.viewArea == raster)
   precondition(d.protocolPolicy.safeArea == plan.carPlay && d.sharedWallpaper == true)
   let s = snap(d)
   precondition(decide(s) == .safeArea(plan.carPlay,drawOutside:true))
   precondition(W.viewFields(decide(s)) == nil)
   precondition(operation(s) == plan.carPlay)
   precondition(operation(s,dynamic:true) == nil)
   precondition(operation(snap(d,mode:"browser")) == nil && decide(snap(d,mode:"browser")) == .invalid)
   var ordinary = d; ordinary.sharedWallpaper = nil
   precondition(operation(snap(ordinary)) == nil)
   let reset = try CarPlayGeometryEditor.startupPreset(d,raster:raster,layout:.full,pixels:0)
   precondition(reset.sharedWallpaper == nil && decide(snap(reset)) == .unchanged)
   let edited = try CarPlayGeometryEditor.replaceProtocol(d,display:"",viewArea:"",safeArea:"",drawOutside:"")
   precondition(edited.sharedWallpaper == nil)
   let old = try CarPlayGeometryEditor.startupPreset(d,raster:raster,layout:layout,pixels:180)
   precondition(old.sharedWallpaper == nil && operation(snap(old)) == nil)
   precondition(W.decide(s,width:1920,height:1080,dynamic:false) == .requiresCoordinatedResize)
 }
 let legacy = try JSONDecoder().decode(S.Definition.self,from:JSONEncoder().encode(S.Definition()))
 precondition(legacy.sharedWallpaper == nil)
 print("R393 shared wallpaper: 49 checks passed")
''')
            files=['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryWire.swift','App/CarPlayGeometryEditor.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_wiring(self):
        ui=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('if self.usesLocalPhoneGeometry {\n                        choices +=',ui)
        self.assertIn('sharedWallpaper: shared',ui)
        self.assertIn('let stripDecision = shared.map',ui)
        self.assertIn('return CarPlayGeometryWire.sharedOperation(snapshot',ui)
        self.assertIn('CarPlayGeometryWire.sharedOperation(configuration.officialGeometrySnapshot', (ROOT/'App/NativeReceiver.swift').read_text())

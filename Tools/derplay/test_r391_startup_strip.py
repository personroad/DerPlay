"""Startup presets and reserved strip projection; no peer/Apple SDK claim."""
import unittest, tempfile, subprocess
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
class StartupStripTests(unittest.TestCase):
    def test_geometry(self):
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp); (p/'main.swift').write_text('''import Foundation
 typealias G = CarPlayDisplayGeometry
 typealias W = CarPlayGeometryWire
 typealias S = CarPlayGeometrySession
 let raster = G.Rect(x:0,y:0,width:1280,height:720)
 let base = S.Definition(layout:.localRight,localPixels:120)
 for layout in [G.Layout.localLeft,.localRight,.localTop,.localBottom] {
   let d = try CarPlayGeometryEditor.startupPreset(base,raster:raster,layout:layout,pixels:180)
   precondition(d.layout == base.layout && d.localPixels == base.localPixels)
   let snap = S.Snapshot(mode:"local",observed:.init(),definition:.defined(d),rasterWidth:1280,rasterHeight:720)
   let decision = W.decide(snap,width:1280,height:720,dynamic:false)
   let plan = G.Composition.plan(display:raster,layout:layout,localPixels:180)!
   precondition(W.reservedStrip(decision,width:1280,height:720) == plan.local)
   precondition(W.reservedStrip(W.decide(snap,width:1280,height:720,dynamic:true),width:1280,height:720) == nil)
   precondition(W.reservedStrip(W.decide(snap,width:1920,height:1080,dynamic:false),width:1920,height:1080) == nil)
 }
 let reset = try CarPlayGeometryEditor.startupPreset(base,raster:raster,layout:.full,pixels:0)
 precondition(reset.protocolPolicy == .init() && reset.layout == base.layout)
 let left = G.Rect(x:0,y:0,width:320,height:720)
 let viewport = CGRect(x:0,y:0,width:800,height:360)
 precondition(W.reservedFrame(left,width:1280,height:720,viewport:viewport,safe:viewport) == CGRect(x:80,y:0,width:160,height:360))
 precondition(W.reservedFrame(left,width:1280,height:720,viewport:viewport,safe:CGRect(x:100,y:0,width:700,height:360)) == CGRect(x:100,y:0,width:140,height:360))
 precondition(W.reservedFrame(left,width:1280,height:720,viewport:viewport,safe:CGRect(x:220,y:0,width:580,height:360)) == nil)
 let inner = G.Rect(x:10,y:10,width:1000,height:600)
 precondition(W.reservedStrip(.viewArea(inner,safeArea:inner,drawOutside:true),width:1280,height:720) == nil)
 do { _ = try CarPlayGeometryEditor.startupPreset(base,raster:raster,layout:.localLeft,pixels:1000); fatalError("accepted narrow view") } catch {}
 print("R391 preset and strip assertions passed")
''')
            files=['App/ModeRegionGeometry.swift','App/CarPlayDisplayGeometry.swift','App/CarPlayGeometrySession.swift','App/CarPlayGeometryWire.swift','App/CarPlayGeometryEditor.swift']
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),str(p/'main.swift'),'-o',str(p/'smoke')],check=True,timeout=90)
            subprocess.run([str(p/'smoke')],check=True,timeout=30)
    def test_integration_source(self):
        s=(ROOT/'App/ReceiverViewController.swift').read_text()
        self.assertIn('let frames = partialStartup ? nil : livePaneFrames(in: container)',s)
        self.assertIn('antBMS.placeLiveCard(in: container, frame: reserved)',s)
        self.assertIn('CarPlayGeometryEditor.startupPreset(definition',s)
        self.assertIn('store.read(scope) == saved',s)

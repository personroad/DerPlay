#!/usr/bin/env python3
"""Exercise actual bridge report accessors in a portable Swift state fixture.
Not an Apple integration test; PXC end-to-end tests exercise the real wire separately.
"""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
b=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
accessors=b[b.index('    var mediaSize: ProjectionVideoFormat'):b.index('    var hasWrittenVideo: Bool')]
canvas_case=b[b.index('case .canvas(let value):'):b.index('case .mediaStarted:')]; assert 'acknowledgedCanvas = value' in canvas_case and 'touchState.reset()' in canvas_case
reconnect=b[b.index('if rawGenericCanvas, case .reconnecting = state {'):b.index('message = "[EasyConn 阶段]')]; assert 'acknowledgedCanvas = nil; requestedH264 = nil' in reconnect and 'touchState.reset()' in reconnect
prepare=b[b.index('    func prepare(canvas next:'):b.index('    private func resetMediaLocked')]
assert 'acknowledgedCanvas' not in prepare
fixture='''import Foundation
struct ProjectionCanvas { let width:Int; let height:Int }
struct ProjectionVideoFormat { let width:Int; let height:Int; let fps:Int; var canvas:ProjectionCanvas? { .init(width:width,height:height) } }
struct Bridge {
 let condition = NSCondition()
 var closed=false, rawGenericCanvas=true
 var canvas:VideoCanvas?
 var acknowledgedCanvas:VideoCanvas?
 var requestedH264:Bool?
 var nativeCanvasSelection: ((ProjectionVideoFormat)->ProjectionVideoFormat)?
'''+accessors+'''
}
var b=Bridge()
b.canvas = .defaultLandscape
precondition(b.negotiatedVideoFormat==nil && b.peerVideoReport==nil && b.explicitlyRequestedFPS==nil)
precondition(b.mediaSize.width==800 && b.mediaSize.fps==30)
b.canvas = VideoCanvas(width:1080,height:2340,requestedFps:24)
precondition(b.peerVideoReport==nil && b.negotiatedVideoFormat==nil)
b.acknowledgedCanvas=b.canvas
precondition(b.peerVideoReport?.width==1080 && b.peerVideoReport?.height==2340 && b.peerVideoReport?.fps==24 && b.explicitlyRequestedFPS==24)
b.canvas = VideoCanvas(width:2340,height:1080)
b.acknowledgedCanvas=b.canvas
precondition(b.peerVideoReport?.width==2340 && b.peerVideoReport?.fps==0 && b.explicitlyRequestedFPS==nil)
precondition(b.negotiatedVideoFormat?.fps==30)
b.acknowledgedCanvas=nil
precondition(b.peerVideoReport==nil && b.negotiatedVideoFormat==nil)
b.rawGenericCanvas=false
precondition(b.negotiatedVideoFormat?.width==2340 && b.negotiatedVideoFormat?.fps==30)
b.closed=true
precondition(b.peerVideoReport==nil && b.negotiatedVideoFormat==nil)
var selected=Bridge(); selected.nativeCanvasSelection={ $0 }
selected.acknowledgedCanvas=VideoCanvas(width:720,height:1560,requestedWidth:1080,requestedHeight:2340,requestedFps:25)
precondition(selected.negotiatedVideoFormat?.width==720 && selected.negotiatedVideoFormat?.height==1560)
precondition(selected.peerVideoReport?.width==1080 && selected.peerVideoReport?.height==2340 && selected.peerVideoReport?.fps==25)
print("PASS: selected RLY17 raster is separate from original peer report")
print("PASS: production accessors distinguish provisional, acknowledged, unknown FPS, retired and legacy geometry")
// Actual REQ16 parser: positive values stay evidence, zero/missing/negative are unknown.
for raw in [Int32.min, -1, 0, 1, 24, 25, 30, 53, 60, 61, Int32.max] {
 var writer=ByteWriter(); writer.u16le(1080); writer.u16le(2340); writer.i32le(raw); writer.i32le(2)
 let req=ConfigCaptureRequest(body:writer.data)
 precondition(req.wantFps==raw && req.canvas.requestedFps==(raw>0 ? Int(raw):nil))
 precondition(req.reply().body.count==9) // no FPS field in RLY17
 var observed=Bridge(); observed.canvas=req.canvas; observed.acknowledgedCanvas=req.canvas
 precondition(observed.explicitlyRequestedFPS==(raw>0 ? Int(raw):nil))
 precondition(observed.peerVideoReport?.fps==(raw>0 ? Int(raw):0))
 precondition(observed.negotiatedVideoFormat?.fps==(raw>0 ? min(60,Int(raw)):30))
}
let missing=ConfigCaptureRequest(body:Data([0x38,0x04,0x24,0x09]))
precondition(missing.canvas.requestedFps==nil && missing.description.contains("fps=missing"))
print("PASS: actual REQ16 parser 12 cases; RLY17 contains no FPS; positive evidence separated from compatibility format")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture)
 core=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
 subprocess.run(['swiftc',str(r/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/EasyConnGenericCanvas.swift'),str(core/'Video/VideoTypes.swift'),str(core/'Util/ByteIO.swift'),str(core/'Link/Transport.swift'),str(core/'Protocol/MediaMessage.swift'),str(core/'Protocol/ConfigCapture.swift'),str(p),'-o',str(Path(d)/'run')],check=True)
 subprocess.run([str(Path(d)/'run')],check=True)

# Production generic first-picture gate, with no network or Apple SDK assumptions.
gate=b[b.index('private struct EasyConnDirectTouchGate {'):b.index('/// Runs the OpenCfMoto')]
with tempfile.TemporaryDirectory() as d:
    p=Path(d); (p/'main.swift').write_text(gate+'''
private var gate = EasyConnDirectTouchGate()
precondition(!gate.allowsInput(started:true,hasFailure:false))
gate.didWrite(sequence:0,started:true,hasCanvas:true)
precondition(!gate.allowsInput(started:true,hasFailure:false))
gate.didWrite(sequence:1,started:true,hasCanvas:false)
precondition(!gate.allowsInput(started:true,hasFailure:false))
gate.didWrite(sequence:1,started:false,hasCanvas:true)
precondition(!gate.allowsInput(started:true,hasFailure:false))
gate.didWrite(sequence:1,started:true,hasCanvas:true)
precondition(gate.allowsInput(started:true,hasFailure:false))
precondition(!gate.allowsInput(started:false,hasFailure:false))
precondition(!gate.allowsInput(started:true,hasFailure:true))
gate.retire(nextSequence:8)
gate.didWrite(sequence:7,started:true,hasCanvas:true)
precondition(!gate.allowsInput(started:true,hasFailure:false))
gate.didWrite(sequence:8,started:true,hasCanvas:true)
precondition(gate.allowsInput(started:true,hasFailure:false))
print("PASS: generic HID pre-picture, old-canvas, failure and restart gate")
''')
    subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'gate')],check=True)
    subprocess.run([str(p/'gate')],check=True)
assert b.index('!directTouchGate.allowsInput(') < b.index('touchState.update(touch, canvas: canvas, strictBounds: rawGenericCanvas)')
assert 'if rawGenericCanvas { directTouchGate.retire(nextSequence: nextVideoSequence) }' in b
assert 'directTouchGate.retire(nextSequence: nextVideoSequence)' in canvas_case and 'directTouchGate.retire(nextSequence: nextVideoSequence)' in reconnect

# Run the actual generic mapping method against a portable viewport fixture.
out=(r/'App/Protocols/EasyConn/EasyConnVideoOutput.swift').read_text()
method=out[out.index('        private func handleOpenCfMotoTouches('):out.index('        private func updateEasyConnTouchSource(')]
# No dedicated profile inverse mapping is executed in this fixture.
fixture='''import Foundation
struct ProjectionCanvas { let width:Int; let height:Int }
struct VideoCanvas { let width:Int; let height:Int }
struct EasyConnNormalizedTouch { let id:Int; let x:Double; let y:Double }
struct TouchPoint: Equatable { let id:Int; let x:Double; let y:Double }
struct ProjectionTouchCapture {}
enum AutomotiveEasyConnAdapter {
 static func normalizedTouch(x:Int,y:Int,outputWidth:Int,outputHeight:Int,sourceWidth:Int,sourceHeight:Int)->(Double,Double)? { fatalError("generic must not use dedicated transform") }
}
final class Mapping {
 var onGenericNegotiation: (() -> Void)? = {}
 var lastEasyConnTouchGeometry: String?
 func onLog(_ s:String) {}
 var result:[TouchPoint]=[]
 lazy var onEasyConnTouches: (([TouchPoint],ProjectionTouchCapture)->Void)? = { [weak self] p,_ in self?.result=p }
 func check(_ contacts:[EasyConnNormalizedTouch],_ canvas:VideoCanvas,_ source:ProjectionCanvas?) {
  handleOpenCfMotoTouches(contacts,canvas:canvas,source:source,capture:ProjectionTouchCapture())
 }
'''+method+'''}
let m=Mapping()
let contacts=[EasyConnNormalizedTouch(id:1,x:0.123456789,y:0.987654321),.init(id:2,x:1,y:0),.init(id:3,x:-0.01,y:0.5),.init(id:4,x:Double.nan,y:0.5)]
for (w,h) in [(800,480),(480,800),(2016,752),(1072,2336)] {
 let canvas=VideoCanvas(width:w,height:h)
 m.check(contacts,canvas,ProjectionCanvas(width:w,height:h))
 precondition(m.result == [TouchPoint(id:1,x:0.123456789,y:0.987654321),TouchPoint(id:2,x:1,y:0)])
 m.check(contacts,canvas,ProjectionCanvas(width:h,height:w));precondition(m.result.isEmpty)
 m.check(contacts,canvas,nil);precondition(m.result.isEmpty)
}
print("PASS: generic landscape/portrait exact normalized input, mismatched or absent raster, invalid coordinates")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d); (p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'mapping')],check=True)
    subprocess.run([str(p/'mapping')],check=True)

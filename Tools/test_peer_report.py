#!/usr/bin/env python3
"""Exercise actual bridge report accessors in a portable Swift state fixture.
Not an Apple integration test; PXC end-to-end tests exercise the real wire separately.
"""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
b=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
accessors=b[b.index('    var mediaSize: ProjectionVideoFormat'):b.index('    var hasWrittenVideo: Bool')]
assert 'case .canvas(let value):\n            acknowledgedCanvas = value' in b
assert 'if rawGenericCanvas, case .reconnecting = state { acknowledgedCanvas = nil; requestedH264 = nil }' in b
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
print("PASS: production accessors distinguish provisional, acknowledged, unknown FPS, retired and legacy geometry")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture)
 core=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
 subprocess.run(['swiftc',str(core/'Video/VideoTypes.swift'),str(core/'Util/ByteIO.swift'),str(p),'-o',str(Path(d)/'run')],check=True)
 subprocess.run([str(Path(d)/'run')],check=True)

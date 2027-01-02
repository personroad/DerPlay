#!/usr/bin/env python3
"""Run actual CarLife geometry/input state and native CoreMedia on hosts with the SDK.
Linux tests source methods with explicit fixture observations, not Apple format parsing.
"""
from pathlib import Path
import subprocess, tempfile, sys
root=Path(__file__).resolve().parents[1]
s=(root/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
part=lambda a,b: s[s.index(a):s.index(b,s.index(a))]
touch=(root/'Modules/DerPlayCore/Sources/DerPlayCore/TouchSlots.swift').read_text().split('/// Keeps each finger')[0]
capture=(root/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift').read_text().split('struct ProjectionTouchCapture {')[1].split('/// Host input windows')[0]
fixture='''import Foundation
func CWL(_ text:String,_ args:[String]=[])->String{text}
'''+touch+'struct ProjectionTouchCapture {'+capture+part('struct CarLifeVideoGeometry {','// MARK: - Crypto')+'''
final class Input {
 var videoGeometry=CarLifeVideoGeometry(width:1920,height:1080)
 var touches=[TouchPoint](), snapshots=[[TouchPoint]]()
 lazy var onTouches: (([TouchPoint],ProjectionTouchCapture)->Void)? = { [weak self] points,_ in self?.snapshots.append(points) }
 func receive(_ x:Int64,_ y:Int64,raw:Bool=false,action:Int64=0) throws {
   if raw {
     let px=UInt16(x),py=UInt16(y)
     try touch(Data([0,0,UInt8(truncatingIfNeeded:action>>8),UInt8(truncatingIfNeeded:action),0,UInt8(px>>8),UInt8(truncatingIfNeeded:px),UInt8(py>>8),UInt8(truncatingIfNeeded:py)]),raw:true)
   } else { try touch(CarLifeProtoWriter().number(1,action).number(2,x).number(3,y).data,raw:false) }
 }
 func multi(_ action:Int, _ contacts:[(UInt8,UInt16,UInt16)]) throws {
   var bytes:[UInt8]=[0,0,UInt8(truncatingIfNeeded:action>>8),UInt8(truncatingIfNeeded:action)]
   for (id,x,y) in contacts { bytes += [id,UInt8(x>>8),UInt8(truncatingIfNeeded:x),UInt8(y>>8),UInt8(truncatingIfNeeded:y)] }
   try touch(Data(bytes),raw:true)
 }
 func announce() { let r=videoGeometry.replyRaster; if r != videoGeometry.announced { releaseTouches() };videoGeometry.didAnnounce(r) }
'''+part('    private func touch(_ payload:', '    /// Android key codes')+'''
}
let i=Input()
for raw in [false,true] {
 try i.receive(960,540,raw:raw);precondition(i.snapshots.last==[TouchPoint(id:0,x:0.5,y:0.5)])
}
i.videoGeometry.observe(CGSize(width:1080,height:2210))
try i.receive(960,540);precondition(i.snapshots.last==[TouchPoint(id:0,x:0.5,y:0.5)])
let count=i.snapshots.count;i.announce();precondition(i.snapshots.count==count+1 && i.snapshots.last==[])
for raw in [false,true] {
 try i.receive(540,1105,raw:raw);precondition(i.snapshots.last==[TouchPoint(id:0,x:0.5,y:0.5)])
}
for invalid in [CGSize(width:0,height:100),CGSize(width:CGFloat.nan,height:2),CGSize(width:1080.5,height:2210),CGSize(width:65536,height:100)] {
 i.videoGeometry.observe(invalid);precondition(i.videoGeometry.observed==nil && i.videoGeometry.announced.width==1080)
}
try i.receive(540,1105);precondition(i.snapshots.last==[TouchPoint(id:0,x:0.5,y:0.5)])
for raw in [false,true] {
 try i.receive(540,1105,raw:raw,action:1); precondition(i.snapshots.last==[])
 try i.receive(1081,1105,raw:raw); precondition(i.snapshots.last==[])
 try i.receive(540,1105,raw:raw,action:2); precondition(i.snapshots.last==[])
 try i.receive(540,1105,raw:raw); precondition(i.snapshots.last?.count==1)
 try i.receive(540,2211,raw:raw,action:2); precondition(i.snapshots.last==[])
 try i.receive(540,1105,raw:raw,action:2); precondition(i.snapshots.last==[])
 try i.receive(1080,2210,raw:raw); precondition(i.snapshots.last==[TouchPoint(id:0,x:1,y:1)])
 try i.receive(540,1105,raw:raw,action:3); precondition(i.snapshots.last==[])
}
try i.receive(-1,1105); precondition(i.snapshots.last==[])
try i.multi(0,[(0,540,1105)])
try i.multi(0x105,[(0,540,1105),(1,270,500)]); precondition(i.snapshots.last?.count==2)
try i.multi(2,[(0,540,1105),(1,1081,500)]); precondition(i.snapshots.last?.map(\\.id)==[0])
try i.multi(2,[(0,540,1105),(1,270,500)]); precondition(i.snapshots.last?.map(\\.id)==[0])
try i.multi(0x106,[(0,540,1105),(1,270,500)]); precondition(i.snapshots.last?.map(\\.id)==[0])
try i.multi(0x105,[(0,540,1105),(1,270,500)]); precondition(i.snapshots.last?.count==2)
try i.multi(0x106,[(0,540,1105),(1,270,500)]); precondition(i.snapshots.last?.map(\\.id)==[0])
try i.multi(1,[(0,540,1105)]); precondition(i.snapshots.last==[])
print("PASS: actual legacy/raw touch mapping, no late-observation remap, release on announcement, invalid metadata, out-of-raster and orphan MOVE rejection")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5',str(p),'-o',str(Path(d)/'test')],check=True)
 subprocess.run([str(Path(d)/'test')],check=True)

# Known parameter sets from libx264 bitstreams independently checked with ffprobe.
# On an Apple host, exercise the real shared native metadata reader; no decoder.
if sys.platform == 'darwin':
    samples = [(320, 240, [103, 100, 0, 12, 172, 217, 65, 65, 251, 1, 16, 0, 0, 3, 0, 16, 0, 0, 3, 0, 32, 241, 66, 153, 96], [104, 235, 227, 203, 34, 192]), (1080, 2210, [103, 100, 0, 50, 172, 217, 64, 68, 1, 23, 229, 136, 192, 68, 0, 0, 3, 0, 4, 0, 0, 3, 0, 8, 60, 96, 198, 88], [104, 235, 227, 203, 34, 192]), (2340, 1080, [103, 100, 0, 50, 172, 217, 64, 36, 192, 137, 231, 151, 1, 16, 0, 0, 3, 0, 16, 0, 0, 3, 0, 32, 241, 131, 25, 96], [104, 235, 227, 203, 34, 192])]
    native = 'import Foundation\nimport CoreMedia\n'
    for w,h,sps,pps in samples:
        native += f'let p{w}=VideoParameterSets(codec:.h264,sps:Data({sps}),pps:Data({pps}))\n'
        native += f'precondition(p{w}.h264PresentationDimensions()==CGSize(width:{w},height:{h}))\n'
    native += 'precondition(VideoParameterSets(codec:.h264).h264PresentationDimensions()==nil)\n'
    native += 'print("PASS: real CoreMedia parameter sets for landscape, portrait and cropped wide source")\n'
    with tempfile.TemporaryDirectory() as d:
        t=Path(d); (t/'main.swift').write_text(native)
        core=root/'Sources/DerPlayProtocolCore'
        subprocess.run(['swiftc','-swift-version','5',*[str(core/f'{n}.swift') for n in ('Binary','VideoCodec','AnnexB','Localization')],str(t/'main.swift'),'-o',str(t/'native')],check=True)
        subprocess.run([str(t/'native')],check=True)
else:
    print("SKIP: real CoreMedia SDK unavailable; portable state/input tests above are not native metadata validation")

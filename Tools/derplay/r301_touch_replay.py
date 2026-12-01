#!/usr/bin/env python3
"""Run actual CarLife touch method and protobuf decoder in a minimal Swift harness.
No Apple networking or receiver/HID transport is exercised.
"""
import pathlib, subprocess, tempfile, sys
root=pathlib.Path(__file__).resolve().parents[2]
source=pathlib.Path(sys.argv[1]) if len(sys.argv)>1 else root/'App/CarLifeOutput.swift'
s=source.read_text()
proto=s[s.index('struct CarLifeProto {'):s.index('struct CarLifeProtoWriter {')]
method=s[s.index('    private func touch(_ payload:'):s.index('    private func releaseTouches()')].replace('private func touch','func touch',1)
harness='''import Foundation
struct TouchPoint: Equatable { let id: Int; let x: Double; let y: Double }
enum CarLifeError: Error { case protocolViolation(String) }
func require(_ condition: Bool, _ code: String) throws { if !condition { throw CarLifeError.protocolViolation(code) } }
'''+proto+'''\nfinal class Harness {
let width=1000, height=500
var touches: [TouchPoint] = []
var events: [[TouchPoint]] = []
lazy var onTouches: (([TouchPoint])->Void)? = { [weak self] points in self?.events.append(points) }
'''+method+'''\n}
func raw(_ action:Int, _ contacts:[(Int,Int,Int)]) -> Data {
var bytes:[UInt8] = [UInt8((action >> 24)&255), UInt8((action >> 16)&255), UInt8((action >> 8)&255), UInt8(action&255)]
for (id,x,y) in contacts { bytes += [UInt8(id),UInt8(x>>8),UInt8(x&255),UInt8(y>>8),UInt8(y&255)] }
return Data(bytes)
}
var failures=0
func check(_ name:String,_ condition:Bool) { print("\\(condition ? "PASS" : "FAIL") \\(name)"); if !condition { failures += 1 } }
let a=Harness()
try a.touch(raw(0,[(0,100,100)]),raw:true)
a.events=[]
try a.touch(raw(6 | (1<<8),[(0,200,200),(1,300,300)]),raw:true)
check("unknown release never emits new finger", a.events.allSatisfy { $0.allSatisfy { $0.id == 0 } })
check("held finger remains and moves", a.touches == [TouchPoint(id:0,x:0.2,y:0.4)])
let b=Harness()
try b.touch(raw(5 | (1<<8),[(0,100,100),(1,200,200)]),raw:true)
b.events=[]
try b.touch(raw(6 | (1<<8),[(0,150,100),(1,300,250),(2,400,400)]),raw:true)
check("valid lift reports final position then releases", b.events.count == 2 && b.events[0].map(\\.id) == [0,1] && b.events[0][1] == TouchPoint(id:1,x:0.3,y:0.5) && b.events[1].map(\\.id) == [0])
let c=Harness()
try c.touch(raw(6,[(3,400,400)]),raw:true)
check("release without prior down remains empty", c.events.allSatisfy { $0.isEmpty } && c.touches.isEmpty)
let d=Harness()
try d.touch(raw(5 | (1<<8),[(0,100,100),(1,200,200)]),raw:true)
d.events=[]
try d.touch(raw(6 | (1<<8),[(0,150,100),(1,300,250)]),raw:true)
check("ordinary two finger release preserved",d.events.count == 2 && d.events[0].map(\\.id) == [0,1] && d.events[1].map(\\.id) == [0])
try d.touch(raw(1,[(0,200,100)]),raw:true)
check("final release clears all fingers",d.touches.isEmpty && d.events.last == [])
let e=Harness()
try e.touch(Data([8,0,16,100,24,100]),raw:false)
e.events=[]
// action=262 (pointer up index 1); x/y fields, secondary x/y fields
try e.touch(Data([8,134,2,16,110,24,110,32,120,40,120]),raw:false)
check("protobuf release never emits unknown finger",e.events.allSatisfy { $0.allSatisfy { $0.id == 0 } })
print("\\(7-failures)/7 PASS")
exit(failures == 0 ? 0 : 1)
'''
with tempfile.TemporaryDirectory() as tmp:
    path=pathlib.Path(tmp)/'main.swift'; path.write_text(harness)
    exe=pathlib.Path(tmp)/'replay'
    subprocess.run(['swiftc','-swift-version','5',str(path),'-o',str(exe)],check=True)
    sys.exit(subprocess.run([str(exe)]).returncode)

#!/usr/bin/env python3
"""Execute real fallback selection/consumption and stale-image retirement methods.
Integer image and encoder fixtures measure ownership, not VideoToolbox execution.
Optional --baseline exercises the parent source with the old signature for comparison.
"""
from pathlib import Path
import subprocess, tempfile, sys
root=Path(__file__).resolve().parents[1]
path='App/Protocols/EasyConn/EasyConnVideoOutput.swift'
baseline='--baseline' in sys.argv
s=subprocess.check_output(['git','show','64f3bb769934fd782554f374612f53c5b3a3c9ac:'+path],cwd=root,text=True) if baseline else (root/path).read_text()
def part(a,b):return s[s.index(a):s.index(b,s.index(a))]
methods=part('        private func nextEncodedFrame(', '        /// A complete, self-contained picture')+part('        private func nextImage()', '        private func decode(')+part('        private func discardStaleFrame()', '        /// OpenCfMoto reports')
if not baseline:
    assert s.index('if directNative {\n                    guard let conn = directConnection') < s.index('if resetDecoder {',s.index('let directRevision = directConnection?.directNativeRevision'))
    assert 'latestGenericRevision = genericRevision' in s
    assert 'guard let revision, conn.directNativeRevision == revision else { return nil }' in s
    assert 'genericRevision: directRevision)' in s
fixture=r'''import Foundation
typealias CVPixelBuffer=Int
struct CMTime {init(seconds:Double,preferredTimescale:Int){}}
struct H264EncodedFrame {let data:Data;let isKeyframe:Bool;let presentationTime:CMTime}
struct H264AnnexB {static func containsNAL(type:Int,in data:Data)->Bool {true}}
struct Relay {mutating func pop()->Data?{nil}}
enum Variant {case ufr150vvl, other}
struct Profile {var pxcVariant:Variant = .other;var usesEasyConnCore=true;var automotiveAdapter:Int?=nil;let label="fixture"}
final class Fixture {
    var profile=Profile(), testPattern=false
    var onGenericNegotiation:(()->Void)? = {}
    var genericPxcRelay:Relay?
    var latest:CVPixelBuffer?, latestDecodedAt:Double?, latestGenericRevision:Int?
    var automotiveFrameIsCurrent=true, pendingUFRFrames:[CVPixelBuffer]=[]
    var usesFreshVideoRecovery=false, automotiveSourceSize:Int?, automotiveDecodedGeneration:Int?
    var lastKeyframe=0.0, calls=0, fail=false
    func renderTestPattern(at:Double)->CVPixelBuffer?{1}
    func encode(_ image:CVPixelBuffer,at:Double,forceKeyframe:Bool)->H264EncodedFrame? {
        calls += 1
        if fail { return nil }
        return H264EncodedFrame(data:Data([UInt8(image)]),isKeyframe:forceKeyframe,presentationTime:CMTime(seconds:at,preferredTimescale:1000))
    }
    func releaseAutomotiveTouch(){}
    func onLog(_ s:String){}
    func fresh(_ image:Int,_ epoch:Int) {latest=image;latestDecodedAt=1;latestGenericRevision=epoch}
'''+methods+('''
    func pull(_ epoch:Int)->H264EncodedFrame? {nextEncodedFrame(at:2,forceKeyframe:false)}
''' if baseline else '''
    func pull(_ epoch:Int)->H264EncodedFrame? {nextEncodedFrame(at:2,forceKeyframe:false,genericRevision:epoch)}
''')+r'''
    func retire()->Bool {discardStaleFrame()}
}
let generic=Fixture();generic.fresh(1,7)
for _ in 0..<100 { _=generic.pull(7) }
print("generic repeated pulls=100 encoderCalls=\(generic.calls)")
'''
if baseline:
    fixture+='precondition(generic.calls == 100)\n'
else:
    fixture+=r'''
precondition(generic.calls==1 && generic.latest==nil && generic.latestDecodedAt==nil && generic.latestGenericRevision==nil)
generic.fresh(2,7);precondition(generic.pull(7)?.data==Data([2]));precondition(generic.calls==2)
generic.fresh(3,7);precondition(generic.pull(8)==nil && generic.calls==2 && generic.latest==nil)
generic.fresh(4,8);generic.fail=true;precondition(generic.pull(8)==nil && generic.calls==3);precondition(generic.pull(8)==nil && generic.calls==3)
generic.fresh(5,8);precondition(generic.retire());precondition(generic.latest==nil && generic.latestGenericRevision==nil)
print("PASS: fresh image, stale revision, failed encode, retirement")
'''
fixture+=r'''
let legacy=Fixture();legacy.onGenericNegotiation=nil;legacy.fresh(6,7)
for _ in 0..<100 {precondition(legacy.pull(7)?.data==Data([6]))}
precondition(legacy.calls==100 && legacy.latest==6)
let adapter=Fixture();adapter.profile.automotiveAdapter=1;adapter.fresh(8,7)
for _ in 0..<100 {precondition(adapter.pull(7)?.data==Data([8]))}
precondition(adapter.calls==100 && adapter.latest==8)
let test=Fixture();test.testPattern=true;for _ in 0..<10 {precondition(test.pull(1) != nil)}
precondition(test.calls==10)
let ufr=Fixture();ufr.onGenericNegotiation=nil;ufr.profile.pxcVariant = .ufr150vvl;ufr.pendingUFRFrames=[1,2,3]
for i in 1...3 {precondition(ufr.pull(1)?.data==Data([UInt8(i)]))};precondition(ufr.pull(1)==nil)
print("PASS: named compatibility 100/100, test pattern 10/10, UFR ordered 3/3")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d);(p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=60)
    subprocess.run([str(p/'test')],check=True,timeout=10)

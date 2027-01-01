#!/usr/bin/env python3
"""Execute the actual upper PXC no-frame branch with isolated test ports.
Also audit the unchanged lower reply/first-frame/connection ownership. This is
not an Apple build or a physical PXC session test; use LinkEndToEndTests on Apple.
"""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'App/Protocols/EasyConn/EasyConnVideoOutput.swift').read_text()
a=s.index('                    let coreOwnsGenericPulls = ')
b=s.index('                    let conn = PxcConnection',a)
startup=s[a:b]
a=s.index('                            guard let result else {',b)
b=s.index('                            guard try conn.submitH264(result.data',a)
branch=s[a:b]
assert 'if coreOwnsGenericPulls { continue }' in branch
assert branch.index('if coreOwnsGenericPulls { continue }') < branch.index('try conn.checkHealth()')
assert 'try conn.checkHealth()' in s[s.index('while active {',s.index('let usesPacedFrameReplies')):a]
assert 'openCfMotoRevision: revision' in s[b:b+500]
bridge=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
generic=bridge[bridge.index('if rawGenericCanvas {\n            options.reconnectOnMissingStreamingFrames'):bridge.index('if rawGenericCanvas, let select')]; assert 'options.reconnectOnMissingStreamingFrames = false' in generic and 'options.replyToEmptyVideoPull = true' in generic and 'options.clampTouchesToCanvas = false' in generic
core=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link'
handler=(core/'MediaChannelHandler.swift').read_text()
assert 'min(framePullTimeout, 0.2)' in handler
assert 'try await write(Data(repeating: 0, count: 4))\n                stats.recordEmptyPullReply()' in handler
assert 'replyToEmptyVideoPull: Bool = false' in handler
watchdog=(core/'LinkSession.swift').read_text()
assert 'if state == .awaitingMedia, mediaActive, let since = firstUnansweredPullAt' in watchdog
assert 'forceReconnect(reason: "no first frame")' in watchdog
assert 'if options.reconnectOnMissingStreamingFrames, state == .streaming,' in watchdog
fixture='''import Foundation
struct Profile {let usesEasyConnCore:Bool;let automaticBikeProfile:Bool}
struct H264EncodedFrame {let data:Data;let isKeyframe:Bool}
enum TailingError:Error {case timeout(String)}
final class Harness {
    static func encodeStartupPicture(width:Int,height:Int)->Data? {Data([1])}
    func policy(core:Bool, automatic:Bool, generic:Bool, testPattern:Bool)->(Bool,Bool) {
        let profile=Profile(usesEasyConnCore:core,automaticBikeProfile:automatic)
        let onGenericNegotiation: (()->Void)?=generic ? {} : nil
'''+startup+'''
        return (coreOwnsGenericPulls,startupPicture != nil)
    }
    struct Connection {
        let counters: Counters
        func checkHealth() throws {counters.health += 1}
        func sendEmptyFrame() throws {counters.empty += 1}
        func submitH264(_ data:Data,keyframe:Bool,openCfMotoRevision:Int?) throws -> Bool {counters.submit += 1;precondition(data==Data([7]) && keyframe && openCfMotoRevision==9);return true}
    }
    final class Counters {var health=0,empty=0,submit=0,recover=0,request=0}
    struct Queue {func sync<T>(execute:()->T)->T {execute()}}
    func run(coreOwnsGenericPulls:Bool, respondsToEveryPull:Bool, active:Bool, hasFrame:Bool=false) throws -> Counters {
        let c=Counters(),conn=Connection(counters:c),queue=Queue()
        let nativeRelay=false,testPattern=false,revision:Int?=9,reportedFirstWrite=false
        var first=true,retryAttempt=1;var disconnectedSince:Double?=1
        let result:H264EncodedFrame?=hasFrame ? H264EncodedFrame(data:Data([7]),isKeyframe:true):nil
        func requestKeyframe(){c.request += 1}
        enum State {case transmitting}
        func publishAutomotiveState(_ state:State){}
        func reportVideoSubmitted(){}
        func nextEncodedFrame(at:Double,forceKeyframe:Bool,genericRevision:Int?=nil)->H264EncodedFrame?{c.recover += 1;precondition(forceKeyframe);return H264EncodedFrame(data:Data([7]),isKeyframe:true)}
        for _ in 0..<1 {
'''+branch+'''
            _ = try conn.submitH264(result.data,keyframe:result.isKeyframe,openCfMotoRevision:revision)
        }
        _ = (first,retryAttempt,disconnectedSince)
        return c
    }
}
let h=Harness()
for core in [false,true] {for automatic in [false,true] {for generic in [false,true] {for test in [false,true] {
    let p=h.policy(core:core,automatic:automatic,generic:generic,testPattern:test)
    precondition(p.0 == (core && generic && !test))
    precondition(p.1 == (core && automatic && !test && !generic))
}}}}
for every in [false,true] {for active in [false,true] {
    let x=try h.run(coreOwnsGenericPulls:true,respondsToEveryPull:every,active:active)
    precondition(x.health==0 && x.recover==0 && x.empty==0 && x.submit==0 && x.request==0)
}}
let live=try h.run(coreOwnsGenericPulls:true,respondsToEveryPull:false,active:true,hasFrame:true)
precondition(live.submit==1 && live.recover==0)
let legacyPull=try h.run(coreOwnsGenericPulls:false,respondsToEveryPull:true,active:true)
precondition(legacyPull.empty==1 && legacyPull.recover==0)
let legacyRecovery=try h.run(coreOwnsGenericPulls:false,respondsToEveryPull:false,active:true)
precondition(legacyRecovery.health==1 && legacyRecovery.recover==1 && legacyRecovery.submit==1)
print("PASS: 16 startup scope combinations; actual upper nil-frame branch does not retry, submit, request keyframe or reply twice on generic core; real frame branch and original dedicated handling preserved")
'''
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp); (t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=60)
    subprocess.run([str(t/'test')],check=True,timeout=10)
print('PASS: existing lower NO_FRAME, first-frame watchdog and real connection health gates retained (source assertions)')

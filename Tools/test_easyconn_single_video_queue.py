#!/usr/bin/env python3
"""Execute production generic bridge admission, media retirement, FIFO and pull code.
Linux recording fixtures replace sockets/canvas events, not the tested policy.
The H.264 bitstream equivalence test remains test_generic_easyconn_h264_relay.py.
"""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
v=(r/'App/Protocols/EasyConn/EasyConnVideoOutput.swift').read_text()
p=(r/'App/Protocols/EasyConn/PxcConnection.swift').read_text()
def part(s,a,b):return s[s.index(a):s.index(b,s.index(a))]
body=part(s,'    private func resetMediaLocked()', '    func mediaStopped()')+part(s,'    @discardableResult\n    func sendH264(', '    func confirmedWiFiAudioChannels()')
assert 'if let directSubmit { return directSubmit(frame, keyframe) ? .queued : .waiting }' in v
assert v.index('if let directSubmit { return directSubmit(frame, keyframe) ? .queued : .waiting }') < v.index('let discardedBefore = buffer.discardedGroups')
worker=part(v,'                            if coreOwnsGenericPulls && queue.sync', '                            // A real media reset can occur')
assert 'waitForH264Request()' in worker and 'continue' in worker
assert 'nextEncodedFrame' not in worker and 'submitH264' not in worker and 'Thread.sleep' not in worker
assert 'hasWrittenDirectVideo' in worker
assert 'let directRevision = directConnection?.directNativeRevision' in v
assert v.index('let directRevision = directConnection?.directNativeRevision') < v.index('queue.async { [self] in',v.index('let directRevision = directConnection?.directNativeRevision'))
assert 'conn.directNativeRevision == revision' in v
assert 'now: arrivedAt,\n                            directSubmit:' in v
assert 'retireDirectReferences: { conn.retireDirectVideoReferences(revision: revision) }' in v
assert 'if admission.requestKeyframe { self.requestKeyframe() }' in v
assert 'if directNative {\n                            if keyframe && !directSubmissionAttempted && nativeRejection == nil' in v
assert 'return openCfMoto?.hasWrittenDirectVideo == true' in p
gate=part(s,'private struct EasyConnDirectTouchGate {','/// Runs the OpenCfMoto')
fixture='''import Foundation
'''+gate+'''
enum TailingError: Error {case protocolFailure(String)}
final class Fixture: @unchecked Sendable {
    let condition = NSCondition()
    var frames = FrameQueue(capacity: 6)
    let transportDiagnostics = ProjectionVideoDiagnostics()
    let outputPictures = OutputPictureTelemetry()
    var observedPictureFormat: OutputPictureSnapshot.Format?
    var inFlightPicture: (sequence: UInt64, format: OutputPictureSnapshot.Format)?
    var nextVideoSequence: UInt64 = 1, firstVideoSequence: UInt64 = 1
    var reportedVideoOverflows = 0
    struct QueuedAt { var sequence: UInt64 = 0; var time: TimeInterval = 0; var format: OutputPictureSnapshot.Format? = nil }
    var queueTimes = Array(repeating: QueuedAt(), count: 16)
    let startupPictureProvider: ((Int,Int)->Data?)? = nil
    var startupPicture: EncodedFrame? = nil
    var startupPictureDeadline: TimeInterval? = nil
    var servedLivePicture = false, servedStartupPicture = false, sent = 0
    var closed = false, failure: Error? = nil, mediaRevision = 0
    var started = true, directKeyframeRequested = false, directVideoWritten = false
    var directPullSequence: UInt64 = 0
    fileprivate var directTouchGate = EasyConnDirectTouchGate()
    var directRecoveryPull: UInt64?
    var acknowledgedCanvas: Int? = 1
    var requests: [UUID] = []
    let rawGenericCanvas: Bool
    init(_ generic: Bool = true) {rawGenericCanvas = generic}
    func log(_ s: String) {}
    func checkLocked() throws {if closed {throw TailingError.protocolFailure("closed")}}
'''+body+'''}
@main struct Test {
 static func main() async throws {
    let idr=Data([0,0,0,1,0x65,1]), p=Data([0,0,0,1,0x41,2])
    func big(_ size:Int,_ idr:Bool)->Data {var d=Data([0,0,0,1,idr ? 0x65 : 0x41]);d.append(Data(repeating:0x33,count:size-5));return d}
    let q=Fixture(), epoch=q.directNativeRevision!
    precondition(q.requestDirectKeyframeIfNeeded(revision:epoch))
    for _ in 0..<30 {
        precondition(!q.requestDirectKeyframeIfNeeded(revision:epoch))
        let result=q.offerDirectH264(p,keyframe:false,revision:epoch)
        precondition(!result.accepted && !result.requestKeyframe)
    }
    let none=await q.nextFrame(timeout:0.02);precondition(none==nil && q.requests.isEmpty)
    let delayed=Task {try? await Task.sleep(nanoseconds:30_000_000);return q.offerDirectH264(idr,keyframe:true,revision:epoch)}
    let first=await q.nextFrame(timeout:0.5), a=await delayed.value
    precondition(a.accepted && !a.requestKeyframe && first?.accessUnit==idr && q.frames.pendingCount==0)
    precondition(first?.wireBytes==Data([6,0,0,0])+idr)
    precondition(!q.hasWrittenDirectVideo)
    q.didWriteVideoFrame(sequence:first!.sequence,payloadBytes:idr.count,elapsed:0.001,succeeded:false)
    precondition(!q.hasWrittenDirectVideo)
    q.didWriteVideoFrame(sequence:first!.sequence,payloadBytes:idr.count,elapsed:0.001,succeeded:true)
    precondition(q.hasWrittenDirectVideo)
    for _ in 0..<6 {precondition(q.offerDirectH264(p,keyframe:false,revision:epoch).accepted)}
    precondition(q.frames.pendingCount==6)
    let full=q.offerDirectH264(p,keyframe:false,revision:epoch)
    precondition(!full.accepted && !full.requestKeyframe && q.frames.isGateClosed && q.frames.pendingCount==0)
    for _ in 0..<30 {let a=q.offerDirectH264(p,keyframe:false,revision:epoch);precondition(!a.accepted && !a.requestKeyframe)}
    precondition(q.offerDirectH264(idr,keyframe:true,revision:epoch).accepted)
    let recover=await q.nextFrame(timeout:0.05);precondition(recover?.accessUnit==idr)
    // Two 3 MiB frames fit, the third exceeds the old 8 MiB total bound.
    let i3=big(3*1024*1024,true), p3=big(3*1024*1024,false)
    precondition(q.offerDirectH264(i3,keyframe:true,revision:epoch).accepted)
    precondition(q.offerDirectH264(p3,keyframe:false,revision:epoch).accepted)
    let bytes=q.offerDirectH264(p3,keyframe:false,revision:epoch)
    precondition(!bytes.accepted && !bytes.requestKeyframe && q.frames.pendingCount==0)
    let huge=big(8*1024*1024+1,true)
    let oversized=q.offerDirectH264(huge,keyframe:true,revision:epoch)
    precondition(!oversized.accepted && !oversized.requestKeyframe && q.frames.pendingCount==0)
    precondition(q.offerDirectH264(idr,keyframe:true,revision:epoch).accepted)
    // Changed SPS/PPS retires buffered dependencies, not the connection.
    q.retireDirectVideoReferences(revision:epoch)
    precondition(q.directNativeRevision==epoch && q.frames.pendingCount==0 && q.frames.isGateClosed)
    let afterParameters=q.offerDirectH264(p,keyframe:false,revision:epoch)
    precondition(!afterParameters.accepted && !afterParameters.requestKeyframe)
    let parameterPull = await q.nextFrame(timeout:0.01)
    precondition(parameterPull == nil && q.requestDirectKeyframeIfNeeded(revision:epoch))
    precondition(q.offerDirectH264(idr,keyframe:true,revision:epoch).accepted)
    let before=await q.nextFrame(timeout:0.05);precondition(before?.accessUnit==idr)
    // Real 112/reset wakes old waiters, invalidates old tokens and first-write evidence.
    let resetting=Task {try? await Task.sleep(nanoseconds:30_000_000);q.resynchronize()}
    let old=await q.nextFrame(timeout:0.5);_=await resetting.value
    precondition(old==nil && q.requests.isEmpty && !q.hasWrittenDirectVideo)
    let newEpoch=q.directNativeRevision!;precondition(newEpoch != epoch)
    q.didWriteVideoFrame(sequence:before!.sequence,payloadBytes:idr.count,elapsed:0.001,succeeded:true)
    precondition(!q.hasWrittenDirectVideo)
    precondition(!q.directTouchGate.allowsInput(started:true,hasFailure:false))
    let stale=q.offerDirectH264(idr,keyframe:true,revision:epoch)
    precondition(!stale.accepted && !stale.requestKeyframe && q.frames.pendingCount==0)
    precondition(!q.requestDirectKeyframeIfNeeded(revision:epoch))
    precondition(q.requestDirectKeyframeIfNeeded(revision:newEpoch))
    precondition(q.offerDirectH264(idr,keyframe:true,revision:newEpoch).accepted)
    let latest=await q.nextFrame(timeout:0.05);precondition(latest?.accessUnit==idr)
    q.didWriteVideoFrame(sequence:latest!.sequence,payloadBytes:idr.count,elapsed:0.001,succeeded:true)
    precondition(q.hasWrittenDirectVideo)
    precondition(q.directTouchGate.allowsInput(started:true,hasFailure:false))
    q.started=false;precondition(q.directNativeRevision==nil && !q.hasWrittenDirectVideo)
    precondition(!q.offerDirectH264(idr,keyframe:true,revision:newEpoch).accepted)
    q.started=true;q.acknowledgedCanvas=nil;precondition(q.directNativeRevision==nil)
    precondition(!q.offerDirectH264(idr,keyframe:true,revision:newEpoch).accepted)
    q.acknowledgedCanvas=1;q.closed=true;precondition(q.directNativeRevision==nil)
    let dedicated=Fixture(false)
    precondition(dedicated.directNativeRevision==nil && !dedicated.offerDirectH264(idr,keyframe:true,revision:0).accepted)
    // Reproduce the real failure: IDR arrival clears the old pending flag, but no new
    // pull exists. Even hundreds of spontaneous IDRs/overflows must not start another request.
    let stalled=Fixture(), stallEpoch=stalled.directNativeRevision!
    precondition(stalled.requestDirectKeyframeIfNeeded(revision:stallEpoch))
    var repeated=0
    for _ in 0..<50 {
        precondition(stalled.offerDirectH264(idr,keyframe:true,revision:stallEpoch).accepted)
        for _ in 0..<6 {
            if stalled.offerDirectH264(p,keyframe:false,revision:stallEpoch).requestKeyframe { repeated += 1 }
        }
        precondition(stalled.frames.isGateClosed && stalled.frames.pendingCount==0)
    }
    precondition(repeated==0, "IDR arrival alone must not rearm recovery")
    let resumedPull = Task { await stalled.nextFrame(timeout:0.5) }
    let limit = ProcessInfo.processInfo.systemUptime + 0.4
    while stalled.condition.withLock({ stalled.requests.isEmpty }) {
        precondition(ProcessInfo.processInfo.systemUptime < limit)
        try? await Task.sleep(nanoseconds:1_000_000)
    }
    precondition(stalled.requestDirectKeyframeIfNeeded(revision:stallEpoch))
    precondition(!stalled.requestDirectKeyframeIfNeeded(revision:stallEpoch))
    precondition(stalled.offerDirectH264(idr,keyframe:true,revision:stallEpoch).accepted)
    let resumed=await resumedPull.value
    precondition(resumed?.accessUnit==idr && stalled.requests.isEmpty)
    print("PASS: 350 producer frames, zero consumer pulls, zero repeat recovery; next real pull resumes with IDR")
    // A prior successful pull must not license an overflow-triggered request after it ended.
    let intermittent=Fixture(), ie=intermittent.directNativeRevision!
    precondition(intermittent.requestDirectKeyframeIfNeeded(revision:ie))
    for _ in 0..<30 {
        precondition(intermittent.offerDirectH264(idr,keyframe:true,revision:ie).accepted)
        let delivered = await intermittent.nextFrame(timeout:0.05)
        precondition(delivered?.accessUnit == idr && !intermittent.frames.hasWaitingConsumer)
        for _ in 0..<7 {
            precondition(!intermittent.offerDirectH264(p,keyframe:false,revision:ie).requestKeyframe)
        }
        precondition(intermittent.frames.isGateClosed)
    }
    // New live demand is still allowed even if the worker has not consumed its notification.
    let waiting = Task { await intermittent.nextFrame(timeout:0.5) }
    let until = ProcessInfo.processInfo.systemUptime + 0.4
    while !intermittent.frames.hasWaitingConsumer {
        precondition(ProcessInfo.processInfo.systemUptime < until)
        try? await Task.sleep(nanoseconds:1_000_000)
    }
    precondition(intermittent.offerDirectH264(p,keyframe:false,revision:ie).requestKeyframe)
    precondition(!intermittent.offerDirectH264(p,keyframe:false,revision:ie).requestKeyframe)
    precondition(intermittent.offerDirectH264(idr,keyframe:true,revision:ie).accepted)
    let live = await waiting.value; precondition(live?.accessUnit == idr)
    print("PASS: 30 intermittent completed pulls do not authorize stale overflow recovery; actual waiting pull resumes")
    // Inject monotonic queue ages (no real sleep), retire an entire stale GOP.
    let aged=Fixture(), ageEpoch=aged.directNativeRevision!
    precondition(aged.offerDirectH264(idr,keyframe:true,revision:ageEpoch).accepted)
    precondition(aged.offerDirectH264(p,keyframe:false,revision:ageEpoch).accepted)
    aged.condition.withLock { aged.queueTimes[1].time = ProcessInfo.processInfo.systemUptime - 0.6 }
    let expired=await aged.nextFrame(timeout:0.05)
    precondition(expired==nil && aged.frames.pendingCount==0 && aged.frames.isGateClosed)
    precondition(!aged.offerDirectH264(p,keyframe:false,revision:ageEpoch).accepted)
    let next=Task { await aged.nextFrame(timeout:0.5) }
    let cutoff=ProcessInfo.processInfo.systemUptime+0.4
    while !aged.frames.hasWaitingConsumer {
        precondition(ProcessInfo.processInfo.systemUptime<cutoff);try? await Task.sleep(nanoseconds:1_000_000)
    }
    precondition(aged.requestDirectKeyframeIfNeeded(revision:ageEpoch))
    precondition(aged.offerDirectH264(idr,keyframe:true,revision:ageEpoch).accepted)
    let newPicture=await next.value;precondition(newPicture?.accessUnit==idr)
    print("PASS: generic old GOP retired before delivery, new pull resumes on IDR")
    // Legacy compatibility remains count-only and can still send via the old API.
    precondition(try dedicated.sendH264(i3,keyframe:true))
    precondition(try dedicated.sendH264(p3,keyframe:false))
    precondition(try dedicated.sendH264(p3,keyframe:false))
    precondition(dedicated.frames.pendingCount==3)
    print("PASS: actual direct FIFO 6 frames/8 MiB, empty pull, real IDR/GOP recovery, parameter changes, revision isolation, actual TCP write evidence, dedicated unchanged")
 }
}
'''
# Swift precondition autoclosure cannot throw; bind results before assertions.
fixture=fixture.replace('precondition(try dedicated.sendH264(i3,keyframe:true))','let d1=try dedicated.sendH264(i3,keyframe:true);precondition(d1)').replace('precondition(try dedicated.sendH264(p3,keyframe:false))','let d2=try dedicated.sendH264(p3,keyframe:false);precondition(d2)',1).replace('precondition(try dedicated.sendH264(p3,keyframe:false))','let d3=try dedicated.sendH264(p3,keyframe:false);precondition(d3)',1)
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp);(t/'main.swift').write_text(fixture)
    c=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(c/'Video/FrameQueue.swift'),str(c/'Video/VideoTypes.swift'),str(c/'Video/H264SPS.swift'),str(c/'Video/AnnexB.swift'),str(c/'Util/ByteIO.swift'),str(r/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)

# Build279: execute the actual generic fallback consumption path, including
# revision retirement and unchanged named compatibility behavior.
import sys
subprocess.run([sys.executable, str(r/'Tools/test_generic_easyconn_fresh_picture.py')],check=True)

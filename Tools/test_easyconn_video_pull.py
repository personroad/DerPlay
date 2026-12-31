#!/usr/bin/env python3
"""Run the actual generic bridge pull and admission functions with the actual FrameQueue.
Synthetic access units exercise ownership and delivery only, not a video decoder.
"""
import pathlib, subprocess, tempfile
r=pathlib.Path(__file__).resolve().parents[1]
s=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
def part(a,b):return s[s.index(a):s.index(b,s.index(a))]
assert 'onNativePullNeedsFrame' not in s
body=part('    private func notePull()', '    func mediaStopped()')+part('    @discardableResult\n    func sendH264(', '    func didWriteVideoFrame')
fixture='''import Foundation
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
    var servedLivePicture = false, servedStartupPicture = false
    var closed = false, failure: Error? = nil, mediaRevision = 0
    var started = true, directKeyframeRequested = false, directVideoWritten = false
    var directPullSequence: UInt64 = 0
    var directRecoveryPull: UInt64?
    var acknowledgedCanvas: Int? = 1
    var requests: [UUID] = []
    let rawGenericCanvas: Bool
    init(_ generic: Bool = true) {rawGenericCanvas = generic}
    func log(_ s: String) {}
    func checkLocked() throws {if closed {throw TailingError.protocolFailure("closed")}}
    func retire() {condition.withLock {mediaRevision += 1;frames.close()}}
'''+body+'''}
@main struct Test {
 static func main() async throws {
    let idr = Data([0,0,0,1,0x65,1]), p = Data([0,0,0,1,0x41,2])
    let immediate = Fixture()
    let a = try immediate.sendH264(idr,keyframe:true); precondition(a)
    let first = await immediate.nextFrame(timeout:1); precondition(first?.accessUnit == idr)
    let delayed = Fixture()
    let arriving = Task {try await Task.sleep(nanoseconds:350_000_000); return try delayed.sendH264(idr,keyframe:true)}
    let second = await delayed.nextFrame(timeout:1); let sent = try await arriving.value
    precondition(sent && second?.accessUnit == idr && delayed.requests.isEmpty)
    // Repeated empty pulls must not create an IDR or leave request ownership behind.
    let empty = Fixture()
    for _ in 0..<3 {let missing = await empty.nextFrame(timeout:0.3); precondition(missing == nil && empty.requests.isEmpty)}
    let retired = Fixture()
    let retiring = Task {try? await Task.sleep(nanoseconds:30_000_000); retired.retire()}
    let old = await retired.nextFrame(timeout:1); _ = await retiring.value; precondition(old == nil)
    let q = Fixture(); let initial = try q.sendH264(idr,keyframe:true); precondition(initial)
    for _ in 0..<5 {let ok = try q.sendH264(p,keyframe:false); precondition(ok)}
    let overflow = try q.sendH264(p,keyframe:false); precondition(!overflow && q.frames.isGateClosed)
    let stale = try q.sendH264(idr,keyframe:true,revision:-1); precondition(!stale)
    let recovered = try q.sendH264(idr,keyframe:true); precondition(recovered && !q.frames.isGateClosed)
    let dedicated = Fixture(false); let d = await dedicated.nextFrame(timeout:0.03);precondition(d == nil)
    print("PASS: actual bridge pull, live bytes, no per-pull native request, deadline, revision retirement, GOP overflow and recovery")
    // Test-only visibility into actual timeout task ownership, not a mock timer.
    func waitForPending(_ queue: FrameQueue, _ count: Int = 1) async {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while queue.testWaiterCount != count && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        precondition(queue.testWaiterCount == count)
    }
    let fast = FrameQueue(capacity:6)
    for i in 1...40 {
        let request = Task { await fast.next(timeout:2, cancelResolvedTimeout:true) }
        await waitForPending(fast)
        let timer = fast.testFirstTimeout!
        fast.push(EncodedFrame(accessUnit:idr,isKeyframe:true,sequence:UInt64(i)))
        let reply = await request.value
        precondition(reply?.sequence == UInt64(i) && timer.isCancelled && fast.testWaiterCount == 0)
        await timer.value
    }
    let closed = FrameQueue(capacity:6)
    let req1 = Task { await closed.next(timeout:2,cancelResolvedTimeout:true) }
    await waitForPending(closed)
    let timer1 = closed.testFirstTimeout!
    let req2 = Task { await closed.next(timeout:2,cancelResolvedTimeout:true) }
    await waitForPending(closed,2)
    let timer2 = closed.testLastTimeout!
    closed.close()
    let c1 = await req1.value, c2 = await req2.value
    precondition(c1 == nil && c2 == nil && timer1.isCancelled && timer2.isCancelled)
    await timer1.value; await timer2.value
    closed.reopen()
    let fresh = Task { await closed.next(timeout:2,cancelResolvedTimeout:true) }
    await waitForPending(closed)
    closed.push(EncodedFrame(accessUnit:idr,isKeyframe:true))
    let f = await fresh.value; precondition(f?.accessUnit == idr)
    let timed = FrameQueue(capacity:6)
    let timeout = Task { await timed.next(timeout:0.1,cancelResolvedTimeout:true) }
    await waitForPending(timed)
    let timer3 = timed.testFirstTimeout!
    let missing = await timeout.value
    precondition(missing == nil && !timer3.isCancelled && timed.testWaiterCount == 0)
    await timer3.value
    timed.push(EncodedFrame(accessUnit:idr,isKeyframe:true))
    timed.push(EncodedFrame(accessUnit:p,isKeyframe:false))
    precondition(timed.pendingPayload.frames == 2 && timed.pendingPayload.bytes == idr.count+p.count)
    let ready = await timed.next(timeout:0.2,cancelResolvedTimeout:true)
    precondition(ready?.accessUnit == idr && timed.pendingPayload.bytes == p.count && timed.testWaiterCount == 0)
    let next = await timed.next(timeout:0.2,cancelResolvedTimeout:true)
    precondition(next?.accessUnit == p && timed.pendingPayload.frames == 0)
    // A frame arriving at the expiry boundary must be returned exactly once,
    // either to the original pull or the next one; no ordering is assumed.
    for i in 0..<20 {
        let race = FrameQueue(capacity:6)
        let pull = Task { await race.next(timeout:0.01,cancelResolvedTimeout:true) }
        try? await Task.sleep(nanoseconds: i % 2 == 0 ? 8_000_000 : 12_000_000)
        race.push(EncodedFrame(accessUnit:idr,isKeyframe:true,sequence:UInt64(i+1)))
        let received = await pull.value
        if let received {
            precondition(received.sequence == UInt64(i+1) && race.pendingCount == 0)
        } else {
            precondition(race.pendingCount == 1)
            let retained = await race.next(timeout:0.05,cancelResolvedTimeout:true)
            precondition(retained?.sequence == UInt64(i+1) && race.pendingCount == 0)
        }
        precondition(race.testWaiterCount == 0)
    }
    let legacy = FrameQueue(capacity:6)
    let legacyRequest = Task { await legacy.next(timeout:0.3) }
    await waitForPending(legacy)
    precondition(legacy.testFirstTimeout == nil)
    legacy.push(EncodedFrame(accessUnit:idr,isKeyframe:true))
    let legacyFrame = await legacyRequest.value; precondition(legacyFrame?.accessUnit == idr)
    print("PASS: actual 40 satisfied timeout tasks cancelled, close cancels both, reopen, genuine expiry, 20 deadline races, FIFO bytes, legacy unchanged")
    let telemetry = ProjectionVideoDiagnostics()
    telemetry.pullBacklog(1,now:100,genericQueuedFrames:0)
    telemetry.written(bytes:12,seconds:0.001,genericCompletionAt:100.010)
    telemetry.pullBacklog(1,now:100.040,genericQueuedFrames:2)
    telemetry.pullBacklog(1,now:100.100,genericQueuedFrames:0)
    telemetry.backlog(frames:2,bytes:12)
    let summary = telemetry.report(mode:"PXC",format:"H264",now:105)!
    precondition(summary.contains("handled114=3 queuedAt114=1") && summary.contains("handled114GapMaxMs=60.0") && summary.contains("writeToNext114MaxMs=30.0") && summary.contains("pendingBytesPeak=12"))
    telemetry.pullBacklog(1,now:105.1,genericQueuedFrames:0)
    let secondWindow = telemetry.report(mode:"PXC",format:"H264",now:110.1)!
    precondition(secondWindow.contains("handled114=1 queuedAt114=0") && !secondWindow.contains("writeToNext114MaxMs"))
    telemetry.reset()
    telemetry.pullBacklog(1,now:200,genericQueuedFrames:1)
    let resetSummary = telemetry.report(mode:"PXC",format:"H264",now:205)!
    precondition(resetSummary.contains("handled114=1 queuedAt114=1") && !resetSummary.contains("handled114GapMaxMs"))
    telemetry.reset()
    telemetry.pullBacklog(1,now:300)
    telemetry.written(bytes:6,seconds:0.001)
    let dedicatedSummary = telemetry.report(mode:"legacy",format:"H264",now:305)!
    precondition(!dedicatedSummary.contains("handled114="))
    print("PASS: actual generic pull counters, max gaps, queue bytes, window and reset semantics, dedicated telemetry unchanged")
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    t=pathlib.Path(tmp);(t/'main.swift').write_text(fixture)
    c=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
    # Same production source, append a read-only test extension in its own file
    # so the fixture can inspect Task.isCancelled and await actual task completion.
    queue_source = (c/'Video/FrameQueue.swift').read_text()
    (t/'FrameQueue.swift').write_text(queue_source + """
extension FrameQueue {
    var testWaiterCount: Int { lock.withLock { waiters.count } }
    var testFirstTimeout: Task<Void,Never>? { lock.withLock { waiters.first?.timeoutTask } }
    var testLastTimeout: Task<Void,Never>? { lock.withLock { waiters.last?.timeoutTask } }
}
""")
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(t/'FrameQueue.swift'),str(c/'Video/VideoTypes.swift'),str(c/'Video/H264SPS.swift'),str(c/'Video/AnnexB.swift'),str(c/'Util/ByteIO.swift'),str(r/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)

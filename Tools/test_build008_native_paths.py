#!/usr/bin/env python3
"""Run the actual generic bridge pull and admission functions with the actual FrameQueue.
Synthetic access units exercise ownership and delivery only, not a video decoder.
"""
import pathlib, subprocess, tempfile
r=pathlib.Path(__file__).resolve().parents[1]
s=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
def part(a,b):return s[s.index(a):s.index(b,s.index(a))]
body=part('    private func notePull()', '    func mediaStopped()')+part('    @discardableResult\n    func sendH264(', '    func didWriteVideoFrame')
fixture='''import Foundation
enum TailingError: Error {case protocolFailure(String)}
final class Fixture: @unchecked Sendable {
    let condition = NSCondition()
    var frames = FrameQueue(capacity: 6)
    let transportDiagnostics = ProjectionVideoDiagnostics()
    var nextVideoSequence: UInt64 = 1, firstVideoSequence: UInt64 = 1
    var reportedVideoOverflows = 0
    struct QueuedAt { var sequence: UInt64 = 0; var time: TimeInterval = 0 }
    var queueTimes = Array(repeating: QueuedAt(), count: 16)
    let startupPictureProvider: ((Int,Int)->Data?)? = nil
    var startupPicture: EncodedFrame? = nil
    var startupPictureDeadline: TimeInterval? = nil
    var servedLivePicture = false, servedStartupPicture = false
    var closed = false, failure: Error? = nil, mediaRevision = 0
    var requests: [UUID] = []
    let rawGenericCanvas: Bool
    var onNativePullNeedsFrame: (() -> Void)?
    var nativeRequests = 0
    init(_ generic: Bool = true) {rawGenericCanvas = generic}
    func log(_ s: String) {}
    func checkLocked() throws {if closed {throw TailingError.protocolFailure("closed")}}
    func retire() {condition.withLock {mediaRevision += 1;frames.close()}}
'''+body+'''}
@main struct Test {
 static func main() async throws {
    let idr = Data([0,0,0,1,0x65,1]), p = Data([0,0,0,1,0x41,2])
    let immediate = Fixture(); immediate.onNativePullNeedsFrame = {immediate.nativeRequests += 1}
    let a = try immediate.sendH264(idr,keyframe:true); precondition(a)
    let first = await immediate.nextFrame(timeout:1); precondition(first?.accessUnit == idr && immediate.nativeRequests == 0)
    let delayed = Fixture(); delayed.onNativePullNeedsFrame = {delayed.nativeRequests += 1; _ = try! delayed.sendH264(idr,keyframe:true)}
    let second = await delayed.nextFrame(timeout:1); precondition(second?.accessUnit == idr && delayed.nativeRequests == 1 && delayed.requests.isEmpty)
    let empty = Fixture(); empty.onNativePullNeedsFrame = {empty.nativeRequests += 1}
    let missing = await empty.nextFrame(timeout:0.6); precondition(missing == nil && empty.nativeRequests == 1 && empty.requests.isEmpty)
    let retired = Fixture(); retired.onNativePullNeedsFrame = {retired.nativeRequests += 1}
    let retiring = Task {try? await Task.sleep(nanoseconds:30_000_000); retired.retire()}
    let old = await retired.nextFrame(timeout:1); _ = await retiring.value; precondition(old == nil && retired.nativeRequests == 0)
    let q = Fixture(); let initial = try q.sendH264(idr,keyframe:true); precondition(initial)
    for _ in 0..<5 {let ok = try q.sendH264(p,keyframe:false); precondition(ok)}
    let overflow = try q.sendH264(p,keyframe:false); precondition(!overflow && q.frames.isGateClosed)
    let stale = try q.sendH264(idr,keyframe:true,revision:-1); precondition(!stale)
    let recovered = try q.sendH264(idr,keyframe:true); precondition(recovered && !q.frames.isGateClosed)
    let dedicated = Fixture(false); let d = await dedicated.nextFrame(timeout:0.03);precondition(d == nil && dedicated.nativeRequests == 0)
    print("PASS: actual bridge pull, live bytes, one native request, deadline, revision retirement, GOP overflow and recovery")
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    t=pathlib.Path(tmp);(t/'main.swift').write_text(fixture)
    c=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(c/'Video/FrameQueue.swift'),str(c/'Video/VideoTypes.swift'),str(c/'Util/ByteIO.swift'),str(r/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)

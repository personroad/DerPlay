#!/usr/bin/env python3
"""Execute real video ingress/worker/retirement with a recording receiver.
No Network.framework or real media decoding on this portable fixture.
"""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
s=(r/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
def part(a,b): return s[s.index(a):s.index(b,s.index(a))]
fields=part('    private let videoIngressLock','    private let readinessLock')
methods=part('    private struct QueuedVideo {','    private struct QueuedAudio {')
# All these are owner-queue boundaries, not the video pause message.
assert 'retireQueuedVideo()' in part('    private func accept(','    private func makeSession(')
ended=part('    private func ended(','    private func checkSession()')
assert ended.count('retireQueuedVideo()')==2
assert 'retireQueuedVideo()' in part('    private func checkSession()','    // MARK: Video')
assert 'retireQueuedVideo()' not in part('        case 98314:','        case 0x0001800B:')
fixture=r'''import Foundation
enum VideoCodec {case h264}
final class Session {var retirements=0;func retireVideoIngressBacklog(){retirements+=1}}
final class Host {
    let queue=DispatchQueue(label:"carlife.owner")
    let videoDiagnostics=ProjectionVideoDiagnostics()
    var session:Session?=Session(), recorded:[UInt8]=[]
    var onPicture: (() -> Void)?
'''+fields+methods+r'''
    func appendOnQueue(_ accessUnit:Data,codec:VideoCodec,receivedAt:DispatchTime,nalRanges:[Range<Int>]?){recorded.append(accessUnit[0]); let f=onPicture; onPicture=nil; f?()}
    func scenario(){
        queue.sync {
            for i in 1...4 {append(Data([UInt8(i)]),codec:.h264)}
            let old=videoIngressLock.withLock{videoWorker}
            precondition(old != nil && videoIngress.count==4 && videoIngressBytes==4)
            retireQueuedVideo()
            precondition(videoIngressLock.withLock{videoWorker==nil && videoIngress.isEmpty && videoIngressBytes==0 && !videoIngressDropped})
            session=Session()
            append(Data([9]),codec:.h264)
            precondition(videoIngressLock.withLock{videoWorker != nil && videoWorker != old})
        }
        for _ in 0..<3 {queue.sync{}}
        precondition(recorded == [9] && session?.retirements==0)
        precondition(videoIngressLock.withLock{videoIngress.isEmpty && videoIngressBytes==0 && videoWorker==nil})
        // A stale worker must not consume or reset the replacement worker's data.
        queue.sync {
            for i in 10...15 {append(Data([UInt8(i)]),codec:.h264)}
            precondition(videoIngressDropped)
            retireQueuedVideo()
            append(Data([20]),codec:.h264)
        }
        for _ in 0..<3 {queue.sync{}}
        precondition(recorded == [9,20] && session?.retirements==0)
        // A single picture must retire the token before the next owner task,
        // without scheduling a redundant empty worker behind that task.
        let drained = DispatchSemaphore(value:0)
        queue.sync {
            append(Data([21]),codec:.h264)
            queue.async {
                precondition(self.videoIngressLock.withLock{self.videoWorker==nil})
                drained.signal()
            }
        }
        precondition(drained.wait(timeout:.now()+2) == .success)
        // Producer appends while the worker is processing a picture; this must
        // preserve the token and schedule the new work, not lose a wake-up.
        queue.sync {
            onPicture={self.append(Data([23]),codec:.h264)}
            append(Data([22]),codec:.h264)
        }
        for _ in 0..<3 {queue.sync{}}
        precondition(recorded == [9,20,21,22,23])
        precondition(videoIngressLock.withLock{videoWorker==nil && videoIngress.isEmpty})
    }
}
Host().scenario()
print("PASS: actual old CarLife ingress worker, four queued frames, overflow, replacement token and fresh-only delivery, immediate idle retirement and concurrent ingress wake-up; pause behavior untouched")
'''
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp);(t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(r/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=60)
    subprocess.run([str(t/'test')],check=True,timeout=10)

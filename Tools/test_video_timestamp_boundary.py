#!/usr/bin/env python3
"""Exercise the actual receiver adapter with a synthetic source; no wire PTS is inferred.
Static checks identify the current parser/clock boundary, not a protocol specification.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
read = lambda p: (root / p).read_text()
parser = read('Sources/DerPlayProtocolCore/ScreenStream.swift')
assert 'public func append(_ bytes: Data) throws -> [Data]' in parser
assert 'authenticating: header' in parser
assert 'default: break // Timing/extension records have no picture data.' in parser
adapter = read('App/DerPlay/Adapters/ReceiverVideoSourceAdapter.swift')
# Only the module import is substituted; actual adapter and AnnexB scanner are compiled.
annex = read('Sources/DerPlayProtocolCore/AnnexB.swift').split('    /// Rejects empty,')[0] + '}\n'
stubs = '''import Foundation
enum ProtocolError: Error { case limitExceeded(String), malformed(String) }
enum VideoCodec { case h264, h265
 func isRandomAccess(firstByte: UInt8) -> Bool { self == .h264 ? firstByte & 31 == 5 : (16...23).contains((firstByte >> 1) & 63) }
}
enum ProjectionVideoCodec { case h264, hevc }
struct ProjectionVideoFrame { let data: Data; let codec: ProjectionVideoCodec; let presentationTimeNanoseconds: UInt64?; let isKeyFrame: Bool; let annexBUnitRanges: [Range<Int>]? }
protocol ProjectionVideoFrameSourcePort: AnyObject { var onFrame: ((ProjectionVideoFrame) -> Void)? { get set } }
protocol ReceiverMediaSession: AnyObject { var onVideo: ((Data, VideoCodec) -> Void)? { get set } }
final class Media: ReceiverMediaSession { var onVideo: ((Data, VideoCodec) -> Void)? }
'''
main = '''
let media = Media(), adapter = ReceiverVideoSourceAdapter()
var frames: [ProjectionVideoFrame] = [], accepted = true, timing = 0
adapter.onFrame = { frames.append($0) }
adapter.onTiming = { _, _, arrival, work in precondition(arrival > 0 && work >= 0); timing += 1 }
adapter.connect(to: media, accepting: { accepted })
let config = Data([0,0,0,1,0x67,1]), idr = Data([0,0,0,1,0x65,2]), inter = Data([0,0,1,0x41,3]), hevc = Data([0,0,1,0x26,1])
for (data, codec) in [(config, VideoCodec.h264), (idr, .h264), (inter, .h264), (hevc, .h265)] { media.onVideo?(data, codec) }
precondition(frames.map { $0.data } == [config,idr,inter,hevc])
precondition(frames.map { $0.isKeyFrame } == [false,true,false,true])
precondition(frames.allSatisfy { $0.presentationTimeNanoseconds == nil })
precondition(timing == 4)
precondition(frames.allSatisfy { $0.annexBUnitRanges == (try! AnnexB.unitRanges(in: $0.data)) })
accepted = false; media.onVideo?(idr, .h264)
precondition(frames.count == 4 && timing == 4)
print("PASS: actual adapter preserves order/data, keyframe classification, unknown PTS and retired-source rejection")
'''
with tempfile.TemporaryDirectory() as d:
    p = Path(d)/'main.swift'; p.write_text(stubs + annex + adapter.replace('import DerPlayIntegrationContracts','') + main)
    subprocess.run(['swiftc',str(p),'-o',str(Path(d)/'test')],check=True)
    subprocess.run([str(Path(d)/'test')],check=True)

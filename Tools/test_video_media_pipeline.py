#!/usr/bin/env python3
"""Real production fMP4 writer + existing licensed AVC/HEVC fixture bitstreams.
FFmpeg verifies decoded pixels and packet timing; the downstream direct-buffer test
uses real CoreMedia on Darwin and an explicit deferred-allocation fixture on Linux.
Neither proves physical iOS display or end-to-end device timing.
"""
from pathlib import Path
import json, shutil, subprocess, tempfile
R=Path(__file__).resolve().parents[1]
CORE=R/'Sources/DerPlayProtocolCore'
ASSETS=R/'App/Protocols/CarLink/Native/ProtocolSources/oxp-clink/assets'
WRITER=R/'App/DerPlay/Outputs/Browser/FragmentedMP4.swift'
HOST=(R/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
# Run the actual restart-decision helper; check generation-scoped wiring separately.
start=HOST.index('    private static func retainBrowserDeclaration(')
end=HOST.index('    private func adaptToPrimaryScreen()',start)
helper=HOST[start:end].replace('private static func','static func')
assert 'sameScreenProfile: liveBrowserScreenKey == screen.key' in HOST
assert 'self.browserRetainedDeclaration = nil\n            if !self.running' in HOST
assert 'if retainedBrowserRate == nil, let reportedFPS = plan.rawFPS' in HOST
assert 'config.rawFPS = plan.rawFPS == plan.fps' in HOST
src=r'''
import Foundation
struct RateDecision {
'''+helper+r'''
}
@main struct Main {
    static func main() throws {
        precondition(RateDecision.retainBrowserDeclaration(refreshHz:0,automatic:true,sameScreenProfile:true))
        for fps in [1,24,57,59,60] {
            precondition(!RateDecision.retainBrowserDeclaration(refreshHz:fps,automatic:true,sameScreenProfile:true))
        }
        precondition(!RateDecision.retainBrowserDeclaration(refreshHz:0,automatic:false,sameScreenProfile:true))
        precondition(!RateDecision.retainBrowserDeclaration(refreshHz:0,automatic:true,sameScreenProfile:false))
        for (codec, input) in [(VideoCodec.h264,CommandLine.arguments[1]),(.h265,CommandLine.arguments[2])] {
            let units = try AnnexB.units(in: Data(contentsOf: URL(fileURLWithPath: input)))
            var ps=VideoParameterSets(codec:codec)
            var samples=[Data](), keys=[Bool](), group=[Data]()
            var random=false, picture=false
            func flush() throws {
                if picture { samples.append(try AnnexB.lengthPrefixed(group)); keys.append(random) }
                group.removeAll(); random=false; picture=false
            }
            for unit in units {
                let t=codec.nalType(unit)!
                if codec.parameterSet(unit) != nil { _=ps.absorb(unit); continue }
                // The pinned H264 fixture uses an AUD per frame. The pinned HEVC
                // fixture has exactly one VCL NAL per picture (checked by 30 samples).
                let vcl=codec == .h264 ? (1...5).contains(t) : t <= 31
                if (codec == .h264 && t == 9) || (codec == .h265 && vcl && picture) { try flush() }
                group.append(unit)
                if vcl { picture=true; random = random || codec.isRandomAccess(unit) }
            }
            try flush()
            precondition(ps.isComplete && samples.count==30 && keys.first==true)
            for fps in 1...60 {
                let f=try FragmentedMP4.format(parameters:ps,width:1280,height:720,fps:fps)
                precondition(UInt64(f.sampleDuration)*UInt64(fps)==UInt64(f.timescale))
                precondition(f.initializationSegment.range(of: Data((codec == .h264 ? "avcC":"hvcC").utf8)) != nil)
                if (30...60).contains(fps) && fps%5==0 {precondition(f.timescale==138600)}
                var out=f.initializationSegment, d:UInt64=0
                for (i,sample) in samples.enumerated() {
                    let fragment=FragmentedMP4.fragment(sequence:UInt32(i+1),decodeTime:d,duration:f.sampleDuration,accessUnit:sample,keyframe:keys[i])
                    precondition(fragment.suffix(sample.count)==sample)
                    out.append(fragment); d+=UInt64(f.sampleDuration)
                }
                precondition(d*UInt64(fps)==UInt64(f.timescale)*UInt64(samples.count))
                if [24,30,57,59,60].contains(fps) {
                    try out.write(to:URL(fileURLWithPath:CommandLine.arguments[3]+"/\(codec.rawValue)-\(fps).mp4"))
                }
            }
            for invalid in [-1,0,61,120,Int.max] {
                do { _=try FragmentedMP4.format(parameters:ps,width:1280,height:720,fps:invalid); fatalError("invalid rate accepted") } catch {}
            }
            print("PASS \(codec.rawValue): 60 exact rate formats; 30 real access units per rate; legacy timescale and invalid rates protected")
        }
        print("PASS actual browser retention decision: unknown same profile only; positive, manual, replacement profile unchanged")
    }
}
'''
with tempfile.TemporaryDirectory() as td:
    t=Path(td); (t/'Main.swift').write_text(src)
    subprocess.run(['swiftc','-swift-version','5','-parse-as-library',*[str(CORE/f'{n}.swift') for n in ('Binary','VideoCodec','AnnexB','Localization')],str(WRITER),str(t/'Main.swift'),'-o',str(t/'test')],check=True,timeout=180)
    inputs=[ASSETS/f'placeholder-1280x720.{ext}' for ext in ('h264','h265')]
    subprocess.run([str(t/'test'),*map(str,inputs),str(t)],check=True,timeout=30)
    if shutil.which('ffmpeg') and shutil.which('ffprobe'):
        def pixels(path):
            result=subprocess.check_output(['ffmpeg','-v','error','-threads','1','-i',str(path),'-map','0:v:0','-fps_mode','passthrough','-f','framemd5','-'],text=True,timeout=30)
            return [line.rsplit(',',1)[-1].strip() for line in result.splitlines() if line and not line.startswith('#')]
        for codec,original in zip(('h264','h265'),inputs):
            baseline=pixels(original); assert len(baseline)==30
            for fps in (24,30,57,59,60):
                out=t/f'{codec}-{fps}.mp4'; assert pixels(out)==baseline,(codec,fps)
                meta=json.loads(subprocess.check_output(['ffprobe','-v','error','-select_streams','v:0','-show_packets','-show_streams','-show_entries','packet=pts,dts,duration:stream=time_base,width,height','-of','json',str(out)],text=True,timeout=30))
                tb=meta['streams'][0]['time_base']; a,b=map(int,tb.split('/')); packets=meta['packets']; assert len(packets)==30
                for i,p in enumerate(packets):
                    assert int(p['dts'])*a*fps==i*b,(codec,fps,p,tb)
                    # FFprobe may report SPS-derived nominal duration rather than
                    # trun duration. DTS plus the production integer test is definitive.
                print(f'PASS {codec} {fps} FPS: 30 decoded pixel hashes identical; exact DTS spacing {tb}')
    else:
        print('SKIP optional FFmpeg decode; production Swift MP4 and timing checks above passed')
# Exact route isolation and no-frame accounting are also exercised by real
# LinkEndToEndTests in the Apple F04 gate, and LinkMediaHandlerTests locally.
bridge=(R/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
generic = bridge.split('if rawGenericCanvas {', 1)[1].split('\n        }', 1)[0]
for option, value in (('reconnectOnMissingStreamingFrames', 'false'), ('clampTouchesToCanvas', 'false'),
                      ('replyToEmptyVideoPull', 'true'), ('protectTelephonyLaneFromProgram', 'true')):
    statement = f'options.{option} = {value}'
    assert statement in generic and bridge.count(statement) == 1, statement
options=(R/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkOptions.swift').read_text()
for option, value in (('reconnectOnMissingStreamingFrames', 'true'), ('clampTouchesToCanvas', 'true'),
                      ('replyToEmptyVideoPull', 'false'), ('protectTelephonyLaneFromProgram', 'false')):
    assert f'public var {option}: Bool = {value}' in options
handler=(R/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/MediaChannelHandler.swift').read_text()
assert 'try await write(Data(repeating: 0, count: 4))\n                stats.recordEmptyPullReply()' in handler
assert 'replyToEmptyVideoPull: Bool = false' in handler
assert 'onNativePullNeedsFrame' not in bridge
print('PASS generic-only compatibility and original dedicated default wiring; see PXC XCTest for runtime')

# Build263: run the actual browser single-representation cache and delivery regression
# in the existing media gate, without adding a Runner or changing gate inventory.
import sys
subprocess.run([sys.executable, str(R/'Tools/test_nal_reuse264.py')], check=True, timeout=120)
subprocess.run([sys.executable, str(R/'Tools/test_coremedia_direct_buffer.py')], check=True, timeout=240)
subprocess.run([sys.executable, str(R/'Tools/test_preview_format_recovery.py')], check=True, timeout=120)
subprocess.run([sys.executable, str(R/'Tools/test_browser_single_gop263.py'), '--ci'], check=True, timeout=240)

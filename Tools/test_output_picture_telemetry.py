#!/usr/bin/env python3
"""Exercise the production sender-observation model, without Apple SDK or a vehicle."""
from pathlib import Path
import re, subprocess, tempfile
r=Path(__file__).resolve().parents[1]
main=r'''
import Foundation
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    precondition(condition(), message)
}
let a = OutputPictureTelemetry(), b = OutputPictureTelemetry()
let h264 = OutputPictureSnapshot.Format(codec: "H.264", width: 1080, height: 1920)
let h265 = OutputPictureSnapshot.Format(codec: "H.265", width: 1920, height: 886)
let jpeg = OutputPictureSnapshot.Format(codec: "JPEG", width: 480, height: 272)
let unknown = OutputPictureSnapshot.Format(codec: "H.264", width: 0, height: nil)
check(a.snapshot(at: 0) == nil, "no synthetic startup data")
let old = a.token
for i in 0...30 { a.record(h264, at: Double(i)/30) }
check(a.snapshot(at: 1)?.fps == 30, "30 actual completions")
for i in 0...60 { b.record(h265, at: Double(i)/60) }
check(b.snapshot(at: 1)?.fps == 60, "60 actual completions")
check(a.snapshot(at: 1)?.fps == 30, "viewer rates not summed")
a.record(h265, at: 1.1)
check(a.snapshot(at: 1.1)?.format == h265 && a.snapshot(at: 1.1)?.fps == nil, "format change resets rate")
a.record(h264, at: 1.0)
check(a.snapshot(at: 1.1)?.format == h265, "out of order observation ignored")
check(a.snapshot(at: 3.1) == nil, "stale stats expire")
a.record(unknown, at: 4)
check(a.snapshot(at: 4)?.format.width == nil && a.snapshot(at: 4)?.format.height == nil, "unknown stays unknown")
a.reset()
a.record(h264, token: old, at: 5)
check(a.snapshot(at: 5) == nil, "retired callback rejected")
a.record(jpeg, token: a.token, at: 5)
check(a.snapshot(at: 5)?.format == jpeg && a.snapshot(at: 5)?.fps == nil, "new epoch, no invented rate")
a.record(jpeg, at: 8)
check(a.snapshot(at: 8)?.fps == nil, "idle interval not averaged as active frames")
var segments = OutputPictureSegmentCompletion()
segments.enqueue(first: UInt32.max, segments: 3, format: h264)
segments.enqueue(first: 2, segments: 2, format: jpeg)
check(segments.written(sequence: 0) == nil, "out-of-order KCP partial frame")
check(segments.written(sequence: 0) == nil, "duplicate KCP segment not a frame")
check(segments.written(sequence: 2) == nil, "second frame partially sent")
check(segments.written(sequence: 1) == nil, "wraparound but first segment still missing")
check(segments.written(sequence: UInt32.max) == h264, "complete wrapped frame counted once")
check(segments.written(sequence: UInt32.max) == nil, "retransmission not a new frame")
check(segments.written(sequence: 3) == jpeg, "second completed frame")
check(segments.written(sequence: 99) == nil, "unrelated control/retired segment")
print("PASS: actual Swift output telemetry: 19 assertions (rate, format, expiry, epoch, isolation, full KCP segments)")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp); (p/'main.swift').write_text(main)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(r/'App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift'),str(p/'main.swift'),'-o',str(p/'test')],check=True,timeout=60)
    subprocess.run([str(p/'test')],check=True,timeout=10)
# Verify observation boundaries in production sources. These checks are structural, not iOS runtime tests.
read=lambda f:(r/f).read_text()
ui=read('App/DerPlay/UI/ReceiverViewController.swift')
assert '本机最近画面入队' not in ui and '输出：{1} · {2} · {3}' in ui
assert 'case .carLinkDirect: mode = .carLinkDirect' in ui
browser=read('App/DerPlay/Outputs/Browser/VideoOutputServer.swift')
assert 'client.outputPictures.snapshot()' in browser and 'if let pictureFormat { client.outputPictures.record(pictureFormat) }' in browser
carlife=read('App/Protocols/CarLife/CarLifeOutput.swift')
assert 'outputPictures.record' in carlife and 'onWrite:' in carlife
kcp=read('App/NinebotKCPVideo.swift')
assert kcp.index('try socket.send(data, retryOnBackpressure: false)') < kcp.index('sentSegments.written(sequence: sequence)')
assert 'connection.pointee.snd_nxt &+ connection.pointee.nsnd_que' in kcp
for file,anchor in [('App/TailingOutput.swift','try connection.sendJPEG(image)'),('App/TailingSevenOutput.swift','try socket.write(frame, timeout: 2)'),('App/ZeehoOutput.swift','reportFrameSent(size: size)'),('App/Kove24Output.swift','try connection.sendH264(result.data)'),('App/ShouquConnection.swift','try socket.write(reply)'),('App/DeclaredJPEGOutput.swift','try connection.send(jpeg)'),('App/ZxMotoOutput.swift','try connection.sendVideo(accessUnit)')]:
    s=read(file); assert anchor in s and 'outputPictures.record' in s,file
print('PASS: structural checks for final-output observation and CarLink snapshot routing')

# All existing menu modes must route to a sender observation, not unavailable.
menu=re.search(r'static let menuOrder: \[Self\] = \[([^\n]+)\]',ui).group(1)
modes=set(re.findall(r'\.(\w+)',menu))
assert len(modes)==len(re.findall(r'\.(\w+)',menu))
route=ui[ui.index('    private func refreshHomeOutputPicture()'):ui.index('    private func scheduleDashboardRefresh()')]
explicit=set(x for group in re.findall(r'case ([^:]+): mode = \.\w+',route.split('        default:')[0]) for x in re.findall(r'\.(\w+)',group))
moto=re.search(r'var motorcycleProfile: MotorcycleProfile\? \{(.*?)\n        \}',ui,re.S).group(1)
zeeho=re.search(r'var zeehoProfile: TailingDisplayProfile\? \{(.*?)\n        \}',ui,re.S).group(1)
profiles=lambda source:set(x for group in re.findall(r'case ([^:]+):',source) for x in re.findall(r'\.(\w+)',group))
assert 'if outputMode.zeehoProfile != nil { mode = .zeeho }' in route
assert 'else if eylinkProfile != nil { mode = .eylink }' in route and 'outputMode == .zxmoto820r ? .zxmoto820r : nil' in ui
assert 'else if outputMode.isZXMoto { mode = .zxmoto }' in route and 'self == .zxmoto25 || self == .zxmoto26' in ui
assert 'else if let transport = outputMode.motorcycleProfile?.transport' in route
missing=modes-explicit-profiles(moto)-profiles(zeeho)-{'zxmoto25','zxmoto26','zxmoto820r'}
assert not missing, f'Menu modes missing telemetry route: {sorted(missing)}'
print(f'PASS: {len(modes)} selectable menu entries mapped by existing profile/output routing; static coverage only')

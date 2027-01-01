#!/usr/bin/env python3
"""Execute actual preview suspend/resume methods with a recording display endpoint."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/H264Surface.swift').read_text()
suspend=s[s.index('    func suspendForExternalOutput()'):s.index('    private func drain()')]
resume=s[s.index('    func resumeAfterBackground('):s.index('    func reset()')]
fixture='''import Foundation
func CWL(_ s:String)->String{s}
final class Renderer { var flushes=0; var isReadyForDisplay=true; func stopRequestingMediaData(){}; func flush(){flushes += 1} }
final class PictureStore { func reset() {} }
final class Host {
 var suspended=false, requesting=true, hasEnqueuedFrame=true, awaitingKeyframe=false, rendererNeedsRecovery=false
 var checkingDisplaySince:Double?=1, format:Int?=1, pending=[1], pendingBytes=1
 var display:Renderer?=Renderer(), requests=0, recoveries=0
 let outputPictures = PictureStore()
 var onKeyframeNeeded:((String)->Void)?
 init(){onKeyframeNeeded = {[weak self] _ in self?.requests += 1}}
 func recover(reason:String){recoveries += 1; awaitingKeyframe=true; onKeyframeNeeded?(reason)}
'''+suspend+resume+'''}
let h=Host(); h.suspendForExternalOutput()
precondition(h.suspended && h.awaitingKeyframe && !h.hasEnqueuedFrame && h.checkingDisplaySince == nil)
precondition(h.pending.isEmpty && h.pendingBytes == 0 && !h.requesting && h.display?.flushes == 1)
h.resumeAfterBackground(skippedFrames:false)
precondition(!h.suspended && h.awaitingKeyframe && h.requests == 1)
let empty=Host(); empty.format=nil; empty.display=nil; empty.suspendForExternalOutput(); empty.resumeAfterBackground(skippedFrames:false)
precondition(!empty.awaitingKeyframe && empty.requests == 0)
print("PASS suspend invalidates decoder readiness and resume requests random access even without skipped-frame flag")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d); (p/'main.swift').write_text(fixture)
 subprocess.run(['swiftc',str(p/'main.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)

# Build280: no new UIKit delivery or renderer flush while PiP remains active/pending.
ui=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
policy=ui[ui.index('    private func suspendHiddenLocalPreview()'):ui.index('    private func resumeLocalVideo()')]
assert 'UIApplication.shared.applicationState == .background' in policy
assert '!pausesLocalPreviewWhenInactive, !pictureInPicture.canKeepSessionInBackground' in policy
assert 'receiver.setLocalVideoEnabled(false)' in policy and 'videoSurface.suspendForExternalOutput()' in policy
assert ui.count('suspendHiddenLocalPreview()') == 4
assert 'receiver.setLocalVideoEnabled(true)' in ui
print('PASS: background-only source gate, PiP start/stop/failure guard, foreground restore wiring (source)')

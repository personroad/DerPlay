#!/usr/bin/env python3
"""Compile the actual Swift rate admission and adaptation body with a recording host.
No iOS lifecycle, actual browser display or device restart is simulated as hardware evidence.
"""
from pathlib import Path
import subprocess, tempfile
ROOT=Path(__file__).resolve().parents[1]
s=(ROOT/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
a=s.index('    private static func retainBrowserDeclaration(')
b=s.index('    private func browserStruggling(',a)
body=s[a:b].replace('private static func','static func').replace('private func adaptToPrimaryScreen','func adaptToPrimaryScreen')
fixture=r'''
import Foundation
enum Mode { case browser, carLife }
enum Codec { case h264,h265; var displayName:String { self == .h264 ? "H264" : "H265" } }
struct DisplayPlan { var width=1648; var height=1234; var fps=53; var codec:Codec = .h264 }
struct Screen { var key="screen-A"; var refreshHz=53; var supportsH265:Bool?=true }
struct Report { var supportsH264:Bool?=true }
struct Control { var selectedSegmentIndex=1 }
struct KeepAlive { var isRunning=true; var isPlaying=true }
struct Recovery { var allowed=true; func beginBackgroundRecovery(eligible:Bool)->Bool { allowed && eligible } }
class UIApplication { enum State { case active,background,inactive }; static let shared=UIApplication(); var applicationState:State = .active }
func CWL(_ s:String,_ args:[String])->String { args.joined(separator:",") }
final class Host {
 var running=true,outputMode=Mode.browser,modeControl=Control(),isCallTransitionProtected=false
 var reportedScreen:Screen?=Screen(), liveDisplay:DisplayPlan?=DisplayPlan(), wanted=DisplayPlan()
 var reportedBrowserDisplay:Report?=Report(), frameRateControl=Control(selectedSegmentIndex:0)
 var liveBrowserScreenKey:String?="screen-A", keepAlive=KeepAlive(), browserAddress:String?="fixture", projectionRestart=Recovery()
 var restarts=0, messages=[String](), reasons=[String](), retained:DisplayPlan?, preserves=false
 func planDisplay(for screen:Screen)->DisplayPlan { wanted }
 func log(_ s:String) { messages.append(s) }
 func restartCarPlay(reason:String,preservingBackgroundAudio:Bool,retainingBrowserRate:DisplayPlan?) {
   restarts += 1; reasons.append(reason); retained=retainingBrowserRate; preserves=preservingBackgroundAudio
   liveDisplay=wanted;liveBrowserScreenKey=reportedScreen?.key
 }
'''+body+r'''
}
func check(_ condition: @autoclosure () -> Bool,_ text:String) { precondition(condition(),text) }
let h=Host()
func report(_ rate:Int,_ codec:Codec = .h265) { h.reportedScreen!.refreshHz=rate; h.wanted.fps=rate;h.wanted.codec=codec;h.adaptToPrimaryScreen() }
// Reproduce the two rate/codec sequences in Build271 diagnostic lines 61274,
// 61448,61651 and 65847,66114. Only the genuine codec changes should restart.
report(56);report(51);report(60)
check(h.restarts==1,"first sequence: codec only admits restart")
check(h.liveDisplay!.fps==56,"live exact rate retained")
check(h.reportedScreen!.refreshHz==60,"latest report not discarded")
check(h.messages.count==2,"rate-only evidence")
h.liveDisplay=DisplayPlan(fps:60); report(53); report(60)
check(h.restarts==2,"second sequence: codec only admits restart")
check(h.liveDisplay!.fps==53,"no forced 60")
// First report / changed screen profile may establish an exact rate.
h.liveBrowserScreenKey=nil;report(60);check(h.restarts==3,"first profile")
h.reportedScreen!.key="screen-B";report(30);check(h.restarts==4,"new profile")
// Legitimate raster changes still renegotiate, including exact current rate.
h.wanted.width=1280;report(57);check(h.restarts==5,"geometry");check(h.liveDisplay!.fps==57,"exact 57")
// Missing HEVC evidence must not be inferred from H.264, even when H.264 is positive.
h.reportedScreen!.supportsH265=nil;h.wanted.codec = .h264;h.adaptToPrimaryScreen();check(h.restarts==5,"unknown HEVC must not cause a codec-only restart")
h.reportedScreen!.supportsH265=false;h.reportedBrowserDisplay=nil
// Zero refresh during a real codec change retains original declaration on same profile.
h.reportedScreen!.refreshHz=0;h.wanted.codec = .h264;h.adaptToPrimaryScreen();check(h.restarts==6 && h.retained?.fps==57,"unknown rate retention")
// A fixed manual rate is not replaced by a report, and unknown cannot force restart.
h.frameRateControl.selectedSegmentIndex=2;report(30,.h264);check(h.restarts==6,"manual mode")
h.frameRateControl.selectedSegmentIndex=0;h.reportedScreen!.refreshHz=0;h.adaptToPrimaryScreen();check(h.restarts==6,"unknown")
// Calls and other output modes do not restart even for geometry changes.
h.wanted.width=1920;h.isCallTransitionProtected=true;h.adaptToPrimaryScreen();check(h.restarts==6,"call")
h.isCallTransitionProtected=false;h.outputMode = .carLife;h.adaptToPrimaryScreen();check(h.restarts==6,"CarLife")
h.outputMode = .browser;h.running=false;h.adaptToPrimaryScreen();check(h.restarts==6,"stopped")
h.running=true;UIApplication.shared.applicationState = .background;h.projectionRestart.allowed=false;h.adaptToPrimaryScreen();check(h.restarts==6,"background gate")
h.projectionRestart.allowed=true;h.adaptToPrimaryScreen();check(h.restarts==7 && h.preserves,"background audio retained")
// Exhaustive decision combinations exercise the actual production predicate.
var cases=0
for hz in [0,1,24,30,51,53,56,57,60,120,240] { for auto in [false,true] { for same in [false,true] { for size in [false,true] { for codec in [false,true] {
 let expected=hz>0 && auto && (!same || size || codec)
 check(Host.browserRateRequiresRestart(reportedHz:hz,automatic:auto,sameScreenProfile:same,sizeChanged:size,codecChanged:codec)==expected,"predicate")
 cases+=1
}}}}}
print("PASS 176 admission cases and Build271 sequence replay; first/new screen, geometry/codec, unknown, manual, call, background and non-browser boundaries")
'''
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp);(t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)
assert 'reportedScreen = next' in s and 'var next = CarScreen.reported(display)' in s
assert 'return reportedScreen' in s and 'CarScreenStore' not in s
assert 'config.rawFPS = plan.rawFPS == plan.fps' in s
assert 'self.localStartupID == session, self.screenAdaptationID == ticket' in s
assert 'if running && !pendingConnectionSettings.isEmpty' in s
assert 'self.projectionRestart.performAutomatic { self.toggleReceiver() }' in s
print('PASS source report retention, exact raw rate, generation checks and manual pending configuration entry')

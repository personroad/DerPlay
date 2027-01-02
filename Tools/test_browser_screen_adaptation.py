#!/usr/bin/env python3
"""Execute the real JS resize handling; check Swift host routing statically.
Real iOS session restart/foreground/background behavior requires Apple/device testing.
"""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1]
for path in ("App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift", "App/Localization/Receiver.en.html"):
    page = (root / path).read_text()
    send = page.split("function audioRouteReport(){", 1)[1].split("refreshCodecProbes();", 1)[0]
    events = page.rsplit("measureRefresh();", 1)[1].split("boot();", 1)[0]
    fixture = r"""
const assert=require('node:assert/strict');
let now=0,next=0,resizeTimer=0,timers=new Map(),reports=[],handlers={};
let audioContext=null,aacOk=null;
let initialRefreshPending=false,codecProbePending=false;
let receiverReady=true,ws={readyState:1},h264Ok=true,h265Ok=true,refreshHz=60,innerWidth=1600,innerHeight=900;
const window={devicePixelRatio:1,addEventListener:(k,f)=>handlers[k]=f};
const document={addEventListener:(k,f)=>handlers[k]=f};
const screen={width:1920,height:1080},navigator={userAgent:'fixture'};
function isFullscreen(){return false}
function measureRefresh(){} // exercised separately by test_actual_display_probe.py
function send(o){reports.push(o)}
function setTimeout(fn,ms){const id=++next;timers.set(id,{fn,at:now+ms});return id}
function clearTimeout(id){timers.delete(id)}
function advance(ms){
 const end=now+ms;
 for(;;){const a=[...timers.entries()].sort((a,b)=>a[1].at-b[1].at)[0];
 if(!a||a[1].at>end)break;
 now=a[1].at;timers.delete(a[0]);a[1].fn()}
 now=end;
}
"""
    checks = r"""
handlers.resize();advance(100);innerWidth=1400;handlers.resize();
advance(100);innerWidth=1200;handlers.resize();advance(349);
assert.equal(reports.length,0);advance(1);
assert.equal(reports.length,1);assert.equal(reports[0].w,1200);assert.equal(reports[0].h,900);assert.equal(reports[0].h264,true);assert.equal(reports[0].h265,true);
innerWidth=1920;handlers.fullscreenchange();advance(100);handlers.resize();advance(350);
assert.equal(reports.length,2);assert.equal(reports[1].w,1920);
innerWidth=1100;handlers.webkitfullscreenchange();advance(350);
assert.equal(reports.length,3);assert.equal(reports[2].w,1100);
ws.readyState=3;handlers.resize();advance(350);assert.equal(reports.length,3);
ws.readyState=1;receiverReady=false;handlers.resize();advance(350);assert.equal(reports.length,3);
receiverReady=true;sendDisplay();assert.equal(reports.length,4);assert.equal(reports[3].w,1100);
console.log('PASS: settled drag, final dimensions, both fullscreen events, disconnected/unready safety, reconnect report');
"""
    subprocess.run(["node", "-"], input=fixture+"function audioRouteReport(){"+send+events+checks, text=True, check=True)
    print(path, flush=True)

assert '"1.0.21-"' in (root / "App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift").read_text()
host = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
schedule = host.split("private func scheduleScreenAdaptation()",1)[1].split("private func adaptToPrimaryScreen()",1)[0]
adapt = host.split("private func adaptToPrimaryScreen()",1)[1].split("private func browserStruggling(",1)[0]
assert "max(0.25, remainingGrace)" in schedule
assert "max(0, 5 - (ProcessInfo.processInfo.systemUptime - $0))" in schedule
assert "self.localStartupID == session, self.screenAdaptationID == ticket" in schedule
assert "self.cancelScreenAdaptation()" in schedule
assert "outputMode == .browser" in schedule and "outputMode == .browser" in adapt
assert "modeControl.selectedSegmentIndex == 1" in adapt
assert "!isCallTransitionProtected" in adapt
assert "guard !changes.isEmpty else { return }" in adapt
assert "state == .background, keepAlive.isPlaying, browserAddress != nil" in adapt
assert "projectionRestart.beginBackgroundRecovery(eligible: true)" in adapt
assert "restartCarPlay(reason: reason, preservingBackgroundAudio: true, retainingBrowserRate: retained)" in adapt
assert "if state == .active" in adapt
assert "reportedScreen = nil" not in adapt
assert "abs(a - b) * 25 <= max(a, b)" in adapt
stop = host.split("private func stop(reason:",1)[1].split("private func clearStartupHint",1)[0]
assert "cancelScreenAdaptation()" in stop
assert "if !preservingBackgroundAudio { self.keepAlive.stop() }" in stop
restart = host.split("private func restartCarPlay(",1)[1].split("/// The car button",1)[0]
assert "self.localStartupID == restartID" in restart
assert "self.reportedScreen = keepScreen; self.primaryViewer = keepViewer" in restart
assert "self.projectionRestart.timeOutBackgroundRecovery()" in restart
assert "self.cancelCallBackgroundTask()\n                self.scheduleScreenAdaptation()" in host
print("PASS: static browser-only/session-generation/startup-grace/background audio/call-protection/retirement wiring")

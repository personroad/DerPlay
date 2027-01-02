#!/usr/bin/env python3
"""Execute Build009's actual browser probe, MSE ownership and EasyConn scheduling block.
No Apple hardware, peer display, real network performance or speech acceptance implied.
"""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
for name in ('App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    page=(r/name).read_text()
    probe='let refreshHz=0,'+page.split('let refreshHz=0,',1)[1].split('async function probeH265()',1)[0]
    send='function audioRouteReport(){'+page.split('function audioRouteReport(){',1)[1].split('refreshCodecProbes();',1)[0]
    format_mse='function formatMSE(m){'+page.split('function formatMSE(m){',1)[1].split('function onBinaryMSE',1)[0]
    fixture=r'''
const assert=require('node:assert/strict');
let document={hidden:false}, now=0, ids=0, timers=new Map(), raf=new Map(), reports=[];
let codecProbePending=false,receiverReady=true,ws={readyState:1},innerWidth=1600,innerHeight=900,audioContext=null;
const window={devicePixelRatio:1},screen={width:1600,height:900},navigator={userAgent:'fixture'};
function isFullscreen(){return false} function send(o){reports.push(o)}
function setTimeout(fn,ms){const id=++ids;timers.set(id,{fn,at:now+ms});return id}
function clearTimeout(id){timers.delete(id)}
function requestAnimationFrame(fn){raf.set(++ids,fn);return ids}
function cancelAnimationFrame(id){raf.delete(id)}
function tick(t){const f=[...raf.values()];raf.clear();f.forEach(fn=>fn(t))}
function advance(ms){const end=now+ms;for(;;){const a=[...timers].sort((a,b)=>a[1].at-b[1].at)[0];if(!a||a[1].at>end)break;now=a[1].at;timers.delete(a[0]);a[1].fn()}now=end}
let source,media,frameSeconds,updates=0,restarts=0;
const MS={isTypeSupported:()=>true};function report(){} function setStatus(){} function armFirstFrameTimer(){} function afterUpdate(){updates++} function restart(){restarts++}
function makeMedia(){return {addSourceBuffer(){return {events:{},addEventListener(k,fn){this.events[k]=fn}}}}}
'''
    checks=r'''
h264Ok=true;h265Ok=true;sendDisplay();assert.equal(reports.length,0);
measureRefresh();for(let i=0;i<=60;i++)tick(i*1000/60);
assert.equal(reports.length,1);assert.equal(reports[0].hz,60);assert.equal(timers.size,0);
// A subsequent reconnect can report the measured rate immediately.
receiverReady=false;sendDisplay();receiverReady=true;sendDisplay();assert.equal(reports.length,2);
// A throttled first probe expires truthfully as unknown; a late real report still works.
initialRefreshPending=true;refreshHz=0;
if(initialRefreshPending)initialRefreshTimer=setTimeout(()=>{finishInitialRefresh();sendDisplay()},1500);
advance(1499);assert.equal(reports.length,2);advance(1);assert.equal(reports[2].hz,0);
measureRefresh();for(let i=0;i<=30;i++)tick(20000+i*1000/30);assert.equal(reports[3].hz,30);
initialRefreshPending=true;document.hidden=true;refreshHz=0;measureRefresh();assert.equal(reports[4].hz,0);assert.equal(raf.size,0);
// Current MSE callbacks work; stale SourceBuffer callbacks cannot mutate or restart a replacement.
media=makeMedia();formatMSE({codec:'avc1',name:'H264'});const old=source;
old.events.updateend();assert.equal(updates,1);media=makeMedia();formatMSE({codec:'avc1',name:'H264'});
old.events.updateend();old.events.error();assert.equal(updates,1);assert.equal(restarts,0);
source.events.updateend();source.events.error();assert.equal(updates,2);assert.equal(restarts,1);
console.log('PASS initial capability coalescing, bounded unknown fallback, measured late update, reconnect and MSE generation ownership');
'''
    # The extracted production send block includes startup timer creation; no real wall-clock delay.
    subprocess.run(['node','-'],input=fixture+probe+send+format_mse+checks,text=True,check=True,timeout=15)
    print(name)
link=(r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift').read_text()
a=link.index('                        if audio.telephony {',link.index('let packetDuration: UInt64 = 20_000_000'))
b=link.index('\n                    }\n                    guard let wait',a)
body=link[a:b]
fixture='''import Foundation
struct Audio {var telephony=false;var sent=false;var nextWriteAt:UInt64=0}
final class Fixture {
 var wifiAudio:[Int:Audio]=[:]
 func wait(_ initial:Audio,now:UInt64,firstPCM:Bool)->UInt64 {
  var audio=initial;let type=4,packetDuration:UInt64=20_000_000
'''+body+'''
 }
}
let f=Fixture(),now:UInt64=1_000_000_000
precondition(f.wait(Audio(),now:now,firstPCM:true)==0 && f.wifiAudio[4]!.nextWriteAt==now)
precondition(f.wait(Audio(sent:true,nextWriteAt:now-100_000_000),now:now,firstPCM:true)==0 && f.wifiAudio[4]!.nextWriteAt==now)
precondition(f.wait(Audio(sent:true,nextWriteAt:now+20_000_000),now:now,firstPCM:true)==20_000_000)
precondition(f.wait(Audio(telephony:true,sent:true,nextWriteAt:now+20_000_000),now:now,firstPCM:true)==20_000_000 && f.wifiAudio[4]!.nextWriteAt==now+40_000_000)
print("PASS actual EasyConn music start/late resume without fixed lead, future deadline and telephony preserved")
'''
with tempfile.TemporaryDirectory() as tmp:
    t=Path(tmp);(t/'main.swift').write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
    subprocess.run([str(t/'test')],check=True,timeout=15)
audio=(r/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
assert 'externalSubmitted += 1' in audio and 'externalNonzeroSubmitted += 1' in audio
assert audio.index('connection.send(wire, onError:') < audio.index('externalSubmitted += 1')
assert 'interruptionGate.activationState' in audio and 'return !blocked' in audio
print('PASS voice local-submission evidence and interruption policy wiring (source only)')

# Actual host rate-only restart admission; preserves existing probe and audio tests.
subprocess.run(['python3',str(r/'Tools/test_browser_rate_adaptation.py')],check=True,timeout=120)

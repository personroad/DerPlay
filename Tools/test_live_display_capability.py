#!/usr/bin/env python3
"""Host source wiring and browser capability probe (not Apple runtime acceptance)."""
from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1]
host = (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
assert 'guard outputMode == .browser, !isLocalCarPlayOnly else { return nil }' in host
assert 'screen.maximumFramesPerSecond' in host
assert 'if outputMode == .browser { rawFPS = screen?.refreshHz }' in host
assert 'ProjectionConfigurationPolicy.preferredReportedFPS(rawFPS)' in host
assert 'config.rawFPS = plan.rawFPS == plan.fps' in host
assert 'hevc: isLocalCarPlayOnly ? reportedH265 : reportedScreen?.supportsH265' in host
assert 'Self.nativeCodecDecision(h264: reportedH264,' in host
assert 'config.maxFPS = plan.fps; config.videoCodec = plan.codec' in host
for name in ('App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    page = (root/name).read_text()
    probe = 'async function probeH265(){'+page.split('async function probeH265(){',1)[1].split('let codecProbeGeneration=',1)[0]
    subprocess.run(['node','-'], input=probe+'''
const assert=require('node:assert/strict');
let useWebCodecs=true, VideoDecoder={isConfigSupported:async()=>({supported:true})}, MS=null;
(async()=>{assert.equal(await probeH265(),true); assert.equal(await probeH264(),true); VideoDecoder.isConfigSupported=async()=>({supported:false}); assert.equal(await probeH265(),false); assert.equal(await probeH264(),false); MS={isTypeSupported:()=>true}; assert.equal(await probeH265(),true); useWebCodecs=false; MS=null; assert.equal(await probeH265(),null); useWebCodecs=true; VideoDecoder.isConfigSupported=async()=>{throw Error("unavailable")}; assert.equal(await probeH265(),null); VideoDecoder.isConfigSupported=async()=>({}); assert.equal(await probeH265(),null); MS={isTypeSupported:()=>false}; assert.equal(await probeH265(),false)})().catch(e=>{console.error(e);process.exitCode=1});
''',text=True,check=True)
    report = page[page.index('let codecProbeGeneration='):page.index('if(initialRefreshPending)initialRefreshTimer=')]
    subprocess.run(['node','-'], input=report+"""
const assert=require('node:assert/strict');
let h264Ok=null,h265Ok=null,aacOk=null,initialRefreshPending=false,receiverReady=true,ws={readyState:1},audioContext=null,refreshHz=60;
const window={devicePixelRatio:1},screen={width:1280,height:720},innerWidth=1280,innerHeight=720,navigator={userAgent:'fixture'},isFullscreen=()=>false;
const sent=[],send=value=>sent.push(value),pending=[];
function wait(){return new Promise(resolve=>pending.push(resolve))}
const probeAAC=wait,probeH264=wait,probeH265=wait;
(async()=>{
 refreshCodecProbes();sendDisplay();assert.equal(sent.length,0);
 refreshCodecProbes();pending[0](true);pending[1](true);pending[2](true);
 await new Promise(resolve=>setImmediate(resolve));assert.equal(sent.length,0);
 pending[3](null);pending[4](true);pending[5](null);
 await new Promise(resolve=>setImmediate(resolve));assert.equal(sent.length,1);assert.equal(sent[0].h264,true);assert.equal(sent[0].h265,null);assert.equal(sent[0].w,1280);
 refreshCodecProbes();pending[6](false);pending[7](false);pending[8](false);
 await new Promise(resolve=>setImmediate(resolve));assert.equal(sent.length,2);assert.equal(sent[1].h265,false);
})().catch(e=>{console.error(e);process.exitCode=1});
""",text=True,check=True)
assert 'self.reportedScreen = keepScreen; self.primaryViewer = keepViewer' in host
assert 'let recoveryNetwork = ssidField.text ?? ""' in host
assert '(self.ssidField.text ?? "") == recoveryNetwork' in host
assert '!self.isLocalCarPlayOnly' in host
assert 'if display.supportsH264 == nil, !next.supportsH265' not in host
print('PASS: live display capability wiring, independent probes, settled unknown reports and stale generation retirement')

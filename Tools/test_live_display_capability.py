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
for name in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    page = (root/name).read_text()
    probe = 'async function probeH265(){'+page.split('async function probeH265(){',1)[1].split('let codecProbeGeneration=',1)[0]
    subprocess.run(['node','-'], input=probe+'''
const assert=require('node:assert/strict');
let useWebCodecs=true, VideoDecoder={isConfigSupported:async()=>({supported:true})}, MS=null;
(async()=>{assert.equal(await probeH265(),true); assert.equal(await probeH264(),true); VideoDecoder.isConfigSupported=async()=>({supported:false}); assert.equal(await probeH265(),false); assert.equal(await probeH264(),false); MS={isTypeSupported:()=>true}; assert.equal(await probeH265(),true); useWebCodecs=false; MS=null; assert.equal(await probeH265(),false)})().catch(e=>{console.error(e);process.exitCode=1});
''',text=True,check=True)
print('PASS: live display capability source wiring and browser probe branches')

#!/usr/bin/env python3
"""Execute browser refresh probe with native animation-frame API fixture."""
from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
for name in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    s=(root/name).read_text()
    assert "document.addEventListener('visibilitychange',measureRefresh);" in s
    probe=s.split('let refreshHz=0,',1)[1].split('async function probeH265()',1)[0]
    subprocess.run(['node','-'],input="let document={hidden:false};\nlet refreshHz=0,"+probe+'''
const assert=require('node:assert/strict');
let callbacks=new Map(), id=0, reports=0;
function requestAnimationFrame(fn){callbacks.set(++id,fn);return id}
function cancelAnimationFrame(id){callbacks.delete(id)}
function sendDisplay(){reports++}
function tick(t){const current=[...callbacks.values()];callbacks.clear();current.forEach(fn=>fn(t))}
measureRefresh();tick(0);tick(16);document.hidden=true;measureRefresh();assert.equal(callbacks.size,0);assert.equal(reports,1);
document.hidden=false;measureRefresh();measureRefresh();assert.equal(callbacks.size,1);
for(let i=0;i<=60;i++)tick(10000+i*1000/60);
assert.equal(refreshHz,60);assert.equal(reports,2);
measureRefresh();for(let i=0;i<=30;i++)tick(20000+i*1000/30);
assert.equal(refreshHz,30);assert.equal(reports,3);
''',text=True,check=True)
    print('PASS',name)
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
assert 'if isLocalCarPlayOnly {\n            // Hardware support' in host
assert 'VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)' in host
assert 'VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)' in host
print('PASS local native API wiring (not Apple runtime)')

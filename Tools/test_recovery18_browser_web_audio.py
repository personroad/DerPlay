#!/usr/bin/env python3
"""Real Chromium Web Audio PCM render using the production receive/schedule code.

Requires Playwright and a local Chromium executable. The offline clock/admission
facade is a test fixture; buffers, nodes, channel layout and rendering are real.
No WebCodecs, physical output, CarPlay SETUP or vehicle playback is implied.
"""
from pathlib import Path
import os
import shutil
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1]
CHROME = os.environ.get('CHROMIUM') or shutil.which('chromium')
if not CHROME:
    raise SystemExit('Chromium executable unavailable; no actual browser result')

PREAMBLE = '''
const video={seeking:false,paused:false,readyState:2,currentTime:0},enableAudio={hidden:true};
let shown=true,receiverReady=true,useWebCodecs=true,frameSeconds=1/60,aacOk=false;
const send=()=>{},sendDisplay=()=>{},report=()=>{};
const setInterval=()=>0;
const check=(cond,detail)=>{if(!cond)throw Error(detail)};
'''
CHECKS = '''
const results=[];
for(const rate of [8000,16000,24000,32000,44100,48000]){
 for(const channels of [1,2]){
  const frames=1024, start=Math.round(rate*0.18), offline=new OfflineAudioContext(channels,start+2*frames+128,rate);
  // Controlled admission/clock only; every buffer and node is an actual browser object.
  audioContext={state:'running',currentTime:0,sampleRate:rate,destination:offline.destination,
   createBuffer:(...args)=>offline.createBuffer(...args),createBufferSource:()=>offline.createBufferSource()};
  audioOffered=true;clearAudioPlaybackQueue();audioDropped=0;
  const expected=(packet,frame,ch)=>[-32768,-16384,-1,0,1,16384,32767][(packet+frame+ch*3)%7];
  for(let packet=0;packet<2;packet++){
   const bytes=new Uint8Array(15+frames*channels*2),view=new DataView(bytes.buffer);
   bytes[0]=3;view.setUint32(5,1000000+Math.round(packet*frames/rate*1e6));view.setUint32(9,rate);bytes[13]=channels;bytes[14]=102;
   for(let f=0;f<frames;f++)for(let ch=0;ch<channels;ch++)view.setInt16(15+2*(f*channels+ch),expected(packet,f,ch),true);
   onAudioPacket(bytes);
  }
  check(audioPackets.length===2,'PCM wire admission');drainAudio();
  check(audioPackets.length===0&&audioDropped===0&&activeAudio.size===2,'PCM scheduled');
  const nodes=[...activeAudio.keys()];
  check(nodes.every(n=>n instanceof AudioBufferSourceNode&&n.buffer instanceof AudioBuffer),'real audio nodes');
  const fade=Math.min(frames,Math.ceil(rate*0.006));
  for(let p=0;p<2;p++)for(let ch=0;ch<channels;ch++){
   const data=nodes[p].buffer.getChannelData(ch);
   for(let f=0;f<frames;f++){
    const want=Math.fround(expected(p,f,ch)/32768*(p===0&&f<fade?f/fade:1));
    check(data[f]===want,`buffer precision ${rate}/${channels}/${p}/${ch}/${f}`);
   }
  }
  const rendered=await offline.startRendering();
  check(rendered.sampleRate===rate&&rendered.numberOfChannels===channels,'actual rendered format');
  // Existing playback clock adjusts the second packet's speed when two packets
  // arrive in a burst. Do not mistake that deliberate resampling for PCM loss.
  const reference=new OfflineAudioContext(channels,rendered.length,rate);
  const speeds=nodes.map(n=>n.playbackRate.value);
  check(speeds[0]===1&&speeds[1]>=1&&speeds[1]<=1.005001,'existing clock limits');
  for(let p=0;p<2;p++){
   const node=reference.createBufferSource(),b=reference.createBuffer(channels,frames,rate);
   for(let ch=0;ch<channels;ch++)for(let f=0;f<frames;f++)b.getChannelData(ch)[f]=expected(p,f,ch)/32768*(p===0&&f<fade?f/fade:1);
   node.buffer=b;node.playbackRate.value=speeds[p];node.connect(reference.destination);
   node.start(0.18+p*frames/rate);
  }
  const expectedRender=await reference.startRendering();
  let error=0,peak=0;
  for(let ch=0;ch<channels;ch++){
   const data=rendered.getChannelData(ch),want=expectedRender.getChannelData(ch);
   for(let f=0;f<data.length;f++){
    error=Math.max(error,Math.abs(data[f]-want[f]));peak=Math.max(peak,Math.abs(data[f]));
   }
   for(let f=0;f<start;f++)check(data[f]===0,'pre-roll silence');
  }
  check(peak>0.5&&error<1e-6,`rendered PCM mismatch ${rate}/${channels}: ${error}`);
  clearAudioPlaybackQueue();results.push({rate,channels,frames:2*frames,maxError:error});
 }
}
return results;
'''

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=CHROME, headless=True, args=['--disable-dev-shm-usage'])
    try:
        page = browser.new_page()
        print('Chromium', browser.version, page.evaluate('({secure:isSecureContext,webCodecs:typeof AudioDecoder,offline:typeof OfflineAudioContext})'), flush=True)
        for name in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift', 'App/Localization/Receiver.en.html'):
            src = (ROOT/name).read_text()
            code = src[src.index('// ---------- optional CarPlay audio ----------'):src.index('// ---------- connection ----------')]
            results = page.evaluate('(async()=>{'+PREAMBLE+code+CHECKS+'})()')
            assert len(results) == 12
            print(name, '12 real OfflineAudioContext PCM cases', results, flush=True)
    finally:
        browser.close()

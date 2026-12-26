#!/usr/bin/env python3
"""Actual Chromium Web Audio resource retirement with controlled offline clock.

Real AudioBufferSourceNode stop/disconnect/render, no physical device or AAC claims.
"""
from pathlib import Path
import shutil
from playwright.sync_api import sync_playwright

root=Path(__file__).resolve().parents[1]
chrome=shutil.which('chromium')
if not chrome: raise SystemExit('Chromium unavailable')
preamble=r'''
const video={seeking:false,paused:false,readyState:2,currentTime:0},enableAudio={hidden:true};
let shown=true,receiverReady=true,useWebCodecs=true,frameSeconds=1/60,aacOk=false;
const messages=[],send=m=>messages.push(m),sendDisplay=()=>{},report=()=>{},setInterval=()=>0;
const check=(c,m)=>{if(!c)throw Error(m)};
'''
checks=r'''
const results=[];
const frames=1024,rate=48000,channels=2;
function packet(stamp,rate,channels,stream,value){
 const bytes=new Uint8Array(15+frames*channels*2),v=new DataView(bytes.buffer);
 bytes[0]=3;v.setUint32(5,stamp);v.setUint32(9,rate);bytes[13]=channels;bytes[14]=stream;
 for(let i=0;i<frames*channels;i++)v.setInt16(15+2*i,value,true);
 return bytes;
}
for(const scenario of ['format','clock','suspend','clear']){
 clearAudioPlaybackQueue();
 const offline=new OfflineAudioContext(channels,24000,rate);
 audioContext={state:'running',currentTime:0,sampleRate:rate,destination:offline.destination,
  createBuffer:(...args)=>offline.createBuffer(...args),createBufferSource:()=>offline.createBufferSource()};
 audioOffered=true;videoStamp=null;audioDropped=0;
 const music=102,nav=101;
 onAudioPacket(packet(1000000,rate,2,music,-16384));
 onAudioPacket(packet(1000000,rate,2,nav,4096));drainAudio();
 check(activeAudio.size===2,'both original sources scheduled');
 const oldMusic=[...activeAudio].find(x=>x[1]===music)[0],oldNav=[...activeAudio].find(x=>x[1]===nav)[0];
 const freshRate=scenario==='format'?24000:rate,freshChannels=scenario==='format'?1:2;
 let keepNav=true;
 if(scenario==='suspend'||scenario==='clear'){
  keepNav=false;
  onAudioPacket(packet(1021333,rate,2,music,-16384));
  if(scenario==='suspend'){
   audioContext.state='suspended';audioStateChanged();
   check(messages.at(-1).enabled===false,'suspension disables demand');
   audioContext.state='running';audioStateChanged();
   check(messages.at(-1).enabled===true,'resume renews demand');
  }else{clearAudioPlaybackQueue()}
  check(activeAudio.size===0&&audioSchedule.size===0&&audioPackets.length===0,'full retirement clears state');
 }
 onAudioPacket(packet(scenario==='clock'?500000:2000000,freshRate,freshChannels,music,8192));drainAudio();
 check(activeAudio.size===(keepNav?2:1)&&!activeAudio.has(oldMusic)&&activeAudio.has(oldNav)===keepNav,'stream isolation');
 check(oldMusic.onended===null&&(keepNav||oldNav.onended===null),'old callbacks retired');
 const fresh=[...activeAudio].find(x=>x[1]===music)[0];
 check(fresh instanceof AudioBufferSourceNode&&fresh.buffer.sampleRate===freshRate&&fresh.buffer.numberOfChannels===freshChannels,'real replacement node');
 const rendered=await offline.startRendering();
 // Independently construct only the streams that should remain audible.
 const reference=new OfflineAudioContext(channels,rendered.length,rate);
 function expected(r,c,val){
  const node=reference.createBufferSource(),buffer=reference.createBuffer(c,frames,r),fade=Math.min(frames,Math.ceil(r*.006));
  for(let ch=0;ch<c;ch++)for(let i=0;i<frames;i++)buffer.getChannelData(ch)[i]=val/32768*(i<fade?i/fade:1);
  node.buffer=buffer;node.connect(reference.destination);node.start(.18);
 }
 if(keepNav)expected(rate,2,4096);expected(freshRate,freshChannels,8192);
 const want=await reference.startRendering();let error=0,peak=0;
 for(let ch=0;ch<channels;ch++)for(let i=0;i<rendered.length;i++){
  const val=rendered.getChannelData(ch)[i];error=Math.max(error,Math.abs(val-want.getChannelData(ch)[i]));peak=Math.max(peak,Math.abs(val));
 }
 check(peak>=.24&&error<1e-6,`retired source audible or surviving source lost: ${scenario} ${error}`);
 results.push({scenario,keptNavigation:keepNav,maxError:error,peak});
}
return results;
'''
with sync_playwright() as p:
    browser=p.chromium.launch(executable_path=chrome,headless=True,args=['--disable-dev-shm-usage'])
    try:
        page=browser.new_page()
        print('Chromium',browser.version,flush=True)
        for name in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
            src=(root/name).read_text();code=src[src.index('// ---------- optional CarPlay audio ----------'):src.index('// ---------- connection ----------')]
            results=page.evaluate('(async()=>{'+preamble+code+checks+'})()')
            assert len(results)==4
            print(name,'4 actual offline resource retirement cases',results,flush=True)
    finally: browser.close()

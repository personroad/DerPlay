#!/usr/bin/env python3
"""Run the *actual* Chinese and English browser audio JS in Node with Web Audio doubles.

The test exercises packet admission, PCM channel/rate/sample fidelity and stale
playback retirement. It does not certify real browser/AVFoundation audio output.
"""
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
START = '// ---------- optional CarPlay audio ----------'
END = '// ---------- connection ----------'
FIXTURE = r"""
'use strict';
const assert=require('node:assert/strict');
const window={}, document={hidden:false}, video={paused:false};
const enableAudio={hidden:true};
let useWebCodecs=true, shown=true, receiverReady=true, now=100000;
const performance={now:()=>now};
const sent=[];
function send(message){sent.push(message)}
function report(){}
function clearTimeout(){}
function setTimeout(){return 1}
function setInterval(){}
"""
TESTS = r"""
function makeContext(){
 const made=[],sources=[];
 return {state:'running',currentTime:1,sampleRate:48000,made,sources,destination:{},
  createBuffer(channels,frames,rate){
   const planes=Array.from({length:channels},()=>new Float32Array(frames));
   const buffer={channels,frames,rate,planes,getChannelData:ch=>planes[ch]};
   made.push(buffer);return buffer;
  },
  createBufferSource(){
   const source={playbackRate:{value:1},connect(){},disconnect(){},
    stop(){this.stopped=true},start(at){this.at=at}};
   sources.push(source);return source;
  }};
}
function packet(stamp,rate,channels,stream,samples){
 const bytes=new Uint8Array(15+samples.length*2),v=new DataView(bytes.buffer);
 bytes[0]=3;v.setUint32(1,Math.floor(stamp/4294967296));v.setUint32(5,stamp%4294967296);
 v.setUint32(9,rate);bytes[13]=channels;bytes[14]=stream;
 samples.forEach((val,i)=>v.setInt16(15+i*2,val,true));return bytes;
}
function clean(){
 clearAudio();audioContext=makeContext();audioOffered=true;shown=true;
 useWebCodecs=true;document.hidden=false;video.paused=false;now=100000;
}
clean();
// Invalid metadata must not consume pending payload slots or flush a valid
// earlier packet via its bogus source timestamp.
const valid=packet(1000000,48000,1,7,[1,2]);
onAudioPacket(valid);
onAudioPacket(packet(9000000,7000,1,7,[1,2]));
onAudioPacket(packet(1000000,48000,0,7,[1,2]));
onAudioPacket(packet(1000000,48000,2,7,[1]));
onAudioPacket(packet(1000000,48000,1,7,Array(4097).fill(0)));
onAudioPacket(packet(Number.MAX_SAFE_INTEGER+1,48000,1,7,[1]));
onAudioPacket(new Uint8Array(16));
assert.equal(audioPackets.length,1);
drainAudio();
assert.equal(audioContext.made.length,1);
assert.equal(audioContext.made[0].rate,48000);
// A consecutive packet is rendered in the original rate with its full sample
// values (no startup fade at this boundary), and order is unchanged.
clean();
onAudioPacket(packet(1000000,44100,2,1,[0,0,0,0]));drainAudio();
onAudioPacket(packet(1000045,44100,2,1,[-32768,32767,-8192,8192]));drainAudio();
assert.equal(audioContext.made.length,2);
assert.deepEqual(audioContext.made[1].planes.map(x=>Array.from(x)),
 [[-1,-0.25],[32767/32768,0.25]]);
assert.equal(audioContext.made[1].rate,44100);
// Suspension while packets are pending and scheduled must not replay audio.
// It should also remove the subscription but preserve the video clock.
onAudioPacket(packet(1000090,44100,2,1,[1,1]));
videoStamp=12345;
audioContext.state='suspended';audioStateChanged();
assert.equal(audioPackets.length,0);
assert.equal(audioSchedule.size,0);assert.equal(activeAudio.size,0);
assert(audioContext.sources.every(s=>s.stopped));
assert.equal(videoStamp,12345);
assert.equal(sent.at(-1).enabled,false);
audioContext.state='running';audioStateChanged();assert.equal(sent.at(-1).enabled,true);
onAudioPacket(packet(2000000,44100,2,1,[1,1]));drainAudio();
assert.equal(audioContext.made.length,3);
// Paused MSE should not retain or schedule post-pause packets.
useWebCodecs=false;video.paused=true;audioStateChanged();
assert.equal(sent.at(-1).enabled,false);assert.equal(activeAudio.size,0);
onAudioPacket(packet(2000100,44100,2,1,[1,1]));drainAudio();assert.equal(audioContext.made.length,3);
// A packet stuck in a client-side event loop over the existing backlog
// limit cannot be replayed just because there is no newer RTP timestamp.
clean();
onAudioPacket(valid);now+=951;drainAudio();assert.equal(audioContext.made.length,0);
assert.equal(audioDropped,1);
onAudioPacket(packet(2000000,48000,1,7,[1,2]));drainAudio();
assert.equal(audioContext.made.length,1);
console.log('PASS: metadata admission, PCM16 rate/channels/sample fidelity, suspension/paused MSE and local-age backlog');
"""
for filename in ('App/BrowserReceiverPage.swift', 'App/Localization/Receiver.en.html'):
    text=(ROOT/filename).read_text()
    code=text[text.index(START):text.index(END)]
    subprocess.run(['node', '-'], input=FIXTURE+code+TESTS, text=True, check=True)
    assert "video.addEventListener('pause',()=>{if(!useWebCodecs)audioStateChanged()});" in text
    print(filename, 'PASS')

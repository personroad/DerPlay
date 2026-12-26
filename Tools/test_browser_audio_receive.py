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
const window={}, document={hidden:false};
const video={
 paused:false,seeking:false,readyState:2,currentTime:0,events:new Map(),
 addEventListener(event,handler){this.events.set(event,handler)},
 dispatch(event){this.events.get(event)?.()}
};
const enableAudio={hidden:true};
let useWebCodecs=true, shown=true, receiverReady=true, now=100000, frameSeconds=1/60;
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
   const source={playbackRate:{value:1},connect(){},disconnect(){this.disconnected=true},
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
 useWebCodecs=true;document.hidden=false;video.paused=false;video.seeking=false;now=100000;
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
// Paused or background-throttled video must not stop the independent audio clock.
useWebCodecs=false;video.paused=true;video.dispatch('pause');
assert.equal(sent.at(-1).enabled,true);assert.equal(activeAudio.size,1);
onAudioPacket(packet(2000100,44100,2,1,[1,1]));drainAudio();assert.equal(audioContext.made.length,4);
// A packet stuck in a client-side event loop over the existing backlog
// limit cannot be replayed just because there is no newer RTP timestamp.
clean();
onAudioPacket(valid);now+=951;drainAudio();assert.equal(audioContext.made.length,0);
assert.equal(audioDropped,1);
onAudioPacket(packet(2000000,48000,1,7,[1,2]));drainAudio();
assert.equal(audioContext.made.length,1);
// A delayed final packet must not hide the newest stamp for this stream. The
// separate stream is still allowed to use an earlier stamp.
clean();
onAudioPacket(packet(1000000,48000,1,7,[1]));
onAudioPacket(packet(2100000,48000,1,7,[2]));
onAudioPacket(packet(1100000,48000,1,7,[3]));
onAudioPacket(packet(1000000,44100,1,8,[4]));
drainAudio();
assert.deepEqual(audioContext.made.map(buffer=>buffer.rate),[48000,44100]);
assert.equal(audioSchedule.get(7).last.stamp,2100000);
assert.equal(audioDropped,2);
// Seek retires scheduled audio and pending packets, while retaining MSE's
// timestamp mapping to align new packets to the new playhead.
clean();
useWebCodecs=false;
mseAudioClock.set(0,1000000);
onAudioPacket(packet(1000000,48000,1,7,[1]));drainAudio();
onAudioPacket(packet(1000050,48000,1,7,[2]));
const oldSource=audioContext.sources[0];
video.seeking=true;video.dispatch('seeking');
assert.equal(sent.at(-1).enabled,false);
assert.equal(audioPackets.length,0);
assert.equal(audioSchedule.size,0);
assert.equal(activeAudio.size,0);
assert.equal(oldSource.stopped,true);
assert.equal(oldSource.disconnected,true);
assert.equal(mseAudioClock.get(0),1000000);
onAudioPacket(packet(1100000,48000,1,7,[3]));drainAudio();
assert.equal(audioContext.made.length,1);
video.seeking=false;video.currentTime=2;
mseAudioClock.set(120,3000000);
video.dispatch('seeked');
assert.equal(sent.at(-1).enabled,true);
onAudioPacket(packet(3220000,48000,1,7,[4]));drainAudio();
assert.equal(audioContext.made.length,2);
assert.equal(audioContext.sources[1].at,1.3);
// A completed seek can deliver its queued seeking event after the flag
// changed. The old audio must still be retired in that case.
video.dispatch('seeking');
assert.equal(audioContext.sources[1].disconnected,true);
assert.equal(audioSchedule.size,0);
// A format change or sender clock reset must retire only that stream's
// already scheduled audio, not leave old-format samples playing after restart.
clean();
onAudioPacket(packet(1000000,48000,1,7,[1,2]));
onAudioPacket(packet(1000000,48000,1,8,[3,4]));drainAudio();
const oldFormat=audioContext.sources[0],otherStream=audioContext.sources[1];
onAudioPacket(packet(1000100,44100,2,7,[1,2]));drainAudio();
assert.equal(oldFormat.stopped,true);assert.equal(oldFormat.disconnected,true);
assert.equal(otherStream.stopped,undefined);assert.equal(audioSchedule.get(7).rate,44100);
const oldClock=audioContext.sources[2];
onAudioPacket(packet(700000,44100,2,7,[1,2]));drainAudio();
assert.equal(oldClock.stopped,true);assert.equal(otherStream.stopped,undefined);
assert.equal(audioSchedule.get(7).last.stamp,700000);
assert.equal(activeAudio.size,2);
// A server-side withdrawal clears scheduled samples and disables the subscription.
clean();onAudioPacket(packet(1000000,48000,1,7,[1,2]));drainAudio();
const withdrawn=audioContext.sources[0];setAudioOffer(false);
assert.equal(withdrawn.stopped,true);assert.equal(activeAudio.size,0);
assert.equal(sent.at(-1).enabled,false);
onAudioPacket(packet(1000100,48000,1,7,[3,4]));assert.equal(audioPackets.length,0);
// Exhaust every PCM16 sample at each source rate and layout. The first
// buffer primes the timeline so fades cannot hide steady-state changes.
for(const rate of [8000,16000,24000,32000,44100,48000]){
 for(const channels of [1,2]){
  clean();
  const frames=4096,epoch=1000000;
  onAudioPacket(packet(epoch,rate,channels,7,Array(frames*channels).fill(0)));
  drainAudio();
  for(let first=-32768;first<=32767;first+=frames){
   const elapsed=(first+32768+frames)/rate;
   now=100000+elapsed*1000;
   audioContext.currentTime=1+elapsed;
   const samples=Array.from({length:frames*channels},(_,i)=>{
    const sample=first+Math.floor(i/channels);
    return i%channels===0?sample:-1-sample;
   });
   onAudioPacket(packet(epoch+Math.round(elapsed*1e6),rate,channels,7,samples));
   const before=audioContext.made.length;
   drainAudio();
   assert.equal(audioContext.made.length,before+1);
   const audio=audioContext.made.at(-1);
   assert.equal(audio.rate,rate);
   assert.equal(audio.channels,channels);
   assert.equal(audio.frames,frames);
   for(let frame=0;frame<frames;frame++){
    for(let channel=0;channel<channels;channel++){
     assert.equal(audio.planes[channel][frame],samples[frame*channels+channel]/32768);
    }
   }
  }
 }
}
console.log('PASS: all PCM16 samples across 12 rate/channel combinations, interruption, MSE pause/seek, backlog order and independent stream clocks');
"""
for filename in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift', 'App/Localization/Receiver.en.html'):
    text=(ROOT/filename).read_text()
    code=text[text.index(START):text.index(END)]
    events = []
    for event in ('pause', 'seeking', 'seeked'):
        start = text.index(f"video.addEventListener('{event}'")
        end = text.index('});', start) + len('});')
        events.append(text[start:end])
    events = '\n'.join(events)
    subprocess.run(['node', '-'], input=FIXTURE+code+events+'\n'+TESTS, text=True, check=True)
    print(filename, 'PASS')

MIC_FIXTURE = r"""
const assert=require('node:assert/strict');
const vm=require('node:vm');
const button={hidden:true,disabled:false,dataset:{start:'Start',stop:'Stop',error:'Error'}};
const $=()=>button, window={isSecureContext:true,addEventListener(){}};
const location={protocol:'https:'},document={hidden:false};
const messages=[],wire=[],logs=[];
let permissions=0,stopped=0,closed=0,disconnected=0,permission=true,lastNode;
const track={stop(){stopped++},addEventListener(){}};
const navigator={mediaDevices:{async getUserMedia(options){
 permissions++;
 assert.equal(options.video,false);
 assert.equal(options.audio.echoCancellation,true);
 if(!permission)throw new Error('Denied');
 return {getTracks:()=>[track],getAudioTracks:()=>[track]};
}}};
class AudioContextClass {
 constructor(){this.audioWorklet={addModule:async()=>{}};this.destination={}}
 async resume(){}
 async close(){closed++}
 createMediaStreamSource(){return {connect(){}}}
}
class AudioWorkletNode {
 constructor(){this.port={};lastNode=this}
 connect(){}
 disconnect(){disconnected++}
}
const ws={readyState:1,bufferedAmount:0,send(bytes){wire.push(Array.from(bytes))}};
function send(message){messages.push(message)}
function report(...message){logs.push(message)}
function wake(){}
"""
MIC_TESTS = r"""
(async()=>{
 const id='00010203-0405-0607-0809-0A0B0C0D0E0F',rate=16000;
 offerCallMicrophone({id,rate});
 assert.equal(permissions,0);
 assert.equal(button.hidden,false);
 await button.onclick();
 assert.equal(permissions,1);
 assert.equal(button.textContent,'Stop');
 const pcm=new ArrayBuffer(rate/25);
 new DataView(pcm).setInt16(0,-32768,true);
 lastNode.port.onmessage({data:pcm});
 assert.equal(wire.length,1);
 assert.deepEqual(wire[0].slice(0,18),[0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,0,128]);
 ws.bufferedAmount=9000;lastNode.port.onmessage({data:pcm});
 assert.equal(wire.length,1);
 offerCallMicrophone({id,rate:0});
 assert.equal(stopped,1);assert.equal(closed,1);assert.equal(disconnected,1);
 assert.equal(lastNode.port.onmessage,null);assert.equal(button.hidden,true);
 permission=false;
 offerCallMicrophone({id,rate});
 await button.onclick();
 assert.deepEqual(messages.at(-1),{type:'microphoneUnavailable',id});
 assert.equal(logs[0][0],'error');

 for(const [input,output] of [[48000,16000],[44100,48000],[48000,48000]]){
  let Processor;const frames=[];
  const box={sampleRate:input,registerProcessor(_name,cls){Processor=cls},
   AudioWorkletProcessor:class{constructor(){this.port={postMessage:data=>frames.push(data)}}}};
  vm.runInNewContext(callMicrophoneProcessor,box);
  const processor=new Processor({processorOptions:{rate:output}});
  const samples=new Float32Array(input/10+1).fill(0.5);
  for(let i=0;i<samples.length;i+=128)processor.process([[samples.subarray(i,i+128)]]);
  assert.equal(frames.length,5);
  for(const frame of frames){
   assert.equal(frame.byteLength,output/25);
   const words=new DataView(frame);
   for(let i=0;i<frame.byteLength;i+=2)assert.equal(words.getInt16(i,true),16384);
  }
 }
 console.log('PASS: microphone consent, call token, backlog, cleanup, PCM framing and resampling');
})().catch(error=>{console.error(error);process.exitCode=1});
"""
for filename in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift', 'App/Localization/Receiver.en.html'):
    text = (ROOT / filename).read_text()
    code = text[text.index('// ---------- call microphone ----------'):text.index('let socketOpenedAt=')]
    subprocess.run(['node', '-'], input=MIC_FIXTURE + code + MIC_TESTS, text=True, check=True)

NETWORK_FIXTURE = r"""
const assert=require('node:assert/strict');
let t=12000,lastPingRTT=null,bestRtt=Infinity,bestAt=0,clockOffset=null;
const nowUs=()=>t;
const performance={now:()=>t/1000},sent=[];
const send=packet=>sent.push(packet);
let ws={readyState:1,bufferedAmount:4096};
"""
NETWORK_TESTS = r"""
ping();
assert.deepEqual(sent[0],{type:'ping',t0:12000,rttUs:null,bufferedBytes:4096});
t=39000;
onText({type:'pong',t0:12000,s:10000});
ping();
assert.equal(sent[1].rttUs,27000);
onText({type:'pong',t0:50000,s:10000});
ping();
assert.equal(sent[2].rttUs,27000);
ws.readyState=0;ping();
assert.equal(sent.length,3);
console.log('PASS: existing heartbeat reports valid local RTT and buffered bytes without an extra packet');
"""
for filename in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift', 'App/Localization/Receiver.en.html'):
    text = (ROOT / filename).read_text()
    code = text[text.index('function onText('):text.index('setInterval(()=>{', text.index('function ping('))]
    subprocess.run(['node', '-'], input=NETWORK_FIXTURE + code + NETWORK_TESTS, text=True, check=True)

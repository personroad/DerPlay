#!/usr/bin/env python3
"""Execute production ADTS framing and both browser audio scripts with recording codecs.
No claim of real hardware decode, Apple audio graph execution or vehicle playback.
"""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
car=(root/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
fn=car[car.index('    static func adts('):car.index('    func appendAAC(')].replace('    static func adts','func adts',1)
fixture='import Foundation\n'+fn+'''
for rate in [44100,48000] {
 for n in [1,2,1024,2048,8183,8184] {
  let input=Data((0..<n).map{UInt8(truncatingIfNeeded:$0)})
  let output=adts(input,rate:rate)!
  precondition(output.count==n+7 && output[0]==255 && output[1]==241)
  let frequency=Int((output[2]>>2)&15)
  precondition(frequency==(rate==44100 ? 4:3))
  precondition(output[2]>>6==1) // AAC LC profile
  precondition(((output[2]&1)<<2)|(output[3]>>6)==2)
  let size=(Int(output[3]&3)<<11)|(Int(output[4])<<3)|Int(output[5]>>5)
  precondition(size==output.count && output.suffix(n)==input)
 }
}
for rate in [0,16000,44100,48000,96000] {
 precondition(adts(Data(),rate:rate)==nil)
 precondition(adts(Data(count:8185),rate:rate)==nil)
}
precondition(adts(Data([1]),rate:32000)==nil)
print("PASS: 12 ADTS rate/length combinations, 11 invalid inputs, unchanged access unit")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
# Execute the actual CarLife media sender with a recording transport, not a real car.
writer=car[car.index('struct CarLifeProtoWriter {'):car.index('/// Diagnostic evidence only:')]
fmt=car[car.index('    private struct AudioFormat: Equatable {'):car.index('    var declaredAudioChannels:')]
sender=car[car.index('    func audioAAC('):car.index('    func audio(_ buffer:',car.index('    func audioAAC('))]
fixture='import Foundation\n'+fn+writer+'enum CarLifeOutput {\n'+fn.replace('func adts','static func adts',1)+'}\n'+"""
struct Link { var ready=true; var pendingBytes=0 }
final class RecordingSession {
 var programAudioReady=true, callPlaybackID: UUID? = nil
 var channels=[3: Link()]; var sent=[Int](); var packets=[Data](); var lastBufferedMedia: UInt64?
 func send(_ channel:Int,_ id:Int,_ payload:Data=Data(),onWrite:((Bool)->Void)?=nil)->Bool {
  precondition(channel==3);sent.append(id);packets.append(payload);onWrite?(true);return true
 }
"""+fmt+sender+"""
}
let r=RecordingSession(); let raw=Data([1,2,3]);let a=adts(raw,rate:44100)!;let b=adts(raw,rate:48000)!
var wrote=0;let ack:(Bool)->Void={ok in precondition(ok);wrote+=1}
precondition(r.audioAAC(raw,rate:44100,onWrite:ack)==nil)
precondition(r.audioAAC(raw,rate:44100,onWrite:ack)==nil)
precondition(r.audioAAC(raw,rate:48000,onWrite:ack)==nil)
precondition(r.sent == [0x30001,0x30007,0x30007,0x30002,0x30001,0x30007] && wrote==3)
precondition(r.packets[1]==a && r.packets[5]==b && r.lastBufferedMedia != nil)
r.callPlaybackID=UUID();precondition(r.audioAAC(raw,rate:44100,onWrite:ack)=="notStreaming")
r.callPlaybackID=nil;r.channels[3]?.pendingBytes=48000;precondition(r.audioAAC(raw,rate:48000,onWrite:ack)=="socketBacklog")
r.channels[3]?.pendingBytes=0;r.programAudioReady=false;precondition(r.audioAAC(raw,rate:44100,onWrite:ack)=="notStreaming")
r.programAudioReady=true;precondition(r.audioAAC(Data(),rate:44100,onWrite:ack)=="format")
precondition(r.audioAAC(raw,rate:32000,onWrite:ack)=="format")
precondition(r.sent.count==6 && wrote==3)
print("PASS: actual CarLife AAC sender command order, rate change, payload, call and backlog protection (recording transport)")
"""
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
jsfixture='''
const assert=require('node:assert/strict');
const window={},video={seeking:false,paused:false,readyState:2,currentTime:0},enableAudio={hidden:true};
let shown=true,receiverReady=true,useWebCodecs=true,frameSeconds=1/60,aacOk=true;
const performance={now:()=>100000};
let reports=0;const send=()=>{},sendDisplay=()=>reports++,report=()=>{};
const setInterval=()=>{},clearTimeout=()=>{},setTimeout=()=>0;
let instances=[];
class AudioDecoder {
 constructor(callbacks){this.callbacks=callbacks;this.decodeQueueSize=0;instances.push(this)}
 configure(c){assert.deepEqual([...c.description],[17,144]);this.config=c}
 decode(c){this.last=c}
 close(){this.closed=true}
}
class EncodedAudioChunk {constructor(fields){Object.assign(this,fields)}}
function makeBuffer(channels,frames,rate){const planes=Array.from({length:channels},()=>new Float32Array(frames));return{planes,getChannelData:ch=>planes[ch]}}
function makeContext(){return {state:'running',currentTime:1,sampleRate:48000,destination:{},createBuffer:makeBuffer,createBufferSource:()=>({playbackRate:{value:1},connect(){},disconnect(){},start(){},stop(){}})}}
function wire(kind,stamp,rate=48000,channels=2,stream=102,payload=[1,2,3,4]){
 const u=new Uint8Array(15+payload.length),v=new DataView(u.buffer);u[0]=kind;v.setUint32(5,stamp);v.setUint32(9,rate);u[13]=channels;u[14]=stream;u.set(payload,15);return u;
}
function decoded(stamp){return{numberOfFrames:4,sampleRate:48000,numberOfChannels:2,timestamp:stamp,copyTo(dst,opt){dst.fill(opt.planeIndex===0?0.25:-0.5)},close(){this.closed=true}}}
'''
checks='''
audioContext=makeContext();audioOffered=true;
onMediaAACPacket(wire(6,1000000,44100));assert.equal(instances.length,0);
onMediaAACPacket(wire(6,1000000,48000,1));assert.equal(instances.length,0);
onMediaAACPacket(wire(6,1000000,48000,2,100));assert.equal(instances.length,0);
onMediaAACPacket(wire(6,1000000));assert.equal(instances.length,1);const first=instances[0];
assert.equal(first.last.timestamp,1000000);assert.deepEqual([...first.last.data],[1,2,3,4]);
let audio=decoded(1000000);first.callbacks.output(audio);assert.equal(audio.closed,true);assert.equal(audioPackets.length,1);
assert.equal(audioPackets[0].audio.planes[1][0],-0.5);drainAudio();assert.equal(audioSchedule.get(102).last.stamp,1000000);
// PCM fallback retires the AAC decoder; retired callbacks cannot enqueue.
onAudioPacket(wire(3,1021333));assert.equal(first.closed,true);const count=audioPackets.length;
audio=decoded(1010000);first.callbacks.output(audio);assert.equal(audioPackets.length,count);assert.equal(audio.closed,true);
clearAudioPlaybackQueue();onMediaAACPacket(wire(6,1030000));const second=instances[1];second.callbacks.error();assert.equal(second.closed,true);assert.equal(aacOk,false);assert.equal(reports,1);
onMediaAACPacket(wire(6,1040000));assert.equal(instances.length,2);
// A decoder returning an incompatible layout must report failure, not silently drop forever.
for(const invalid of [{sampleRate:44100},{numberOfChannels:1},{numberOfFrames:0},{numberOfFrames:4097}]){
 aacOk=true;onMediaAACPacket(wire(6,1050000));const current=instances.at(-1),before=audioPackets.length,reportCount=reports;
 const bad=Object.assign(decoded(1050000),invalid);current.callbacks.output(bad);
 assert.equal(bad.closed,true);assert.equal(current.closed,true);assert.equal(aacOk,false);assert.equal(reports,reportCount+1);assert.equal(audioPackets.length,before);
 const stale=decoded(1050000);current.callbacks.output(stale);assert.equal(stale.closed,true);assert.equal(reports,reportCount+1);
}

console.log('PASS: actual browser AAC admission, raw data, float playback, PCM fallback, stale output and decoder error reporting');
'''
for name in ['App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html']:
 s=(root/name).read_text();code=s[s.index('// ---------- optional CarPlay audio ----------'):s.index('// ---------- connection ----------')];subprocess.run(['node','-'],input=jsfixture+code+checks,text=True,check=True);print(name,flush=True)
# Source integration assertions; no Apple framework runtime in this test.
engine=(root/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text();session=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text();host=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text();server=(root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
assert engine.index('if let compatibleAAC {') < engine.index('if decoder == nil, !aacPassthrough')
assert 'self.compatibleAAC = nil' in engine
assert 'compatibleAAC: browser != nil ? compatibleAAC : nil' in session
assert 'mediaAAC == nil ? (scopedAAC ?? compatibleMediaAAC) : nil' in session
assert 'guard setupLifetime.isCurrent else { return true }' in session
assert 'requiresAAC: true' in server and 'isSubset(of: aacAudioSubscribers)' in server
assert '0x00030007, adts' in car and 'mediaQueue.offer(packet, duration: duration)' in car
assert 'currentAACCapability(run: run) == true' in car
assert 'configuration.videoOutputPort == nil && !configuration.carLifeEnabled' in host
assert 'try source.setFormat(format); try sink.setFormat(format)' in engine
assert 'let playerFormat = player.outputFormat(forBus: 0)' in engine
assert '!playerFormat.isEqual(buffer.format)' in engine
print('PASS: direct/PCM fallback, private-mode isolation and local PCM16 graph format guards (static checks)')

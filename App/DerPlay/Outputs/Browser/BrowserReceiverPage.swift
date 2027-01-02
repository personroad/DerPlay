import Foundation

/// LAN browser receiver, one page with two decoders.
///
/// - **WebCodecs** (HTTPS secure context): each access unit is decoded as it arrives and drawn to
///   the canvas as soon as it is decoded. When the oldest undecoded frame has waited longer than
///   the performance mode allows, the page drops to the next keyframe and asks the iPhone for one.
///   (A fixed "queue over 2 frames" rule fired constantly on head-unit hardware decoders, which
///   normally hold 3–5 frames, and made HTTPS stutter more than HTTP.) In automatic mode, repeated
///   skips switch this page to MSE for the rest of the browser session. Binary packets: 1 byte (1 = keyframe),
///   8 bytes big-endian arrival time in CarWithin' monotonic µs, then the AVCC/HVCC sample.
/// - **MSE** (HTTP fallback): fMP4 over WebSocket. Binary messages start with one byte:
///   2 = init segment, 1 = keyframe fragment, 0 = dependent fragment. The SourceBuffer is only
///   trimmed up to a keyframe it still holds (removing the only IDR froze H.264), latency is kept
///   down with playbackRate, and stalls or decode errors request a keyframe.
///
/// Touch is sent as the full list of held fingers (`touches`), so pinch and rotate work.
/// Errors and, with `?debug=1`, stats are reported back to the iPhone log.
/// The page reports its pixel size, refresh rate and H.265 support (`display`) so CarWithin can
/// follow the head unit's screen, and `struggling` when playback keeps hitching.
enum BrowserReceiverPage {
    /// Sent with hello/format. An open page from an older app build reloads itself,
    /// because its in-page reconnect would otherwise keep running the old script.
    static var version: String { "1.0.21-" + (DerPlayLanguage.isEnglish ? "en" : "zh") }
    static var html: Data {
        if DerPlayLanguage.isEnglish,
           let url = Bundle.main.url(forResource: "Receiver.en", withExtension: "html"),
           let page = try? String(contentsOf: url, encoding: .utf8) {
            return Data(page.replacingOccurrences(of: "\\#(version)", with: version).utf8)
        }
        return chineseHTML
    }
    private static let chineseHTML = Data(#"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<link rel="icon" href="data:image/png;base64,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">
<title>DerPlay</title>
<style>
:root{color-scheme:dark}*{box-sizing:border-box}html,body{margin:0;width:100%;height:100%;overflow:hidden;background:#05070b;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif}
main{position:relative;width:100%;height:100%}video,canvas{position:absolute;inset:0;width:100%;height:100%;object-fit:contain;background:#000;pointer-events:none}
#touch{position:absolute;inset:0;touch-action:none;user-select:none;-webkit-user-select:none;-webkit-touch-callout:none}
#startPlayback{position:fixed;z-index:5;top:50%;left:50%;transform:translate(-50%,-50%);background:#0a84ff;font-size:17px;padding:12px 20px}
#top{position:fixed;z-index:3;left:16px;right:16px;top:14px;left:max(16px,env(safe-area-inset-left));right:max(16px,env(safe-area-inset-right));top:max(14px,env(safe-area-inset-top));display:flex;justify-content:space-between;align-items:flex-start;gap:10px;pointer-events:none}
.badge{padding:9px 13px;border-radius:14px;background:rgba(18,24,36,.82);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);font-size:14px}.dot{display:inline-block;width:8px;height:8px;border-radius:50%;background:#ff9f0a;margin-right:8px}.ok .dot{background:#30d158}.bad .dot{background:#ff453a}
.toolbar{display:flex;flex-direction:column;align-items:flex-end;gap:8px}.actions{display:flex;gap:8px;align-items:center;justify-content:flex-end;flex-wrap:wrap}.actions>*{white-space:nowrap}button,a.chip{pointer-events:auto;border:0;border-radius:13px;padding:9px 13px;background:rgba(18,24,36,.82);color:#fff;font:inherit;font-size:14px;backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);cursor:pointer;text-decoration:none}
#stats{position:fixed;z-index:3;left:max(16px,env(safe-area-inset-left));top:calc(max(14px,env(safe-area-inset-top)) + 46px);font:12px/1.5 ui-monospace,Menlo,monospace;color:#d1d1d6;white-space:pre}
.tp{position:fixed;z-index:4;width:44px;height:44px;margin:-22px 0 0 -22px;border-radius:50%;border:3px solid rgba(255,255,255,.9);background:rgba(10,132,255,.35);pointer-events:none}
#status,#fast,#full{transition:opacity .3s,visibility .3s}
.idle #top:not(:focus-within) :is(#status,#fast,#full){opacity:0;visibility:hidden}
.fullscreen :is(#status,#stats,#startPlayback){display:none}
#status,#stats{display:none!important}#top{justify-content:flex-end}button,a.chip{border:1px solid rgba(255,255,255,.22);border-radius:999px;background:rgba(35,40,48,.48);box-shadow:inset 0 1px 0 rgba(255,255,255,.18),0 3px 14px rgba(0,0,0,.24);backdrop-filter:blur(20px) saturate(150%);-webkit-backdrop-filter:blur(20px) saturate(150%)}#full{width:44px;height:44px;padding:0;display:grid;place-items:center}#full svg{width:24px;height:24px;pointer-events:none}
.fullscreen #top{justify-content:flex-end}
[hidden]{display:none!important}
</style>
</head>
<body><main><video id="video" muted autoplay playsinline disablepictureinpicture disableremoteplayback></video><canvas id="view" hidden></canvas><canvas id="hold" hidden></canvas><div id="touch"></div></main>
<div id="top"><div id="status" class="badge"><span class="dot"></span><span>正在连接 DerPlay…</span></div><div class="toolbar">
  <div class="actions"><a id="fast" class="chip" hidden>配置 HTTPS</a><button id="full" aria-label="全屏" title="全屏"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14 10l6-6m-5 0h5v5M10 14l-6 6m0-5v5h5"/></svg></button></div>
  <button id="enableAudio" hidden>开启声音</button>
  <button id="callMicrophone" data-start="开启通话麦克风" data-stop="关闭通话麦克风" data-error="无法使用网页麦克风" hidden>开启通话麦克风</button>
</div></div>
<div id="stats" class="badge" hidden></div>
<button id="startPlayback" hidden>开始播放</button>
<script>
/* This early check uses ES5 so even a restricted WebView can explain why playback cannot start. */
(function () {
  var label = document.getElementById('status').getElementsByTagName('span')[1];
  window.setTimeout(function () {
    if (!window.carWithinPlayerBooted) {
      label.textContent = '播放器未能启动。请更新车机浏览器或 Android System WebView，再打开本页。';
      document.getElementById('status').className = 'badge bad';
    }
  }, 1500);
}());
</script>
<script>
'use strict';
const PAGE_VERSION='\#(version)';
const connectionProtocol=location.protocol==='https:'?'HTTPS':'HTTP';
const $=s=>document.querySelector(s);
const video=$('#video'),view=$('#view'),hold=$('#hold'),touchLayer=$('#touch'),statusEl=$('#status'),label=statusEl.querySelector('span:last-child'),statsEl=$('#stats'),fastLink=$('#fast');
const MS=(/iPhone|iPad|iPod/.test(navigator.userAgent)&&window.ManagedMediaSource)||window.MediaSource||window.ManagedMediaSource;
const managedMSE=!!MS&&MS===window.ManagedMediaSource;
const startPlayback=$('#startPlayback'),enableAudio=$('#enableAudio');
function preference(storage,key,value){
 try{const store=window[storage];if(value===undefined)return store.getItem(key);store.setItem(key,value)}catch(e){}
 return null
}
const canMSE=!!MS&&typeof MS.isTypeSupported==='function';
const canWebCodecs=window.isSecureContext&&typeof VideoDecoder==='function'&&typeof VideoDecoder.isConfigSupported==='function'&&typeof EncodedVideoChunk==='function';
// ?mse=1 forces the compatibility decoder (troubleshooting).
// Automatic mode remembers, for this browser session, that WebCodecs kept hitching here.
let useWebCodecs=canWebCodecs&&!/[?&]mse=1/.test(location.search)&&preference('sessionStorage','carwithin.mse')!=='1';
// Performance modes (set on the iPhone): how long a frame may wait for the decoder before the page
// skips to the next keyframe, and how far MSE may lag before it speeds up or jumps.
const PERF={
 auto:{lagMs:250,queue:12,fast:0.3,faster:0.8,jump:2},
 quality:{lagMs:700,queue:40,fast:0.8,faster:1.6,jump:4},
 speed:{lagMs:100,queue:5,fast:0.15,faster:0.4,jump:1}
};
let perfMode='auto',P=PERF.auto,showTouches=false;
// Hitches: skips to a keyframe or stall recoveries, newest last (ms timestamps).
let hitches=[],lastStruggle=0;
function hitch(reason){
 const now=performance.now();hitches.push(now);hitches=hitches.filter(t=>now-t<30000);
 if(useWebCodecs&&fmt&&perfMode==='auto'&&hitches.filter(t=>now-t<10000).length>=4&&
    tryMSE(fmt,'低延迟播放反复跳帧（'+reason+'）')){
  preference('sessionStorage','carwithin.mse','1');hitches=[];return}
 if(hitches.length>=5&&now-lastStruggle>60000){lastStruggle=now;send({type:'struggling',reason,count:hitches.length,decoder:useWebCodecs?'webcodecs':'mse'})}
}
const debug=/[?&]debug=1/.test(location.search);let debugTick=0,received=0;
let ws=null,fmt=null,shown=false,receiverReady=false,attempt=0,retryTimer=0,firstFrameTimer=0,lastKeyRequest=0,idleTimer=0,bytesIn=0;
// Clock sync with CarWithin (µs): offset = server − client, best of the lowest-RTT samples.
let clockOffset=null,bestRtt=Infinity,bestAt=0,latencies=[],lastPingRTT=null;
const nowUs=()=>performance.now()*1000;
function setStatus(text,state=''){label.textContent=text;statusEl.classList.toggle('ok',state==='ok');statusEl.classList.toggle('bad',state==='bad')}
function send(o){if(ws&&ws.readyState===1)ws.send(JSON.stringify(o))}
function report(type,text){send({type,text:String(text).slice(0,300)})}
// At most one request a second: every forced IDR is ~10× a normal frame, so asking faster than
// the decoder recovers floods it with keyframes. CarWithin itself resends until one arrives.
function askKey(reason){const now=performance.now();if(now-lastKeyRequest<1000)return;lastKeyRequest=now;send({type:'keyframe',reason})}
function wake(){document.body.classList.remove('idle');clearTimeout(idleTimer);idleTimer=setTimeout(()=>{if(shown)document.body.classList.add('idle')},3000)}
function holdFrame(){try{if(!useWebCodecs&&video.readyState>=2&&video.videoWidth){hold.width=video.videoWidth;hold.height=video.videoHeight;hold.getContext('2d').drawImage(video,0,0);hold.hidden=false}}catch(e){}}

// ---------- optional CarPlay audio ----------
const AudioContextClass=window.AudioContext||window.webkitAudioContext;
const mseAudioClock=new Map(),activeAudio=new Map(),audioSchedule=new Map();
let audioContext=null,audioOffered=false,audioPackets=[],videoStamp=null,videoStampAt=0;
let audioGestureTimer=0;
function audioPlaying(){return audioOffered&&audioContext&&audioContext.state==='running'}
// Browser audio has its own sample clock. Keep it admitted when the page is
// backgrounded or the video element is throttled, so leaving the page does not
// mute an active CarPlay audio stream.
function canStartAudio(){return audioOffered&&shown&&!video.seeking}
let audioDropped=0;
function requestAudio(){if(receiverReady)send({type:'audio',enabled:!!(canStartAudio()&&audioPlaying())})}
// A format/clock restart belongs to one stream, not to the other active streams.
function retireAudioSources(stream){
 for(const [source,id] of activeAudio){
  if(stream!==undefined&&id!==stream)continue;
  source.onended=null;
  try{source.stop()}catch(e){}
  source.disconnect();activeAudio.delete(source);
 }
}
let mediaAACDecoder=null;
let mediaAACGeneration=0;
function retireMediaAAC(){
 mediaAACGeneration++;
 if(mediaAACDecoder){try{mediaAACDecoder.close()}catch(e){};mediaAACDecoder=null}
}
function clearAudioPlaybackQueue(){
 retireMediaAAC();
 audioPackets=[];audioSchedule.clear();
 retireAudioSources();
}
function clearAudio(){
 clearAudioPlaybackQueue();audioDropped=0;videoStamp=null;mseAudioClock.clear();
}
function audioStateChanged(){
 clearTimeout(audioGestureTimer);audioGestureTimer=0;
 // Never replay pre-interruption audio on resume. Keep the video clock
 // available for alignment of the next fresh audio packet.
 if(!canStartAudio()||!audioPlaying())clearAudioPlaybackQueue();
 requestAudio();
 if(!canStartAudio()||!audioContext||audioPlaying()){
  enableAudio.hidden=true;
 }else if(enableAudio.hidden){
  // resume() can stay pending until the browser receives a user gesture.
  audioGestureTimer=setTimeout(()=>{enableAudio.hidden=!canStartAudio()||audioPlaying()},300);
 }
}
function ensureAudioPlayback(fromGesture=false){
 if(!canStartAudio()||!AudioContextClass){audioStateChanged();return}
 try{
  if(!audioContext){
   audioContext=new AudioContextClass();
   audioContext.addEventListener('statechange',audioStateChanged);
   sendDisplay();
  }
  if(!audioPlaying())audioContext.resume().then(audioStateChanged).catch(e=>{
   if(fromGesture)report('error','无法开始伴音：'+e.message);
   audioStateChanged();
  });
  audioStateChanged();
 }catch(e){
  report('error','无法建立伴音播放器：'+e.message);
  audioOffered=false;audioStateChanged();
 }
}
function setAudioOffer(enabled){audioOffered=!!enabled;ensureAudioPlayback()}
enableAudio.onclick=()=>ensureAudioPlayback(true);
function packetTimestamp(u){
 const time=new DataView(u.buffer,u.byteOffset+1,8);
 return time.getUint32(0)*4294967296+time.getUint32(4);
}
function onMediaAACPacket(u){
 if(!canStartAudio()||!audioPlaying()||aacOk!==true)return;
 if(u.length<16||u.length>15+8184)return;
 const wire=new DataView(u.buffer,u.byteOffset,u.byteLength),stamp=packetTimestamp(u);
 if(!Number.isSafeInteger(stamp)||wire.getUint32(9)!==48000||u[13]!==2||u[14]!==102)return;
 if(typeof AudioDecoder==='undefined'||typeof EncodedAudioChunk==='undefined')return;
 try{
  if(!mediaAACDecoder){
   const generation=++mediaAACGeneration;
   const failed=()=>{if(generation!==mediaAACGeneration)return;retireMediaAAC();aacOk=false;sendDisplay()};
   mediaAACDecoder=new AudioDecoder({error:failed,output:data=>{
    try{
     if(generation!==mediaAACGeneration||!audioPlaying()||!canStartAudio())return;
     const frames=data.numberOfFrames,rate=data.sampleRate,channels=data.numberOfChannels;
     if(rate!==48000||channels!==2||frames<1||frames>4096){failed();return}
     const audio=audioContext.createBuffer(channels,frames,rate);
     for(let ch=0;ch<channels;ch++)data.copyTo(audio.getChannelData(ch),{planeIndex:ch,format:'f32-planar'});
     audioPackets.push({audio,stamp:data.timestamp,rate,channels,stream:102,frames,arrival:performance.now()/1000});
     if(audioPackets.length>180){audioPackets.shift();audioDropped++}
    }catch(e){failed()}finally{data.close()}
   }});
   mediaAACDecoder.configure({codec:'mp4a.40.2',sampleRate:48000,numberOfChannels:2,description:new Uint8Array([0x11,0x90])});
  }
  if(mediaAACDecoder.decodeQueueSize>=16){audioDropped++;return}
  mediaAACDecoder.decode(new EncodedAudioChunk({type:'key',timestamp:stamp,data:u.subarray(15)}));
 }catch(e){retireMediaAAC();aacOk=false;sendDisplay()}
}
function onAudioPacket(u){
 if(!canStartAudio()||!audioPlaying())return;
 // Validate before filling the pending queue (and before trusting timestamps
 // for backlog eviction). Keep the wire/source rate and channel layout.
 if(u.length<17||u.length>15+4096*4||u[0]!==3){audioDropped++;return}
 const wire=new DataView(u.buffer,u.byteOffset,u.byteLength);
 const stamp=packetTimestamp(u),rate=wire.getUint32(9),channels=u[13],stream=u[14],frames=(u.length-15)/(2*channels);
 if(!Number.isSafeInteger(stamp)||rate<8000||rate>48000||channels<1||channels>2||
    !Number.isInteger(frames)||frames<1||frames>4096){audioDropped++;return}
 if(stream===102&&mediaAACDecoder){retireMediaAAC()}
 audioPackets.push({wire,stamp,rate,channels,stream,frames,arrival:performance.now()/1000});
 if(audioPackets.length>180){audioPackets.shift();audioDropped++}
}
function videoClock(){
 if(useWebCodecs)return videoStamp!==null&&performance.now()-videoStampAt<400?videoStamp:null;
 if(video.paused||!shown||video.readyState<2)return null;
 const index=Math.round(video.currentTime/frameSeconds);
 for(let offset=0;offset<4;offset++){
  const stamp=mseAudioClock.get(index-offset);
  if(stamp!==undefined)return stamp+offset*frameSeconds*1e6;
 }
 return null;
}
// Use video as a starting alignment hint. CarPlay often sends no new picture while its
// dashboard is static, so continuous audio must run on its own RTP/sample clock.
const audioBaseBuffer=0.18,audioMaxTarget=0.42,audioScheduleLimit=0.55,audioBacklogLimit=0.95;
function newAudioStream(rate,channels){
 return {rate,channels,target:audioBaseBuffer,lastAdjustment:0,underruns:0,gaps:0,last:null};
}
function adjustAudioBuffer(state,packet,previous,underrun){
 if(!previous)return;
 const sourceDelta=(packet.stamp-previous.stamp)/1e6;
 const jitter=packet.arrival-previous.arrival-sourceDelta;
 if(sourceDelta>0&&sourceDelta<0.65&&(underrun||jitter>0.06)){
  const extra=underrun?0.05:0.02;
  state.target=Math.min(audioMaxTarget,Math.max(state.target+extra,audioBaseBuffer+Math.min(0.24,Math.max(0,jitter))));
  state.lastAdjustment=packet.arrival;
 }else if(Math.abs(jitter)<0.025&&packet.arrival-state.lastAdjustment>8){
  state.target=Math.max(audioBaseBuffer,state.target-0.015);state.lastAdjustment=packet.arrival;
 }
}
function drainAudio(){
 if(!canStartAudio()||!audioPlaying())return;
 const clock=videoClock(),current=audioContext.currentTime,now=performance.now()/1000;
 const pending=audioPackets;audioPackets=[];
 const deferred=new Set(),newest=new Map();
 for(const {stream,stamp} of pending){
  newest.set(stream,Math.max(newest.get(stream)||0,stamp));
 }
 for(const packet of pending){
  const {wire,rate,channels,stream,frames}=packet;
  // Source timestamp age alone cannot catch a late drain of a solitary packet.
  if(now-packet.arrival>audioBacklogLimit||newest.get(stream)-packet.stamp>audioBacklogLimit*1e6){audioDropped++;continue}
  if(deferred.has(stream)){audioPackets.push(packet);continue}
  const duration=frames/rate;
  let state=audioSchedule.get(stream);
  if(!state){state=newAudioStream(rate,channels);audioSchedule.set(stream,state)}
  const formatChanged=state.rate!==rate||state.channels!==channels;
  const clockReset=state.last&&packet.stamp-state.last.stamp<=-250000;
  if(formatChanged||clockReset){
   retireAudioSources(stream);
   state=newAudioStream(rate,channels);audioSchedule.set(stream,state);
  }
  const previous=state.last;
  const elapsed=previous?(packet.stamp-previous.stamp)/1e6:0;
  if(previous&&elapsed<=0){audioDropped++;continue}
  let gap=previous?elapsed-previous.duration:0;
  if(Math.abs(gap)<0.012)gap=0;
  const follows=!!previous&&!formatChanged&&elapsed>0&&gap<0.25;
  // Do not turn a burst of missing packets into a growing queue of silence.
  const continuous=follows?previous.end+Math.min(0.025,Math.max(0,gap)):0;
  const queued=!!previous&&previous.end>current;
  const underrun=follows&&continuous<current+0.004;
  // Defer excess future packets rather than dropping a valid burst just because a
  // frame is too far ahead to submit to Web Audio right now.
  if(continuous>current+audioScheduleLimit||(queued&&previous.end>current+audioScheduleLimit)){
   deferred.add(stream);audioPackets.push(packet);continue;
  }

  adjustAudioBuffer(state,packet,formatChanged?null:previous,underrun);
  if(underrun)state.underruns++;
  if(previous&&!formatChanged&&gap>0)state.gaps++;
  const lead=clock===null?0:(packet.stamp-clock)/1e6;
  const delay=Math.min(audioMaxTarget,Math.max(state.target,lead+0.08));
  const at=follows&&!underrun?continuous:Math.max(current+delay,previous?previous.end:0);
  // Keep the sender and output sample clocks aligned over long playback.
  const speed=Math.max(0.995,Math.min(1.005,1+(at-current-state.target)*0.04));
  const fadeFrames=!follows||underrun||gap>0?Math.min(frames,Math.ceil(rate*0.006)):0;
  const audio=packet.audio||audioContext.createBuffer(channels,frames,rate);
  const frameStride=2*channels;
  for(let ch=0;ch<channels;ch++){
   const plane=audio.getChannelData(ch);
   if(packet.audio){for(let frame=0;frame<fadeFrames;frame++)plane[frame]*=frame/fadeFrames;continue}
   let offset=15+2*ch,frame=0;
   for(;frame<fadeFrames;frame++,offset+=frameStride){
    plane[frame]=wire.getInt16(offset,true)/32768*(frame/fadeFrames);
   }
   for(;frame<frames;frame++,offset+=frameStride){
    plane[frame]=wire.getInt16(offset,true)/32768;
   }
  }
  const source=audioContext.createBufferSource();
  source.buffer=audio;source.playbackRate.value=speed;
  source.connect(audioContext.destination);activeAudio.set(source,stream);
  source.onended=()=>{activeAudio.delete(source);source.disconnect()};
  source.start(at);
  state.rate=rate;state.channels=channels;
  state.last={stamp:packet.stamp,arrival:packet.arrival,end:at+duration/speed,duration};
 }
}
function audioStats(){
 if(!audioPlaying())return [];
 const stats=[];
 for(const [id,state] of audioSchedule){
  if(!state.last)continue;
  const queued=Math.max(0,(state.last.end-audioContext.currentTime)*1000).toFixed(0);
  stats.push(`音频 ${id} PCM16 · ${state.rate/1000} kHz / ${state.channels} 声道 · 输出 ${audioContext.sampleRate/1000} kHz`,
   `缓冲 ${queued} / 目标 ${Math.round(state.target*1000)} ms · 欠载 ${state.underruns} · 缺口 ${state.gaps}`);
 }
 if(audioDropped)stats.push(`音频丢弃 ${audioDropped} 包`);
 return stats;
}
setInterval(drainAudio,20);

// ---------- connection ----------
// ---------- call microphone ----------
const microphoneButton=$('#callMicrophone');
const microphoneCapable=location.protocol==='https:'&&window.isSecureContext&&
 !!navigator.mediaDevices?.getUserMedia&&typeof AudioWorkletNode==='function'&&!!AudioContextClass;
let microphoneCall=null,microphoneStream=null,microphoneContext=null,microphoneNode=null;
function stopCallMicrophone(notify){
 const call=microphoneCall;
 microphoneCall=null;microphoneButton.hidden=true;microphoneButton.disabled=false;
 if(microphoneNode){microphoneNode.port.onmessage=null;microphoneNode.disconnect();microphoneNode=null}
 if(microphoneStream){microphoneStream.getTracks().forEach(track=>track.stop());microphoneStream=null}
 if(microphoneContext){microphoneContext.close().catch(()=>{});microphoneContext=null}
 if(notify&&call)send({type:'microphoneUnavailable',id:call.id});
}
function offerCallMicrophone(message){
 if(message.rate===0){if(microphoneCall?.id===message.id)stopCallMicrophone(false);return}
 if(typeof message.id!=='string'||!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(message.id)||
    !Number.isInteger(message.rate)||message.rate<8000||message.rate>48000||message.rate%50!==0)return;
 stopCallMicrophone(false);
 if(!microphoneCapable){send({type:'microphoneUnavailable',id:message.id});return}
 const token=Uint8Array.from(message.id.replace(/-/g,'').match(/../g),value=>parseInt(value,16));
 microphoneCall={id:message.id,token,rate:message.rate};
 microphoneButton.textContent=microphoneButton.dataset.start;
 microphoneButton.hidden=false;wake();
}
const callMicrophoneProcessor=`
class CallMicrophone extends AudioWorkletProcessor {
 constructor(options){
  super();
  this.rate=options.processorOptions.rate;
  this.step=sampleRate/this.rate;
  this.until=0;
  this.previous=undefined;
  this.count=0;
  this.packet=new ArrayBuffer(this.rate/25);
  this.view=new DataView(this.packet);
 }
 process(inputs){
  const mono=inputs[0]?.[0];
  if(!mono)return true;
  for(const sample of mono){
   if(this.previous===undefined){this.previous=sample;continue}
   this.until-=1;
   while(this.until<0){
    const value=this.previous+(sample-this.previous)*(1+this.until);
    const clip=Math.max(-1,Math.min(1,value));
    this.view.setInt16(this.count*2,clip<0?Math.round(clip*32768):Math.round(clip*32767),true);
    this.count++;
    if(this.count===this.rate/50){
     this.port.postMessage(this.packet,[this.packet]);
     this.packet=new ArrayBuffer(this.rate/25);
     this.view=new DataView(this.packet);
     this.count=0;
    }
    this.until+=this.step;
   }
   this.previous=sample;
  }
  return true;
 }
}
registerProcessor('call-microphone',CallMicrophone);
`;
microphoneButton.onclick=async()=>{
 const call=microphoneCall;
 if(!call)return;
 if(microphoneNode){stopCallMicrophone(true);return}
 if(microphoneButton.disabled)return;
 microphoneButton.disabled=true;
 try{
  const context=new AudioContextClass();
  microphoneContext=context;
  const resumed=context.resume();
  resumed.catch(()=>{});
  const stream=await navigator.mediaDevices.getUserMedia({audio:{channelCount:1,echoCancellation:true,noiseSuppression:true,autoGainControl:true},video:false});
  if(microphoneCall!==call){stream.getTracks().forEach(track=>track.stop());return}
  microphoneStream=stream;
  for(const track of stream.getAudioTracks())track.addEventListener('ended',()=>{if(microphoneCall===call)stopCallMicrophone(true)});
  await resumed;
  if(microphoneCall!==call)return;
  const url=URL.createObjectURL(new Blob([callMicrophoneProcessor],{type:'text/javascript'}));
  try{await context.audioWorklet.addModule(url)}finally{URL.revokeObjectURL(url)}
  if(microphoneCall!==call)return;
  const node=new AudioWorkletNode(context,'call-microphone',{channelCount:1,channelCountMode:'explicit',processorOptions:{rate:call.rate}});
  node.onprocessorerror=()=>{if(microphoneCall===call)stopCallMicrophone(true)};
  node.port.onmessage=e=>{
   if(microphoneCall!==call||!ws||ws.readyState!==1||ws.bufferedAmount>8192||
      !(e.data instanceof ArrayBuffer)||e.data.byteLength!==call.rate/25)return;
   const packet=new Uint8Array(call.token.length+e.data.byteLength);
   packet.set(call.token);packet.set(new Uint8Array(e.data),call.token.length);
   ws.send(packet);
  };
  microphoneNode=node;
  context.createMediaStreamSource(stream).connect(node);
  node.connect(context.destination);
  microphoneButton.textContent=microphoneButton.dataset.stop;
  microphoneButton.disabled=false;
 }catch(error){
  if(microphoneCall===call){stopCallMicrophone(true);report('error',microphoneButton.dataset.error+': '+error.name)}
 }
};
let socketOpenedAt=0,lastSocketMessageAt=0,readyAt=0;
function teardown(){
 touchPictureReady=false;clearBrowserTouches();
 stopCallMicrophone(false);
 clearTimeout(firstFrameTimer);
 readyAt=0;
 if(ws){ws.onopen=ws.onmessage=ws.onclose=ws.onerror=null;try{ws.close()}catch(e){}ws=null}
 fmt=null;shown=false;receiverReady=false;clockOffset=null;bestRtt=Infinity;
 audioOffered=false;clearAudio();audioStateChanged();
 teardownMSE();teardownWC();
}
function restart(reason,notify=true){
 if(retryTimer)return;
 if(notify)report('error',reason);
 holdFrame();teardown();
 // Exponential backoff with ±20% jitter so several viewers do not reconnect in lockstep.
 const delay=Math.min(10000,500*2**attempt)*(0.8+Math.random()*0.4);attempt=Math.min(attempt+1,6);
 setStatus(`${reason}，${(delay/1000).toFixed(1)} 秒后重连…`,'bad');
 retryTimer=setTimeout(()=>{retryTimer=0;boot()},delay);
}
function boot(){
 video.hidden=useWebCodecs;view.hidden=!useWebCodecs;
 window.carWithinPlayerBooted=true;
 if(typeof WebSocket!=='function'){setStatus('此浏览器缺少 WebSocket。请更新车机浏览器或 Android System WebView。','bad');return}
 if(!useWebCodecs&&!canMSE){setStatus('此浏览器缺少兼容播放器（MediaSource）。请更新浏览器，或在支持 WebCodecs 的浏览器中使用 HTTPS。','bad');return}
 connect();
}
// Keep the same identity across socket reconnects, with a separate identity for each page.
const viewerBytes=new Uint8Array(16);
if(window.crypto&&typeof window.crypto.getRandomValues==='function'){window.crypto.getRandomValues(viewerBytes)}
else{for(let i=0;i<16;i++)viewerBytes[i]=Math.floor(Math.random()*256)}
viewerBytes[6]=(viewerBytes[6]&15)|64;viewerBytes[8]=(viewerBytes[8]&63)|128;
const viewerHex=Array.from(viewerBytes,b=>b.toString(16).padStart(2,'0')).join('');
const viewerID=viewerHex.replace(/^(........)(....)(....)(....)(............)$/,'$1-$2-$3-$4-$5');
function connect(){
 setStatus('正在连接 DerPlay…');
 socketOpenedAt=lastSocketMessageAt=performance.now();
 ws=new WebSocket(`${location.protocol==='https:'?'wss':'ws'}://${location.host}/stream`);ws.binaryType='arraybuffer';
 ws.onopen=()=>{
  lastPingRTT=null;ping();
  const ready=()=>{
   readyAt=performance.now();receiverReady=true;setStatus('已连接，正在等待画面');
   send({type:'ready',decoder:useWebCodecs?'webcodecs':'mse',viewer:viewerID,audioClock:!!AudioContextClass,callMicrophone:microphoneCapable});sendDisplay();requestAudio()
  };
  if(useWebCodecs){ready();return}
  setStatus('已连接，正在启动播放器…');bootMSE(ready)
 };
 ws.onmessage=e=>{lastSocketMessageAt=performance.now();if(typeof e.data==='string')onText(JSON.parse(e.data));else{const u=new Uint8Array(e.data);if(u[0]===3){onAudioPacket(u);return}if(u[0]===6){onMediaAACPacket(u);return}received++;useWebCodecs?onPacketWC(u):onBinaryMSE(u)}};
 ws.onclose=()=>restart('连接已断开',false);ws.onerror=()=>restart('连接已断开',false);
}
function onText(m){
 if(m.type==='hello'){
  if(m.page!==PAGE_VERSION){location.reload();return}
  if(PERF[m.perf]){perfMode=m.perf;P=PERF[m.perf]}
  showTouches=!!m.showTouches;setAudioOffer(m.audio);
  // Plain HTTP cannot run WebCodecs; offer the HTTPS page when CarWithin serves one.
  if(location.protocol!=='https:'&&m.securePort>0){fastLink.href='/https-setup';fastLink.hidden=false}
  return}
 if(m.type==='callMicrophone'){offerCallMicrophone(m);return}
 if(m.type==='audioAvailability'){setAudioOffer(m.audio);return}
 if(m.type==='pong'){
  if(typeof m.t0!=='number')return;
  const t3=nowUs(),rtt=t3-m.t0;
  if(Number.isFinite(rtt)&&rtt>=0&&rtt<=15000000)lastPingRTT=rtt;
  if(rtt<=bestRtt*1.5||performance.now()-bestAt>30000){clockOffset=m.s-(m.t0+t3)/2;bestRtt=Math.min(rtt,bestRtt);bestAt=performance.now()}
  return}
 if(m.type==='status'){if(!shown)setStatus(m.text);return}
 if(m.type!=='format')return;
 if(m.page!==PAGE_VERSION){location.reload();return}
 touchPictureReady=false;clearBrowserTouches();
 fmt=m;
 if(m.decoder==='webcodecs')configureWC(m);else formatMSE(m);
}
function ping(){if(ws&&ws.readyState===1)send({type:'ping',t0:nowUs(),rttUs:lastPingRTT,bufferedBytes:ws.bufferedAmount})}
setInterval(()=>{
 if(document.hidden||!ws)return;
 const now=performance.now();
 if((ws.readyState===0&&now-socketOpenedAt>5000)||
    (ws.readyState===1&&now-lastSocketMessageAt>6000)){restart('连接已断开',false);return}
 if(readyAt&&!fmt&&now-readyAt>30000){restart('长时间没有画面',false);return}
 ping();
},1000);
window.addEventListener('online',()=>{
 if(retryTimer){clearTimeout(retryTimer);retryTimer=0;boot()}
 else if(ws){restart('连接已断开',false)}
});
function firstFrame(){
 if(fmt)touchPictureReady=true;
 if(shown)return;shown=true;attempt=0;hold.hidden=true;clearTimeout(firstFrameTimer);
 if(fmt)setStatus(`CarPlay 已连接 · ${connectionProtocol}`,'ok');wake();
 if(useWebCodecs)ensureAudioPlayback();
}
function tryMSE(m,reason){
 if(!useWebCodecs||!canMSE||!MS.isTypeSupported('video/mp4; codecs="'+m.codec+'"'))return false;
 report('info',reason+'，切换兼容播放器');
 useWebCodecs=false;h264Ok=null;h265Ok=null;teardown();boot();
 refreshCodecProbes();
 return true
}
function armFirstFrameTimer(m){
 clearTimeout(firstFrameTimer);
 firstFrameTimer=setTimeout(()=>{if(!shown){if(tryMSE(m,'低延迟首帧超时'))return;const hint=m.name==='H.265'?'，此浏览器可能不支持硬件 H.265，请改用 H.264':'';report('error',`首帧超时（${useWebCodecs?'WebCodecs':'MSE'}）`);restart('长时间没有画面'+hint,false)}},m.name==='H.265'?15000:12000);
}

// ---------- WebCodecs ----------
let decoder=null,wcConfig=null,wcWaiting=true,wcConfiguring=false,wcPending=[],ctx=null,wcDropped=0,framesDrawn=0,lastDrawAt=0,lastPacketAt=0;
let drawMs=0,drawCount=0,maxQueue=0;
// performance.now() of every chunk handed to the decoder and not yet output, oldest first.
let submitted=[],wcGeneration=0;
function b64(s){return Uint8Array.from(atob(s),c=>c.charCodeAt(0))}
function configureWC(m){
 const config={codec:m.codec,description:b64(m.description),hardwareAcceleration:'prefer-hardware',optimizeForLatency:true};
 teardownWC();const generation=wcGeneration;wcConfiguring=true;armFirstFrameTimer(m);setStatus(`正在解码 ${m.name}…`);
 VideoDecoder.isConfigSupported(config).then(r=>{
  if(generation!==wcGeneration)return;
  if(!r.supported)throw new Error(`不支持 ${m.codec}`);
  report('info',`${navigator.userAgent.slice(0,140)}；WebCodecs ${m.codec} 支持=true`);
  wcConfig=r.config||config;startDecoder();wcConfiguring=false;
  // Start from the newest keyframe that arrived while configuring; older frames are stale.
  let start=-1;wcPending.forEach((u,i)=>{if(u[0]===1)start=i});
  const queued=start<0?[]:wcPending.slice(start);wcPending=[];queued.forEach(onPacketWC);
 }).catch(e=>{
  if(generation!==wcGeneration)return;
  wcConfiguring=false;wcPending=[];
  if(tryMSE(m,'低延迟解码不可用'))return;
  report('error','WebCodecs 不可用：'+e.message);teardown();
  setStatus(m.name==='H.265'?'此浏览器无法播放 H.265。请在 DerPlay 改用 H.264 后重启 CarPlay。':'此浏览器无法解码当前 H.264。请试用 720P、30 FPS，或更新车机浏览器。','bad');
  retryTimer=setTimeout(()=>{retryTimer=0;boot()},15000);
 });
}
function startDecoder(){
 ctx=ctx||view.getContext('2d',{alpha:false});
 decoder=new VideoDecoder({
  output(frame){
   submitted.shift();
   // Draw at once: the compositor shows the newest canvas content at each refresh. Waiting for
   // requestAnimationFrame added a frame of latency and Safari throttles it, dropping frames.
   if(document.hidden){frame.close();wcDropped++;return}
   const t=performance.now();draw(frame);drawMs+=performance.now()-t;drawCount++;
  },
  error(e){report('error','WebCodecs 解码错误：'+e.message);recoverWC()}
 });
 decoder.configure(wcConfig);wcWaiting=true;submitted=[];
}
function draw(f){
 if(view.width!==f.displayWidth||view.height!==f.displayHeight){view.width=f.displayWidth;view.height=f.displayHeight}
 ctx.drawImage(f,0,0);videoStamp=f.timestamp;videoStampAt=performance.now();
 if(clockOffset!==null){const l=(nowUs()+clockOffset-f.timestamp)/1000;if(l>-50&&l<5000)latencies.push(l)}
 f.close();framesDrawn++;lastDrawAt=performance.now();firstFrame();
}
function onPacketWC(u){
 if(u.length<10)return;
 if(wcConfiguring){if(wcPending.length<180)wcPending.push(u);return}
 if(!decoder||decoder.state!=='configured')return;
 const key=u[0]===1,ts=packetTimestamp(u),data=u.subarray(9);
 lastPacketAt=performance.now();
 // A hidden page shows nothing: skip decoding and resume at a keyframe when it is visible again.
 if(document.hidden){wcWaiting=true;wcDropped++;return}
 maxQueue=Math.max(maxQueue,decoder.decodeQueueSize);
 if(wcWaiting){if(!key){wcDropped++;askKey('等待关键帧');return}wcWaiting=false}
 // A real backlog means this device decodes slower than it receives: skip to the next keyframe.
 // Judge by how long the oldest frame has waited, not by queue length: hardware decoders on
 // head units normally keep several frames in flight.
 const waited=submitted.length?performance.now()-submitted[0]:0;
 if(!key&&(waited>P.lagMs||submitted.length>P.queue)){wcWaiting=true;wcDropped++;submitted=[];askKey('解码积压');hitch('解码积压');return}
 try{decoder.decode(new EncodedVideoChunk({type:key?'key':'delta',timestamp:ts,data}));submitted.push(performance.now());bytesIn+=data.byteLength}
 catch(e){report('error','提交解码失败：'+e.message);recoverWC()}
}
function recoverWC(){
 if(!wcConfig)return;
 try{if(decoder&&decoder.state!=='closed')decoder.close()}catch(e){}
 startDecoder();askKey('解码器恢复');
}
function teardownWC(){
 wcGeneration++;
 try{if(decoder&&decoder.state!=='closed')decoder.close()}catch(e){}
 decoder=null;wcConfig=null;wcPending=[];wcConfiguring=false;
 // The canvas keeps the last picture while reconnecting.
}
// Packets keep arriving but nothing is drawn: the decoder is wedged.
setInterval(()=>{
 if(!useWebCodecs||!decoder||document.hidden||!shown)return;
 const now=performance.now();
 if(now-lastPacketAt<1000&&now-lastDrawAt>2000){report('info','WebCodecs 无输出，重建解码器');lastDrawAt=now;recoverWC()}
},500);

// ---------- MSE ----------
let media=null,source=null,objectURL='',mediaTag=null,mediaOpenTimer=0,queue=[],keyTimes=[],nextPts=0,frameSeconds=1/60;
let dropUntilKey=false,jumpOnKey=false,pendingJump=null,lastKeyAt=0,stallSince=0,lastTime=-1,lastQuality=null;
function bootMSE(then){
 try{
  const candidate=media=new MS();
  candidate.addEventListener('sourceopen',()=>{
   if(media!==candidate)return;
   clearTimeout(mediaOpenTimer);then()
  },{once:true});
  if(managedMSE){
   video.disableRemotePlayback=true;
   try{video.srcObject=candidate}catch(e){
    objectURL=URL.createObjectURL(candidate);
    mediaTag=document.createElement('source');mediaTag.type='video/mp4';mediaTag.src=objectURL;
    video.appendChild(mediaTag);video.load()
   }
   video.play().catch(e=>{
    if(media===candidate&&e.name==='NotAllowedError'&&video.paused)startPlayback.hidden=false
   });
   mediaOpenTimer=setTimeout(()=>{
    if(media===candidate&&video.paused)startPlayback.hidden=false
   },1500)
  }else{
   mediaOpenTimer=setTimeout(()=>restart('浏览器未能打开视频播放器'),5000);
   objectURL=URL.createObjectURL(candidate);video.src=objectURL
  }
 }catch(e){restart('无法启动视频播放器：'+e.message)}
}
startPlayback.onclick=()=>{
 if(!media||!video.paused)return;
 video.play().catch(e=>{
  if(!media||e.name==='AbortError')return;
  report('error','无法播放：'+e.message);
  setStatus('无法播放，请点「开始播放」重试','bad')
 })
};
function teardownMSE(){
 clearTimeout(mediaOpenTimer);
 startPlayback.hidden=true;
 source=null;queue=[];keyTimes=[];nextPts=0;dropUntilKey=false;jumpOnKey=false;pendingJump=null;stallSince=0;lastTime=-1;
 if(media){try{if(media.readyState==='open')media.endOfStream()}catch(e){}media=null}
 if(video.srcObject)video.srcObject=null;
 if(mediaTag){mediaTag.remove();mediaTag=null}
 if(objectURL){video.removeAttribute('src');try{video.load()}catch(e){}URL.revokeObjectURL(objectURL);objectURL=''}
}
function formatMSE(m){
 const mime=`video/mp4; codecs="${m.codec}"`,ok=MS.isTypeSupported(mime);
 report('info',`${navigator.userAgent.slice(0,140)}；MSE ${m.codec} 支持=${ok}`);
 if(!ok){
  report('error',`不支持 ${mime}`);holdFrame();teardown();
  setStatus(m.name==='H.265'?'此浏览器不支持 H.265。请在 DerPlay 改用 H.264 后重启 CarPlay。':'此浏览器不支持当前 H.264。请试用 720P、30 FPS，或更新车机浏览器。','bad');
  // Retry slowly: once the iPhone switches codec this page recovers by itself.
  if(!retryTimer)retryTimer=setTimeout(()=>{retryTimer=0;boot()},15000);return}
 try{source=media.addSourceBuffer(mime)}catch(e){restart('无法创建解码器：'+e.message);return}
 source.mode='sequence';frameSeconds=(m.duration||1500)/(m.timescale||90000);
 // A retired SourceBuffer must not pump or restart its replacement.
 const activeSource=source,activeMedia=media;
 source.addEventListener('updateend',()=>{if(source===activeSource&&media===activeMedia)afterUpdate()});
 source.addEventListener('error',()=>{if(source===activeSource&&media===activeMedia)restart('解码缓冲区错误');});
 setStatus(`正在解码 ${m.name}…`);armFirstFrameTimer(m);
}
function onBinaryMSE(u){
 if(u.length<2)return;
 const timed=u[0]===4||u[0]===5;
 if(timed&&u.length<10)return;
 const kind=timed?u[0]-4:u[0],stamp=timed?packetTimestamp(u):null;
 if(dropUntilKey){if(kind===0)return;dropUntilKey=false}
 queue.push({kind,stamp,body:u.subarray(timed?9:1)});pump()}
function trim(force){
 const b=source.buffered;if(!b.length)return false;
 const start=b.start(0),now=video.currentTime;let cut=null;
 // Only cut up to a keyframe that stays in the buffer; everything after it decodes on its own.
 for(const k of keyTimes)if(k<=now-(force?0.05:1))cut=k;
 if(cut===null||cut-start<(force?0.1:4))return false;
 // Half a frame of margin: cut is a float sum and must never land past the IDR's own timestamp.
 source.remove(start,cut-frameSeconds/2);keyTimes=keyTimes.filter(k=>k>=cut);return true;
}
function pump(){
 if(!source||source.updating||!media||media.readyState!=='open')return;
 if(trim(false))return;
 const item=queue.shift();if(!item)return;
 try{
  source.appendBuffer(item.body);bytesIn+=item.body.byteLength;
  if(item.kind===1){keyTimes.push(nextPts);if(keyTimes.length>12)keyTimes.shift();lastKeyAt=performance.now();if(jumpOnKey){pendingJump=nextPts;jumpOnKey=false}}
  if(item.kind!==2){
   if(item.stamp!==null){
    mseAudioClock.set(Math.round(nextPts/frameSeconds),item.stamp);
    if(mseAudioClock.size>2400)mseAudioClock.delete(mseAudioClock.keys().next().value);
   }
   nextPts+=frameSeconds;
  }
 }catch(e){
  if(e.name==='QuotaExceededError'){
   queue.unshift(item);
   // Nothing safe to trim: drop to the next keyframe rather than append frames with missing references.
   if(!trim(true)){const i=queue.findIndex((x,n)=>n>0&&x.kind!==0);queue=i<0?[]:queue.slice(i);if(!queue.length)dropUntilKey=true;askKey('浏览器缓冲区已满');jumpOnKey=true}}
  else restart('写入解码器失败：'+e.message);
 }
}
function afterUpdate(){
 if(pendingJump!==null&&source&&source.buffered.length){const t=pendingJump;pendingJump=null;if(t>video.currentTime+0.1)video.currentTime=t+frameSeconds/2}
 if(video.paused)video.play().catch(e=>{if(managedMSE&&media&&e.name==='NotAllowedError')startPlayback.hidden=false});
 pump();
}
video.addEventListener('loadeddata',firstFrame);
video.addEventListener('playing',()=>{startPlayback.hidden=true;firstFrame();ensureAudioPlayback()});
video.addEventListener('pause',()=>{if(!useWebCodecs)audioStateChanged()});
video.addEventListener('seeking',()=>{
 if(useWebCodecs)return;
 // Keyframe and catch-up seeks retire audio scheduled against the old playhead.
 clearAudioPlaybackQueue();
 audioStateChanged();
});
video.addEventListener('seeked',()=>{if(!useWebCodecs)ensureAudioPlayback()});
video.addEventListener('error',()=>{
 if(useWebCodecs||!media)return;
 const e=video.error,codec=fmt?fmt.name:'视频';
 report('error',`${codec} 解码失败（${e?e.code:'?'} ${e&&e.message?e.message:''}）`);
 const hint=codec==='H.265'?'，可换浏览器或在 App 中改用 H.264':'，可换浏览器或调低分辨率和帧率';
 restart(`${codec} 解码失败${hint}`,false);
});
// Latency and stall control, 4 times per second.
setInterval(()=>{
 if(useWebCodecs||!source||!source.buffered.length)return;
 const b=source.buffered,end=b.end(b.length-1),now=video.currentTime,lag=end-now;
 if(now<b.start(0)-0.01){video.currentTime=b.start(0);return}
 const latest=keyTimes.length?keyTimes[keyTimes.length-1]:null;
 if(lag>P.jump){hitch('延迟过高');if(latest!==null&&latest>now+0.5)video.currentTime=latest+frameSeconds/2;else if(!jumpOnKey){jumpOnKey=true;askKey('延迟过高')}}
 video.playbackRate=lag>P.faster?1.5:lag>P.fast?1.15:1;
 // Playhead stuck although newer frames are buffered: the decoder is wedged.
 if(Math.abs(now-lastTime)<0.001&&lag>0.3&&!document.hidden){
  if(!stallSince)stallSince=performance.now();
  const stuck=performance.now()-stallSince;
  if(stuck>1500&&!jumpOnKey){report('info',`MSE stall: ready=${video.readyState} network=${video.networkState} paused=${video.paused} seeking=${video.seeking} t=${now.toFixed(3)} end=${end.toFixed(3)} ranges=${b.length} updating=${source.updating} queued=${queue.length} received=${received}`);video.play().catch(()=>{});jumpOnKey=true;askKey('播放停滞');hitch('播放停滞')}
  if(stuck>6000){stallSince=0;restart('播放停滞')}
 }else stallSince=0;
 lastTime=now;
 // CarPlay sends one IDR per session: ask for a fresh one now and then so old data can be trimmed.
 if(performance.now()-lastKeyAt>20000&&end-b.start(0)>25){lastKeyAt=performance.now();askKey('定期刷新缓冲')}
},250);

// ---------- stats ----------
let lastStatsAt=performance.now(),lastDrawn=0,settingsStatsTick=0;
setInterval(()=>{
 const t=performance.now(),dt=(t-lastStatsAt)/1000;lastStatsAt=t;
 let lines;
 if(useWebCodecs){
  const sorted=latencies.slice().sort((a,b)=>a-b),p=q=>sorted.length?sorted[Math.min(sorted.length-1,Math.floor(q*sorted.length))].toFixed(0):'-';
  lines=[`${connectionProtocol} · ${fmt?fmt.name+' '+fmt.codec:'-'} · 性能 ${perfMode}`,`显示 ${((framesDrawn-lastDrawn)/dt).toFixed(0)} fps · 跳过 ${wcDropped} · 解码队列最大 ${maxQueue} · 卡顿 ${hitches.length}/30s`,
   `画面延迟 中位 ${p(0.5)} ms · P95 ${p(0.95)} ms · 绘制 ${drawCount?(drawMs/drawCount).toFixed(1):'-'} ms · RTT ${bestRtt<Infinity?(bestRtt/1000).toFixed(0):'-'} ms`,`码率 ${(bytesIn*8/dt/1e6).toFixed(1)} Mbps`];
  lastDrawn=framesDrawn;wcDropped=0;drawMs=0;drawCount=0;maxQueue=0;
 }else{
  const q=video.getVideoPlaybackQuality?video.getVideoPlaybackQuality():null;
  let fps='-',drop='-';if(q&&lastQuality){fps=((q.totalVideoFrames-lastQuality.totalVideoFrames)/dt).toFixed(0);drop=q.droppedVideoFrames-lastQuality.droppedVideoFrames}lastQuality=q;
  const b=source&&source.buffered.length?source.buffered:null,lag=b?Math.max(0,b.end(b.length-1)-video.currentTime):0,span=b?b.end(b.length-1)-b.start(0):0;
  lines=[`${connectionProtocol} · ${fmt?fmt.name+' '+fmt.codec:'-'} · 性能 ${perfMode}`,`显示 ${fps} fps · 丢帧 ${drop}`,`缓冲延迟 ${(lag*1000).toFixed(0)} ms · 倍速 ${video.playbackRate}`,`码率 ${(bytesIn*8/dt/1e6).toFixed(1)} Mbps · 缓存 ${span.toFixed(1)} s`];
 }
 const audio=audioStats();
 if(++settingsStatsTick%5===0)send({type:'playerStats',text:[label.textContent,...lines,...audio,`Received ${received} · Hidden ${document.hidden}`].join('\n').slice(0,2000)});
 statsEl.textContent=lines.concat(audio).join('\n');bytesIn=0;latencies=[];
 // ?debug=1 mirrors the stats into the iPhone log every 5 s.
 if(debug&&++debugTick%5===0){
  report('info',lines.join(' | ')+` | 收=${received} 隐藏=${document.hidden}`);
  if(audio.length)report('info',audio.join(' | '));
 }
},1000);

// ---------- input ----------
const fingers=new Map();let nextFingerId=0;
let touchPictureReady=false;
function picture(){
 if(!touchPictureReady||!shown||!hold.hidden)return null;
 const el=useWebCodecs?view:video,r=el.getBoundingClientRect();
 const vw=useWebCodecs?view.width:video.videoWidth,vh=useWebCodecs?view.height:video.videoHeight;
 if(el.hidden||!Number.isFinite(vw)||!Number.isFinite(vh)||vw<=0||vh<=0||r.width<=0||r.height<=0)return null;
 const s=Math.min(r.width/vw,r.height/vh),w=vw*s,h=vh*s;
 return{x0:r.left+(r.width-w)/2,y0:r.top+(r.height-h)/2,w,h}
}
function clearBrowserTouches(){
 if(!fingers.size)return;
 fingers.forEach(f=>{if(f.dot)f.dot.remove()});fingers.clear();send({type:'touches',points:[]})
}
function sendFingers(){
 if(!fingers.size){send({type:'touches',points:[]});return}
 const p=picture(),points=[];
 if(!p){clearBrowserTouches();return}
 for(const f of fingers.values())points.push({id:f.id,x:Math.max(0,Math.min(1,(f.cx-p.x0)/p.w)),y:Math.max(0,Math.min(1,(f.cy-p.y0)/p.h))});
 send({type:'touches',points});
}
touchLayer.addEventListener('pointerdown',e=>{
 const p=picture();
 if(fingers.size>=10||!p||e.clientX<p.x0||e.clientX>p.x0+p.w||e.clientY<p.y0||e.clientY>p.y0+p.h)return;
 try{touchLayer.setPointerCapture(e.pointerId)}catch(_){}
 const f={id:nextFingerId,cx:e.clientX,cy:e.clientY,dot:null};nextFingerId=(nextFingerId+1)&255;
 if(showTouches){f.dot=document.createElement('div');f.dot.className='tp';document.body.appendChild(f.dot);moveDot(f)}
 fingers.set(e.pointerId,f);
 sendFingers();e.preventDefault();wake();
});
function moveDot(f){if(f.dot){f.dot.style.left=f.cx+'px';f.dot.style.top=f.cy+'px'}}
touchLayer.addEventListener('pointermove',e=>{const f=fingers.get(e.pointerId);if(!f)return;f.cx=e.clientX;f.cy=e.clientY;moveDot(f);sendFingers()});
function lift(e){const f=fingers.get(e.pointerId);if(!f)return;if(f.dot)f.dot.remove();fingers.delete(e.pointerId);sendFingers()}
['pointerup','pointercancel','lostpointercapture'].forEach(n=>touchLayer.addEventListener(n,lift));
touchLayer.addEventListener('contextmenu',e=>e.preventDefault());
document.addEventListener('mousemove',wake);
document.addEventListener('visibilitychange',()=>{
 ensureAudioPlayback();
 if(document.hidden)clearBrowserTouches();
 if(!document.hidden)recoverForeground();
});
let lastForegroundRecovery=-Infinity;
function recoverForeground(){
 if(document.hidden)return;
 ensureAudioPlayback();
 const now=performance.now();
 if(now-lastForegroundRecovery<500)return;
 lastForegroundRecovery=now;
 if(retryTimer){clearTimeout(retryTimer);retryTimer=0;boot();return}
 if(!ws||ws.readyState>1||now-lastSocketMessageAt>30000){restart('连接已断开',false);return}
 if(ws.readyState!==1)return;
 // A suspended tab must get a fresh heartbeat/format grace period on resume.
 lastSocketMessageAt=now;
 if(readyAt&&!fmt)readyAt=now;
 ping();
 if(useWebCodecs&&decoder)wcWaiting=true;
 if(!useWebCodecs&&media){video.play().catch(()=>{});jumpOnKey=true;}
 if(fmt)askKey('页面回到前台');
}
window.addEventListener('pageshow',recoverForeground);
window.addEventListener('focus',recoverForeground);
$('#full').onclick=()=>{
 const d=document.documentElement;
 const active=document.fullscreenElement||document.webkitFullscreenElement;
 if(active){(document.exitFullscreen||document.webkitExitFullscreen||(()=>{})).call(document)}
 else {(d.requestFullscreen||d.webkitRequestFullscreen||(()=>{})).call(d)}
};
function isFullscreen(){return !!(document.fullscreenElement||document.webkitFullscreenElement)}
function fullscreenChanged(){
 const full=isFullscreen();document.body.classList.toggle('fullscreen',full);
 $('#full').querySelector('path').setAttribute('d',full?'M20 4l-6 6m0-5v5h5M4 20l6-6m-5 0h5v5':'M14 10l6-6m-5 0h5v5M10 14l-6 6m0-5v5h5');
 $('#full').setAttribute('aria-label',full?'退出全屏':'全屏');
 $('#full').setAttribute('title',full?'退出全屏':'全屏');wake()
}
document.addEventListener('fullscreenchange',fullscreenChanged);
document.addEventListener('webkitfullscreenchange',fullscreenChanged);
statsEl.hidden=true;
if(!canWebCodecs&&location.protocol==='https:')report('info','HTTPS 页面但浏览器没有 WebCodecs，使用 MSE');

// ---------- screen report ----------
// Pixel size, refresh rate and reported H.265 decoding support, so CarWithin can size CarPlay to this
// screen. Sent on connect and again when the window settles after a resize (fullscreen, split).
let refreshHz=0,h264Ok=null,h265Ok=null,aacOk=null,resizeTimer=0,refreshFrame=null;
// Initial capability report combines codec and refresh results. A hidden or
// throttled page may report unknown Hz after a bounded wait; never invent a rate.
let initialRefreshPending=!document.hidden,initialRefreshTimer=null;
function finishInitialRefresh(){
 initialRefreshPending=false;
 if(initialRefreshTimer!==null){clearTimeout(initialRefreshTimer);initialRefreshTimer=null}
}
function measureRefresh(){
 if(refreshFrame!==null){cancelAnimationFrame(refreshFrame);refreshFrame=null}
 if(document.hidden){if(initialRefreshPending){finishInitialRefresh();sendDisplay()}return}
 let n=0,t0=null;
 const step=t=>{
  refreshFrame=null;
  if(document.hidden)return;
  if(t0===null)t0=t;n++;
  if(t-t0<1000){refreshFrame=requestAnimationFrame(step);return}
  refreshHz=Math.round((n-1)*1000/(t-t0));finishInitialRefresh();sendDisplay()};
 refreshFrame=requestAnimationFrame(step);
}
async function probeH265(){return probeCodec('hvc1.1.6.L123.B0')}
async function probeH264(){return probeCodec('avc1.42E01F')}
async function probeCodec(c){
 let negative=false;
 try{if(useWebCodecs&&typeof VideoDecoder.isConfigSupported==='function'){const r=await VideoDecoder.isConfigSupported({codec:c,hardwareAcceleration:'prefer-hardware'});if(r.supported===true)return true;if(r.supported===false)negative=true}}catch(e){}
 try{if(MS&&typeof MS.isTypeSupported==='function'){const r=MS.isTypeSupported(`video/mp4; codecs="${c}"`);if(r===true)return true;if(r===false)negative=true}}catch(e){}
 return negative?false:null;
}
async function probeAAC(){
 try{
  if(typeof AudioDecoder==='undefined'||typeof AudioDecoder.isConfigSupported!=='function')return null;
  const r=await AudioDecoder.isConfigSupported({codec:'mp4a.40.2',sampleRate:48000,numberOfChannels:2,description:new Uint8Array([0x11,0x90])});
  return typeof r.supported==='boolean'?r.supported:null;
 }catch(e){return null}
}
let codecProbeGeneration=0,codecProbePending=true;
function refreshCodecProbes(){
 const generation=++codecProbeGeneration;
 codecProbePending=true;h264Ok=null;h265Ok=null;aacOk=null;
 probeAAC().then(value=>{if(generation!==codecProbeGeneration)return;aacOk=value;sendDisplay()});
 Promise.all([probeH264(),probeH265()]).then(([avc,hevc])=>{if(generation!==codecProbeGeneration)return;h264Ok=avc;h265Ok=hevc;codecProbePending=false;sendDisplay()});
}
function audioRouteReport(){
 if(!audioContext)return {};
 const rate=audioContext.sampleRate, channels=audioContext.destination.maxChannelCount, current=audioContext.destination.channelCount;
 return {pcmFloat32:typeof audioContext.createBuffer==='function',audioRate:Number.isFinite(rate)&&rate>0?rate:null,audioMaxChannels:Number.isInteger(channels)&&channels>0?channels:null,audioCurrentChannels:Number.isInteger(current)&&current>0?current:null};
}
function sendDisplay(){
 if(initialRefreshPending)return;
 if(!receiverReady||!ws||ws.readyState!==1||codecProbePending)return;
 const dpr=window.devicePixelRatio||1;
 send({type:'display',...audioRouteReport(),w:Math.round(innerWidth*dpr),h:Math.round(innerHeight*dpr),dpr,
  sw:Math.round(screen.width*dpr),sh:Math.round(screen.height*dpr),hz:refreshHz,h264:h264Ok,h265:h265Ok,aac:aacOk,
  fullscreen:isFullscreen(),ua:navigator.userAgent.slice(0,160)});
}
if(initialRefreshPending)initialRefreshTimer=setTimeout(()=>{finishInitialRefresh();sendDisplay()},1500);
refreshCodecProbes();
measureRefresh();
document.addEventListener('visibilitychange',measureRefresh);
// Collapse a resize drag into one final display report, including fullscreen transitions.
function queueDisplayReport(){clearTimeout(resizeTimer);resizeTimer=setTimeout(sendDisplay,350)}
window.addEventListener('resize',queueDisplayReport);
document.addEventListener('fullscreenchange',queueDisplayReport);
document.addEventListener('webkitfullscreenchange',queueDisplayReport);
boot();
</script></body></html>
"""#.utf8)
}

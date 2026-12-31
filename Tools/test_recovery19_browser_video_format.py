#!/usr/bin/env python3
"""Production Annex-B/MP4 formatting and same-codec client retirement.
Network endpoints are recording fixtures. Real FFmpeg encodes and decodes the samples.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
actual = src[src.index('    private func appendOnQueue('):src.index('    private var hasFreshBrowserGOP:')]
frame_source = src[src.index('    private struct Frame {'):src.index('    /// Simultaneous viewers')] .replace('private struct Frame', 'struct Frame')
fixture = r'''
import Foundation
#if !canImport(CoreMedia)
extension VideoParameterSets { func encodedPresentationDimensions() -> CGSize? { nil } }
#endif
struct OutputPictureSnapshot { struct Format { let codec: String; let width: Int?; let height: Int? } }
final class Client {
    enum Mode { case request, raw, webSocket }
    let id = UUID(), mode: Mode, streamStarted: Bool, waitingForIDR: Bool
    init(_ mode: Mode, active: Bool) { self.mode=mode; streamStarted=active && mode == .webSocket; waitingForIDR = !active }
}
final class Host {
 // FRAME
    struct Diagnostics {
        enum Kind { case invalidInput, adaptation }
        func drop(_ kind: Kind) {}
        func record(_ kind: Kind, seconds: Double) {}
    }
    let width=320, height=240, fps=30, maximumGOPBytes=12*1024*1024
    var parameters=VideoParameterSets(codec:.h264), format:FragmentedMP4.Format?, decoderRecord:Data?
    var gop:[Frame]=[], gopBytes=0, clients:[UUID:Client]=[:], closed:[UUID]=[], deliveries:[UUID:Int]=[:]
    var observedPictureFormat: OutputPictureSnapshot.Format?
    var lastPictureUs:UInt64?, reportedStaleBrowserSource=false
    var onLog:((String)->Void)?, onKeyframeRequest:((String)->Void)?
    let videoDiagnostics=Diagnostics()
    static func nowUs()->UInt64 { DispatchTime.now().uptimeNanoseconds/1000 }
    func close(_ c:Client, reason:String?){closed.append(c.id);clients.removeValue(forKey:c.id)}
    func deliver(_ f:Frame,to c:Client,rawSample:inout Data?){deliveries[c.id,default:0]+=1}
    func add(_ mode:Client.Mode,active:Bool)->Client { let c=Client(mode,active:active);clients[c.id]=c;return c }
    func append(_ bytes:Data){appendOnQueue(bytes,codec:.h264,arrivalUs:Self.nowUs())}
    // ACTUAL
}
func accessUnits(_ path:String)throws->[Data] {
    var frames:[Data]=[], current=Data()
    for unit in try AnnexB.units(in:Data(contentsOf:URL(fileURLWithPath:path))) {
        if VideoCodec.h264.nalType(unit)==9 && !current.isEmpty { frames.append(current);current=Data() }
        current.append(contentsOf:[0,0,0,1]);current.append(unit)
    }
    if !current.isEmpty { frames.append(current) };return frames
}
@main struct Main {
    static func main() throws {
        let a=try accessUnits(CommandLine.arguments[1]), b=try accessUnits(CommandLine.arguments[2])
        precondition(a.count==12 && b.count==12)
        let host=Host();let raw=host.add(.raw,active:true), ws=host.add(.webSocket,active:true)
        let rawWaiting=host.add(.raw,active:false), wsWaiting=host.add(.webSocket,active:false), http=host.add(.request,active:false)
        // Establish actual previous format before simulating already-started consumers.
        host.clients.removeAll();host.append(a[0]);let old=host.parameters
        for c in [raw,ws,rawWaiting,wsWaiting,http] {host.clients[c.id]=c}
        host.append(a[0]);precondition(host.closed.isEmpty,"identical headers must not retire viewers")
        host.append(a[1]);precondition(host.closed.isEmpty,"ordinary dependent frame must not retire viewers")
        let oldRawCount=host.deliveries[raw.id],oldWSCount=host.deliveries[ws.id]
        host.append(b[0]);precondition(old != host.parameters,"fixture must change actual parameter sets")
        precondition(Set(host.closed)==Set([raw.id,ws.id]),"active raw and WebSocket must both retire on same-codec configuration change")
        precondition(host.deliveries[raw.id]==oldRawCount && host.deliveries[ws.id]==oldWSCount,"retired viewer received replacement frame")
        precondition(Set(host.clients.keys)==Set([rawWaiting.id,wsWaiting.id,http.id]),"waiting viewers and HTTP requests must survive")
        precondition(host.gop.count==1 && host.gop[0].keyframe,"replacement GOP must not contain old pictures")
        // Raw can be active even if fMP4 format was unavailable; no old format string is needed to retire it.
        let noFormat=Host();noFormat.append(a[0]);noFormat.format=nil
        let r=noFormat.add(.raw,active:true), waiting=noFormat.add(.raw,active:false)
        noFormat.append(b[0]);precondition(noFormat.closed==[r.id] && noFormat.clients[waiting.id] != nil)
        // Produce fMP4 directly from the actual production Frame.sample and MP4 writer.
        for (index,frames) in [a,b].enumerated() {
            let mux=Host();var mp4=Data(), sequence:UInt32=1, decode:UInt64=0
            for bytes in frames {
                mux.append(bytes);guard let format=mux.format,let frame=mux.gop.last else {fatalError("missing sample")}
                if sequence==1 {mp4.append(format.initializationSegment)}
                mp4.append(FragmentedMP4.fragment(sequence:sequence,decodeTime:decode,duration:format.sampleDuration,accessUnit:frame.sample,keyframe:frame.keyframe))
                sequence+=1;decode+=UInt64(format.sampleDuration)
            }
            try mp4.write(to:URL(fileURLWithPath:CommandLine.arguments[3]+"/\(index).mp4"))
        }
        print("PASS: same-codec parameter replacement retires active raw/WebSocket, preserves waiting clients, prevents stale delivery; raw-only format failure covered")
    }
}
'''

def run(*args):
    return subprocess.check_output([str(a) for a in args],text=True)

def hashes(path):
    return [x.rsplit(',',1)[-1].strip() for x in run('ffmpeg','-v','error','-i',path,'-f','framemd5','-').splitlines() if x and not x.startswith('#')]

with tempfile.TemporaryDirectory() as d:
    p=Path(d); inputs=[]
    for i,profile in enumerate(('baseline','main')):
        path=p/f'{i}.h264';inputs.append(path)
        run('ffmpeg','-v','error','-f','lavfi','-i','testsrc2=size=320x240:rate=30','-frames:v','12','-c:v','libx264','-threads','1','-profile:v',profile,'-x264-params','aud=1:keyint=6:scenecut=0:repeat-headers=1:bframes=0','-f','h264',path)
    (p/'Main.swift').write_text(fixture.replace('// FRAME',frame_source).replace('// ACTUAL',actual))
    core=root/'Sources/DerPlayProtocolCore'
    run('swiftc','-parse-as-library','-swift-version','5','-warnings-as-errors',*[core/f'{n}.swift' for n in ('Binary','VideoCodec','AnnexB','Localization')],root/'App/DerPlay/Outputs/Browser/FragmentedMP4.swift',p/'Main.swift','-o',p/'test')
    print(run(p/'test',*inputs,p),end='')
    for i,path in enumerate(inputs):
        orig,mp4=hashes(path),hashes(p/f'{i}.mp4')
        assert len(orig)==len(mp4)==12 and orig==mp4, (i,len(orig),len(mp4))
        print(f'PASS: H.264 {("baseline","main")[i]} 12 fMP4 frames decode to identical pixels')
    # Browser runtime validation is separate from native iPhone selection or LAN I/O.
    # The actual page parser, SourceBuffer submission and updateend chain run with
    # a real MediaSource and video element; status/retry UI is a recording fixture.
    import base64
    import shutil
    from playwright.sync_api import sync_playwright
    chrome=shutil.which('chromium')
    if not chrome:
        raise SystemExit('Chromium unavailable; no MSE runtime result')
    packets=[]
    for i in range(2):
        data=(p/f'{i}.mp4').read_bytes(); avcc=data.index(b'avcC')+4
        codec='avc1.'+data[avcc+1:avcc+4].hex()
        boxes=[]; offset=0
        while offset<len(data):
            length=int.from_bytes(data[offset:offset+4],'big')
            assert length>=8 and offset+length<=len(data)
            boxes.append(data[offset:offset+length]);offset+=length
        assert [x[4:8] for x in boxes[:2]]==[b'ftyp',b'moov'] and len(boxes)==26
        payloads=[b'\x02'+b''.join(boxes[:2])]
        for j in range(12):
            # Both timed and untimed actual packet forms.
            key=j%6==0; fragment=b''.join(boxes[2+j*2:4+j*2])
            if j%2==0:
                payloads.append(bytes([5 if key else 4])+(1_000_000+j*33_333).to_bytes(8,'big')+fragment)
            else:
                payloads.append(bytes([1 if key else 0])+fragment)
        packets.append({'codec':codec,'packets':[base64.b64encode(x).decode() for x in payloads]})
    preamble=r'''
const MS=MediaSource,media=new MS(),video=document.createElement('video');
video.muted=true;document.body.append(video);video.src=URL.createObjectURL(media);
let source=null,queue=[],keyTimes=[],nextPts=0,frameSeconds=1/60,dropUntilKey=false,jumpOnKey=false,pendingJump=null,lastKeyAt=0,bytesIn=0,retryTimer=0;
const mseAudioClock=new Map(),managedMSE=false,startPlayback={hidden:true};
const report=(level,msg)=>{if(level==='error')throw Error(msg)},setStatus=()=>{},armFirstFrameTimer=()=>{},holdFrame=()=>{},teardown=()=>{},boot=()=>{},askKey=()=>{throw Error('unexpected key request')},restart=reason=>{throw Error(reason)};
const packetTimestamp=u=>Number(new DataView(u.buffer,u.byteOffset,u.byteLength).getBigUint64(1));
'''
    checks=r'''
try {
 await new Promise(resolve=>media.addEventListener('sourceopen',resolve,{once:true}));
 formatMSE({codec:arg.codec,name:'H.264',duration:4620,timescale:138600});
 for(const p of arg.packets)onBinaryMSE(Uint8Array.from(atob(p),x=>x.charCodeAt(0)));
 const end=performance.now()+8000;
 while((queue.length||source.updating||video.readyState<2)&&performance.now()<end)await new Promise(r=>setTimeout(r,20));
 if(queue.length||source.updating||video.readyState<2||video.error)throw Error('MSE did not decode: '+JSON.stringify({pending:queue.length,ready:video.readyState,error:video.error?.message}));
 if(video.videoWidth!==320||video.videoHeight!==240||keyTimes.length!==2||mseAudioClock.size!==6||Math.abs(nextPts-0.4)>1e-6)throw Error('MSE format or packet accounting mismatch');
 media.endOfStream();
 await video.play();
 while(video.currentTime<0.25&&performance.now()<end)await new Promise(r=>setTimeout(r,20));
 const decoded=video.getVideoPlaybackQuality().totalVideoFrames;
 if(decoded<2||video.currentTime<0.25||video.error)throw Error('MSE playback did not advance');
 return {codec:arg.codec,decoded,currentTime:video.currentTime,bytesIn,timed:mseAudioClock.size};
}finally{video.pause();URL.revokeObjectURL(video.src);video.removeAttribute('src');video.load();video.remove()}
'''
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=chrome,headless=True,args=['--disable-dev-shm-usage'])
        try:
            page=browser.new_page()
            for name in ('App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
                text=(root/name).read_text()
                code=text[text.index('function formatMSE(m){'):text.index("video.addEventListener('loadeddata',firstFrame)")]
                for arg in packets:
                    result=page.evaluate('(async(arg)=>{'+preamble+code+checks+'})',arg)
                    print(name,'actual Chromium MSE playback',result,flush=True)
        finally:
            browser.close()

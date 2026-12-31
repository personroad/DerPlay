#!/usr/bin/env python3
"""Real HEVC Main/Main10, native configuration parser and browser sample mux.
Apple display and network I/O are NOT tested. Chromium probes its actual codecs.
"""
from pathlib import Path
import subprocess, tempfile, json, shutil
root=Path(__file__).resolve().parents[1]
s=(root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
body=s[s.index('    private func appendOnQueue('):s.index('    private var hasFreshBrowserGOP:')]
native=(root/'Sources/DerPlayProtocolCore/ScreenStream.swift').read_text()
parser='enum NativeConfiguration {\n'+native[native.index('    static func configuration('):]
frame_source = s[s.index('    private struct Frame {'):s.index('    /// Simultaneous viewers')] .replace('private struct Frame', 'struct Frame')
fixture=r'''
import Foundation
#if !canImport(CoreMedia)
extension VideoParameterSets { func encodedPresentationDimensions() -> CGSize? { nil } }
#endif
struct OutputPictureSnapshot { struct Format { let codec: String; let width: Int?; let height: Int? } }
final class Client {
 enum Mode {case request,raw,webSocket}
 let id=UUID(),mode:Mode,streamStarted:Bool,waitingForIDR:Bool
 init(_ mode:Mode){self.mode=mode;streamStarted=mode == .webSocket;waitingForIDR=false}
}
final class Host {
 // FRAME
 struct Diagnostics {enum Kind {case invalidInput,adaptation};func drop(_ kind:Kind){};func record(_ kind:Kind,seconds:Double){}}
 let width=320,height=240,fps=30,maximumGOPBytes=12*1024*1024
 var parameters=VideoParameterSets(codec:.h264),format:FragmentedMP4.Format?,decoderRecord:Data?,gop=[Frame](),gopBytes=0,clients=[UUID:Client](),closed=[UUID]()
 var observedPictureFormat: OutputPictureSnapshot.Format?
 var lastPictureUs:UInt64?,reportedStaleBrowserSource=false,onLog:((String)->Void)?,onKeyframeRequest:((String)->Void)?
 let videoDiagnostics=Diagnostics()
 static func nowUs()->UInt64{DispatchTime.now().uptimeNanoseconds/1000}
 func close(_ c:Client,reason:String?){clients.removeValue(forKey:c.id);closed.append(c.id)}
 func deliver(_ frame:Frame,to client:Client,rawSample:inout Data?){}
 func append(_ bytes:Data,codec:VideoCodec){appendOnQueue(bytes,codec:codec,arrivalUs:Self.nowUs())}
 // ACTUAL
}
func annex(_ units:[Data])->Data{units.reduce(into:Data()){$0.append(contentsOf:[0,0,0,1]);$0.append($1)}}
func pictures(_ path:String)throws->[[Data]]{
 var frames=[[Data]](),current=[Data]()
 for unit in try AnnexB.units(in:Data(contentsOf:URL(fileURLWithPath:path))){
  if VideoCodec.h265.nalType(unit)==35 && !current.isEmpty {frames.append(current);current=[]};current.append(unit)
 }
 if !current.isEmpty{frames.append(current)};return frames
}
@main struct Main{
 static func main()throws{
  let host=Host()
  for i in 0..<2{
   let units=try pictures(CommandLine.arguments[1+i]);precondition(units.count==12)
   var mp4=Data(),sequence:UInt32=1,decode:UInt64=0
   for unit in units{
    host.append(annex(unit),codec:.h265)
    guard let format=host.format,let frame=host.gop.last else{fatalError("missing HEVC sample")}
    if sequence==1{
     let record=try host.parameters.decoderConfigurationRecord();precondition(host.parameters.isComplete && host.parameters.ordered.count==3)
     for bytes in [record,Data("hvcC".utf8)+record]{
      let parsed=try NativeConfiguration.configuration(bytes);precondition(parsed.0 == .h265 && parsed.1 == annex(host.parameters.ordered))
     }
     do{_ = try NativeConfiguration.configuration(Data("hvcC".utf8)+record.prefix(22));fatalError("truncated config accepted")}catch{}
     precondition(format.codecString.hasPrefix(i==0 ? "hvc1.1.":"hvc1.2."))
     precondition(host.parameters.summary.contains(i==0 ? "8-bit":"10-bit"))
     mp4.append(format.initializationSegment)
     if i==1{precondition(host.closed.count==2,"old active raw/WS must retire on Main to Main10 change")}
     print("codec=\(format.codecString) \(host.parameters.summary)")
    }
    let expected=unit.filter{VideoCodec.h265.parameterSet($0)==nil};let lengthPrefixed=try AnnexB.lengthPrefixed(expected)
    precondition(frame.sample==lengthPrefixed && frame.rawAnnexB()==annex(expected))
    precondition(frame.keyframe == ((sequence-1)%6==0))
    mp4.append(FragmentedMP4.fragment(sequence:sequence,decodeTime:decode,duration:format.sampleDuration,accessUnit:frame.sample,keyframe:frame.keyframe))
    decode+=UInt64(format.sampleDuration);sequence+=1
   }
   try mp4.write(to:URL(fileURLWithPath:CommandLine.arguments[3]+"/\(i).mp4"))
   if i==0{for mode in [Client.Mode.raw,.webSocket]{let c=Client(mode);host.clients[c.id]=c}}
  }
 }
}
'''.replace('// FRAME',frame_source).replace('// ACTUAL',body)+parser

def run(*args):return subprocess.check_output([str(x) for x in args],text=True)
def hashes(p):return [x.rsplit(',',1)[-1].strip() for x in run('ffmpeg','-v','error','-i',p,'-f','framemd5','-').splitlines() if x and not x.startswith('#')]
with tempfile.TemporaryDirectory() as d:
 p=Path(d);inputs=[]
 for i,(profile,pix) in enumerate([('main','yuv420p'),('main10','yuv420p10le')]):
  path=p/f'{i}.hevc';inputs.append(path)
  run('ffmpeg','-v','error','-filter_threads','1','-f','lavfi','-i','testsrc2=size=320x240:rate=30','-frames:v','12','-pix_fmt',pix,'-c:v','libx265','-threads','1','-profile:v',profile,'-x265-params','pools=1:frame-threads=1:log-level=error:aud=1:keyint=6:min-keyint=6:scenecut=0:repeat-headers=1:bframes=0:open-gop=0','-f','hevc',path)
 (p/'Main.swift').write_text(fixture);core=root/'Sources/DerPlayProtocolCore'
 run('swiftc','-parse-as-library','-swift-version','5','-warnings-as-errors',*[core/f'{n}.swift' for n in ('Binary','VideoCodec','AnnexB','Localization')],root/'App/DerPlay/Outputs/Browser/FragmentedMP4.swift',p/'Main.swift','-o',p/'test')
 output=run(p/'test',*inputs,p);print(output,end='')
 codecs=[line.split()[0][6:] for line in output.splitlines() if line.startswith('codec=')]
 for i,path in enumerate(inputs):
  a,b=hashes(path),hashes(p/f'{i}.mp4');assert len(a)==len(b)==12 and a==b
  print(f'PASS HEVC {("Main","Main10")[i]} actual native config parser + browser fMP4: 12 frames identical')
 # Real browser checks actual codec support, not a fake HEVC decoder.
 from playwright.sync_api import sync_playwright
 chrome=shutil.which('chromium');assert chrome,'Chromium unavailable'
 with sync_playwright() as pw:
  browser=pw.chromium.launch(executable_path=chrome,headless=True,args=['--disable-dev-shm-usage'])
  try:
   page=browser.new_page()
   for name in ('App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    text=(root/name).read_text();probe=text[text.index('async function probeH265()'):text.index('async function probeAAC()')]
    format_fn=text[text.index('function formatMSE(m){'):text.index('function onBinaryMSE(u){')]
    for codec in codecs:
     result=page.evaluate('(async(codec)=>{'+r'''
const MS=MediaSource, useWebCodecs=false;
let reports=[],status=[],retired=0,held=0,retryTimer=0,retryDelay=0,created=0;
const report=(...x)=>reports.push(x),setStatus=(...x)=>status.push(x),holdFrame=()=>held++,teardown=()=>retired++,boot=()=>{},restart=()=>{throw Error('unexpected restart')};
const setTimeout=(f,n)=>{retryDelay=n;return 1};
const media={addSourceBuffer:()=>{created++;throw Error('supported codec requires separate playback test')}};
'''+probe+format_fn+r'''
const supported=await probeCodec(codec), baseline=await probeH265();
if(!supported){formatMSE({codec,name:'H.265'});formatMSE({codec,name:'H.265'});
 if(created||retired!==2||held!==2||status.length!==2||status.some(x=>x[1]!=='bad')||retryDelay!==15000||reports.filter(x=>x[0]==='error').length!==2)throw Error('unsupported codec compatibility path');}
return {codec,supported,baseline,webCodecs:typeof VideoDecoder,retired,retryDelay};})''',codec)
     print(name,json.dumps(result,ensure_ascii=False))
  finally:browser.close()

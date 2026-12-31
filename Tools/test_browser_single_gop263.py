#!/usr/bin/env python3
"""Compile actual browser Frame, cache, replay and delivery code with recording transport.
Real H264/H265 encodes and decoded pixel equality; no Apple network/device claim.
"""
from pathlib import Path
import re, subprocess, tempfile, sys
R=Path(__file__).resolve().parents[1]
s=(R/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
frame=s[s.index('    private struct Frame {'):s.index('    /// Simultaneous viewers')].replace('private struct Frame','struct Frame')
body=s[s.index('    private func appendOnQueue('):s.index('    // MARK: Output')]
limit=re.search(r'private let maximumGOPBytes = (.*)',s)[1]
flow=(R/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionOutputFlow.swift').read_text()+(R/'Modules/DerPlayCore/Sources/DerPlayCore/ViewerOutputFlow.swift').read_text().replace('import DerPlayIntegrationContracts','')
fixture=r'''
import Foundation
#if !canImport(CoreMedia)
extension VideoParameterSets { func encodedPresentationDimensions() -> CGSize? { nil } }
#endif
struct OutputPictureSnapshot { struct Format { let codec: String; let width: Int?; let height: Int? } }
enum BrowserReceiverPage { static let version = "fixture" }
final class Client {
 enum Mode {case request,raw,webSocket}
 let id=UUID(),mode:Mode,peer="fixture"
 var streamStarted=false,waitingForIDR=true,browserReady=true,webCodecs=false,usesAudioClock=false
 var fragmentSequence:UInt32=1,decodeTime:UInt64=0,flow=ViewerOutputFlow()
 var packets=[Data](), headers=[Data](), messages=[[String:Any]]()
 init(_ mode:Mode,web:Bool=false){self.mode=mode;webCodecs=web}
}
final class Host {
 // FRAME
 struct Diagnostics {enum Kind {case invalidInput,adaptation,waitingForKeyframe,writeBacklog};func drop(_ kind:Kind){};func record(_ kind:Kind,seconds:Double){}}
 let width=320,height=240,fps=30,maximumGOPBytes=LIMIT,maximumReplayFrames=45
 let queue=DispatchQueue(label:"fixture"),generation=UUID(),videoDiagnostics=Diagnostics()
 var parameters=VideoParameterSets(codec:.h264),format:FragmentedMP4.Format?,decoderRecord:Data?,gop=[Frame](),gopBytes=0,clients=[UUID:Client](),closed=[UUID]()
 var observedPictureFormat: OutputPictureSnapshot.Format?
 var lastPictureUs:UInt64?,reportedStaleBrowserSource=false,onLog:((String)->Void)?,onKeyframeRequest:((String)->Void)?,onStaleBrowserSource:(()->Void)?
 var viewerCount:Int {clients.count}
 static func nowUs()->UInt64{DispatchTime.now().uptimeNanoseconds/1000}
 func close(_ c:Client,reason:String?){clients.removeValue(forKey:c.id);closed.append(c.id)}
 func refreshAudioDemand(){};func report(_ text:String){}
 func send(_ data:Data,to c:Client,videoPicture:Bool,pictureFormat:OutputPictureSnapshot.Format?){c.packets.append(data)}
 func sendJSON(_ message:[String:Any],to c:Client){c.messages.append(message)}
 func sendWebSocket(_ header:Data,payload:Data,opcode:UInt8,to c:Client,videoPicture:Bool=false,pictureFormat:OutputPictureSnapshot.Format?=nil){c.headers.append(header);c.packets.append(payload)}
 func add(_ c:Client,replay:Bool=false){clients[c.id]=c;if replay{replayGOP(to:c)}}
 func append(_ bytes:Data,codec:VideoCodec,nalRanges:[Range<Int>]?=nil,arrivalUs:UInt64?=nil){appendOnQueue(bytes,codec:codec,arrivalUs:arrivalUs ?? Self.nowUs(),nalRanges:nalRanges)}
 func fresh()->Bool{hasFreshBrowserGOP}
 func testCache(_ f:Frame){cache(f)}
 func probe(_ f:Frame,_ c:Client,raw:inout Data?){deliver(f,to:c,rawSample:&raw)}
 // ACTUAL
}
func annex(_ units:[Data])->Data{units.reduce(into:Data()){$0.append(contentsOf:[0,0,0,1]);$0.append($1)}}
func pictures(_ path:String,_ codec:VideoCodec)throws->[[Data]]{
 var frames=[[Data]](),current=[Data]()
 for unit in try AnnexB.units(in:Data(contentsOf:URL(fileURLWithPath:path))){
  if codec.nalType(unit)==(codec == .h264 ? 9:35) && !current.isEmpty {frames.append(current);current=[]};current.append(unit)
 }
 if !current.isEmpty{frames.append(current)};return frames
}
@main struct Main{
 static func main()throws{
  for i in 0..<(CommandLine.arguments.count-2){
   let codec:VideoCodec=i<2 ? .h264:.h265
   let units=try pictures(CommandLine.arguments[1+i],codec);precondition(units.count==12)
   let h=Host(),raw=Client(.raw),raw2=Client(.raw),web=Client(.webSocket,web:true),mse=Client(.webSocket),timed=Client(.webSocket)
   timed.usesAudioClock=true; h.add(timed)
   let ingressBase=Host.nowUs()-500_000
   h.add(raw);h.add(raw2);h.add(web);h.add(mse)
   var canonical=[Data](),expectedRaw=Data(),expectedMP4=Data()
   for (j,unit) in units.enumerated(){
    let au=annex(unit), stamp=ingressBase+UInt64(j)*33_000; h.append(au,codec:codec,nalRanges:try AnnexB.unitRanges(in:au),arrivalUs:stamp)
    let f=h.gop.last!, expected=unit.filter{codec.parameterSet($0)==nil}
    precondition(f.arrivalUs==stamp)
    func wireStamp(_ header:Data)->UInt64 { header.dropFirst().reduce(0){($0<<8)|UInt64($1)} }
    precondition(wireStamp(web.headers.last!)==stamp && wireStamp(timed.headers.last!)==stamp)
    let sample=try AnnexB.lengthPrefixed(expected)
    precondition(f.sample==sample && f.rawAnnexB()==annex(expected))
    precondition(f.sample==sample && f.keyframe == (j%6==0))
    precondition(h.gopBytes==h.gop.reduce(0){$0+$1.sample.count})
    canonical.append(sample)
    expectedRaw.append(j==0 ? annex(h.parameters.ordered)+annex(expected):annex(expected))
    let fmt=h.format!
    if j==0{expectedMP4.append(fmt.initializationSegment)}
    expectedMP4.append(FragmentedMP4.fragment(sequence:UInt32(j+1),decodeTime:UInt64(j)*UInt64(fmt.sampleDuration),duration:fmt.sampleDuration,accessUnit:sample,keyframe:f.keyframe))
    if j==2{
     let lateRaw=Client(.raw),lateWeb=Client(.webSocket,web:true),lateMSE=Client(.webSocket)
     h.add(lateRaw,replay:true);h.add(lateWeb,replay:true);h.add(lateMSE,replay:true)
     precondition(lateRaw.packets==raw.packets && lateWeb.packets==web.packets && lateMSE.packets==mse.packets)
     h.clients.removeValue(forKey:lateRaw.id);h.clients.removeValue(forKey:lateWeb.id);h.clients.removeValue(forKey:lateMSE.id)
     var temp:Data?;h.probe(f,web,raw:&temp);precondition(temp==nil,"WebCodecs must not construct raw")
     web.packets.removeLast();web.headers.removeLast()
     let blocked=Client(.raw);blocked.waitingForIDR=false;h.add(blocked)
     precondition(blocked.flow.reserve(bytes:3*1024*1024));var requests=0;h.onKeyframeRequest={_ in requests+=1}
     h.probe(f,blocked,raw:&temp);precondition(temp==nil && blocked.packets.isEmpty && requests==1)
     blocked.flow.complete(bytes:3*1024*1024);h.probe(f,blocked,raw:&temp);precondition(temp==nil && blocked.packets.isEmpty)
     let nextKey=h.gop.first!;precondition(nextKey.keyframe)
     h.probe(nextKey,blocked,raw:&temp);precondition(temp==nextKey.rawAnnexB() && blocked.packets==[temp!])
     h.clients.removeValue(forKey:blocked.id)
    }
   }
   precondition(raw.packets==raw2.packets && raw.packets.reduce(into:Data()){$0.append($1)}==expectedRaw)
   precondition(web.packets==canonical && web.headers.count==12 && web.headers.allSatisfy{$0.count==9})
   precondition(mse.packets.reduce(into:Data()){$0.append($1)}==expectedMP4)
   try raw.packets.reduce(into:Data()){$0.append($1)}.write(to:URL(fileURLWithPath:CommandLine.arguments.last!+"/\(i).raw"))
   try mse.packets.reduce(into:Data()){$0.append($1)}.write(to:URL(fileURLWithPath:CommandLine.arguments.last!+"/\(i).mp4"))
   // Reconstruct a decoder input from the recorded WebCodecs samples, not source input.
   let wc=try web.packets.reduce(into:annex(h.parameters.ordered)){out,sample in
    let f=Host.Frame(sample:sample,keyframe:false,arrivalUs:0,pictureFormat:nil)
    guard let raw=f.rawAnnexB() else{throw NSError(domain:"sample",code:1)};out.append(raw)
   };try wc.write(to:URL(fileURLWithPath:CommandLine.arguments.last!+"/\(i).wc"))
   print("PASS \(codec) case \(i): live raw/WebCodecs/MSE, late GOP replay, no raw for WS or blocked raw, IDR recovery, packet bytes identical")
  }
  let h=Host(), bytes=Data(repeating:0,count:6*1024*1024)
  func f(_ data:Data,_ key:Bool)->Host.Frame{.init(sample:data,keyframe:key,arrivalUs:0,pictureFormat:nil)}
  h.testCache(f(bytes,false));precondition(h.gop.isEmpty)
  h.testCache(f(bytes,true));h.testCache(f(bytes,false));precondition(h.gopBytes==12*1024*1024 && h.gop.count==2)
  h.testCache(f(Data([1]),false));precondition(h.gop.isEmpty && h.gopBytes==0)
  h.testCache(f(bytes,false));precondition(h.gop.isEmpty);h.testCache(f(bytes,true));precondition(h.gop.count==1)
  for malformed in [Data(),Data([0,0,0]),Data([0,0,0,0]),Data([0,0,0,2,1]),Data([255,255,255,255,1])]{precondition(f(malformed,true).rawAnnexB()==nil)}
  print("PASS exact legacy GOP payload boundary, keyframe reset, malformed length rejection")
  let clock=Host(), now=Host.nowUs(), small=Data([0,0,0,1,0x65])
  func frame(_ stamp:UInt64,_ key:Bool)->Host.Frame{.init(sample:small,keyframe:key,arrivalUs:stamp,pictureFormat:nil)}
  clock.testCache(frame(now-2_000_000,true));precondition(!clock.fresh(),"old ingress must not become fresh at processing time")
  clock.testCache(frame(now-500_000,true));clock.testCache(frame(now-400_000,false));precondition(clock.fresh())
  clock.testCache(frame(now-800_000,false));precondition(!clock.fresh(),"reverse stamp must not underflow")
  clock.testCache(frame(now+10_000_000,true));precondition(!clock.fresh(),"future stamp must not underflow")
  print("PASS preserved ingress stamps on WebCodecs/timed MSE; stale, reversed and future GOP timestamp guards")
 }
}
'''
# Test private functions in the recording host. The production frame declaration and policy remain unchanged.
fixture=fixture.replace('// FRAME',frame).replace('// ACTUAL',body).replace('LIMIT',limit)
def run(*args):
 return subprocess.check_output([str(x) for x in args],text=True,timeout=120)
def hashes(p,fmt=None):
 args=['ffmpeg','-v','error']+(['-f',fmt] if fmt else [])+['-i',str(p),'-f','framemd5','-']
 return [x.rsplit(',',1)[-1].strip() for x in run(*args).splitlines() if x and not x.startswith('#')]
with tempfile.TemporaryDirectory() as d:
 p=Path(d);inputs=[]
 profiles=[('libx264','baseline','yuv420p'),('libx264','high','yuv420p'),('libx265','main','yuv420p'),('libx265','main10','yuv420p10le')]
 if '--ci' in sys.argv and 'libx265' not in run('ffmpeg','-hide_banner','-encoders'):
  print('SKIP HEVC encode cases on this runner: libx265 unavailable; run default strict test on an HEVC-capable host')
  profiles=profiles[:2]
 for i,(enc,profile,pix) in enumerate(profiles):
  fmt='h264' if i<2 else 'hevc';path=p/f'{i}.{fmt}';inputs.append(path)
  params='aud=1:keyint=6:min-keyint=6:scenecut=0:repeat-headers=1:bframes=0'
  if i>=2:params+=':open-gop=0:pools=1:frame-threads=1:log-level=error'
  run('ffmpeg','-v','error','-filter_threads','1','-f','lavfi','-i','testsrc2=size=320x240:rate=30','-frames:v','12','-pix_fmt',pix,'-c:v',enc,'-threads','1','-profile:v',profile,'-x264-params' if i<2 else '-x265-params',params,'-f',fmt,path)
 (p/'Main.swift').write_text(fixture+'\n'+flow);core=R/'Sources/DerPlayProtocolCore'
 print(run('swiftc','-parse-as-library','-swift-version','5','-warnings-as-errors',*[core/f'{n}.swift' for n in ('Binary','VideoCodec','AnnexB','Localization')],R/'App/DerPlay/Outputs/Browser/FragmentedMP4.swift',p/'Main.swift','-o',p/'test'),end='')
 print(run(p/'test',*inputs,p),end='')
 for i,path in enumerate(inputs):
  orig=hashes(path);fmt='h264' if i<2 else 'hevc'
  assert len(orig)==12 and orig==hashes(p/f'{i}.raw',fmt)==hashes(p/f'{i}.wc',fmt)==hashes(p/f'{i}.mp4')
  print(f'PASS case {i} FFmpeg original/Raw/WebCodecs sample reconstruction/MSE fMP4: 12 decoded pixel hashes identical')

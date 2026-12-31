#!/usr/bin/env python3
"""Actual CarLife H264 ingress, session recovery, Annex-B and wire framing.
Socket writes and crypto are recording/identity fixtures, not device or authentication tests.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
def part(a,b): return s[s.index(a):s.index(b,s.index(a))]
fixture=r'''
import Foundation
struct Diagnostics {
 enum Kind {case queue,adaptation,unsupportedCodec,invalidInput,waitingForReceiver,writeBacklog,waitingForKeyframe,writeFailed,writeRejected}
 func drop(_ kind:Kind) {} ; func record(_ kind:Kind,seconds:Double) {}
 func backlog(bytes:Int) {} ; func written(bytes:Int,seconds:Double) {}
}
final class Link {
 var pendingBytes=0, oldestVideoWrite:DispatchTime?; var messages=[Data](); var deferCompletion=false; var completion: ((Bool)->Void)?
 func write(_ bytes:Data,videoPicture:Bool,onWrite:((Bool)->Void)?) { if videoPicture {messages.append(bytes)}; if deferCompletion {completion=onWrite} else {onWrite?(true)} }
}
final class IdentityCrypto {
 var active=false, calls=0, fail=false
 func transform(_ m:CarLifeMessage,encrypt:Bool)throws->CarLifeMessage {
  calls += 1
  if fail { throw CarLifeError.protocolViolation("fixture_crypto_failure") }
  // Not AES: a sentinel tests the old transform/length route only.
  var result=m; if active { result.payload.append(0xAB) }; return result
 }
}
struct OutputPictureSnapshot {
 struct Format { let codec:String; let width:Int?; let height:Int? }
}
final class PictureStore {
 var token = 1
 func reset() { token += 1 }
 func record(_ format:OutputPictureSnapshot.Format, token:Int) {}
}
struct VideoGeometry { struct Raster { let width:Int; let height:Int }; var observed:Raster? = nil }
final class Session {
 enum Profile {case current,legacy}
 var profile:Profile?, projectionReady=true, streaming=false, active=true, videoRequiresStart=false, videoLinkHasPicture=false, hasRequestedVideo=false
 var waitingForKeyframe=true, parameterSetsSent=false, drainingVideo=false, framesSubmitted=0, skips=0
 let framesWriteLock = NSLock(); var framesWriteCompleted = 0
 var channels=[1:Link(),2:Link()], peer="fixture", fps=30
 let outputPictures=PictureStore(); var videoGeometry=VideoGeometry()
 var lastKeyframeRequest=DispatchTime(uptimeNanoseconds:0), lastSent=DispatchTime.now()
 var videoDiagnostics:Diagnostics?=Diagnostics(), log:((String)->Void)?, onState:((String)->Void)?, onKeyframeRequest:((String)->Void)?
 let videoAgeLimit:DispatchTimeInterval = .milliseconds(120), skipPendingBytes=1024*1024, crypto=IdentityCrypto()
 init(_ profile:Profile) {self.profile=profile}
 func checkCallMicTimeout(now:DispatchTime) {}
 func start(){startVideo(from:1)}
 func reset(){resetVideoFromPeer()}
 func observeVideoDimensions(_ dimensions:CGSize?){}
 // SESSION
 // SEND
 func packets()throws->[Data] {try channels[2]!.messages.map { bytes in
  var buffer=bytes;let m=try CarLifeFraming.take(from:&buffer,channel:2)!
  precondition(m.channel==2 && m.id==131073 && buffer.isEmpty);return m.payload
 }}
}
final class Output {
 var running=true, warnedCodec=false, session:Session?, parameters=VideoParameterSets(codec:.h264)
 let videoDiagnostics=Diagnostics()
 func log(_ msg:String) {}
 func append(_ bytes:Data,codec:VideoCodec = .h264){appendOnQueue(bytes,codec:codec,receivedAt:.now(),nalRanges:try? AnnexB.unitRanges(in:bytes))}
 // INGRESS
}
func annex(_ units:[Data])->Data {units.reduce(into:Data()){ $0.append(contentsOf:[0,0,0,1]);$0.append($1)}}
func accessUnits(_ path:String)throws->[[Data]] {
 var frames=[[Data]](), current=[Data]()
 for unit in try AnnexB.units(in:Data(contentsOf:URL(fileURLWithPath:path))) {
  if VideoCodec.h264.nalType(unit)==9 && !current.isEmpty {frames.append(current);current=[]}
  current.append(unit)
 }
 if !current.isEmpty {frames.append(current)};return frames
}
func referenceWire(_ payload: Data) -> Data {
 var bytes=Data(); bytes.appendBE(UInt32(payload.count)); bytes.appendBE(UInt32(0)); bytes.appendBE(UInt32(131073)); bytes.append(payload); return bytes
}
// Build264 selection rule, independent from the optimized production path.
func expected(_ au:[Data], parameters:[Data], profile:Session.Profile, sent:Bool) -> Data {
 let p=picture(au); var units=p
 if p.contains(where:{VideoCodec.h264.nalType($0)==5}) {
  if profile == .current {units=parameters+p}
  else {let idr=Array(p.drop{VideoCodec.h264.nalType($0) != 5});if !idr.isEmpty {units=(sent ? []:parameters)+idr}}
 }
 return annex(units)
}
func sets(_ units:[Data])->[Data] {units.filter{VideoCodec.h264.parameterSet($0) != nil}}
func picture(_ units:[Data])->[Data] {units.filter{VideoCodec.h264.parameterSet($0) == nil}}
@main struct Main {
 static func main() throws {
  let a=try accessUnits(CommandLine.arguments[1]),b=try accessUnits(CommandLine.arguments[2])
  precondition(a.count==12 && b.count==12 && sets(a[0]) != sets(b[0]))
  for (idx,profile) in [Session.Profile.current,.legacy].enumerated(){
   let out=Output(),session=Session(profile);out.session=session
   var requests=0; session.onKeyframeRequest={_ in requests+=1};session.start()
   for unit in a {out.append(annex(unit))}
   let first=try session.packets();precondition(first.count==12 && !session.waitingForKeyframe)
   let aIDR=picture(a[0]);let expectedFirst=sets(a[0])+(profile == .legacy ? Array(aIDR.drop{VideoCodec.h264.nalType($0) != 5}):aIDR)
   precondition(first[0]==annex(expectedFirst))
   let secondIDRSets=sets(try AnnexB.units(in:first[6]));precondition(secondIDRSets.count == (profile == .legacy ? 0:2),"preserve legacy repeat-header policy")
   // Identical parameter-only records do not interrupt a healthy chain.
   out.append(annex(sets(a[0])));precondition(!session.waitingForKeyframe && !session.drainingVideo)
   // Change arrives separately from the picture: both profiles must wait for a new IDR.
   out.append(annex(sets(b[0])));precondition(session.waitingForKeyframe && session.drainingVideo && !session.parameterSetsSent,"changed parameters must retire the old prediction chain")
   out.append(annex(picture(b[1])));precondition(session.framesSubmitted==12,"dependent frame after a format change must not escape")
   session.lastKeyframeRequest = .now() - .seconds(1);let before=requests;session.tick();precondition(requests==before+1)
   for unit in b[6...] {out.append(annex(unit))}
   let all=try session.packets();let second=Array(all.dropFirst(12));precondition(second.count==6 && !session.waitingForKeyframe && !session.drainingVideo)
   let bIDR=picture(b[6]);let expectedNew=sets(b[6])+(profile == .legacy ? Array(bIDR.drop{VideoCodec.h264.nalType($0) != 5}):bIDR)
   precondition(second[0]==annex(expectedNew),"fresh IDR must include updated SPS/PPS")
   let expectedAll = a.enumerated().map { expected($0.element, parameters:sets(a[0]), profile:profile,sent:$0.offset != 0) } + b[6...].enumerated().map { expected($0.element, parameters:sets(b[6]), profile:profile,sent:$0.offset != 0) }
   precondition(session.channels[2]!.messages == expectedAll.map(referenceWire), "complete Build264 wire equality")
   print("PASS \(profile): 18 complete packets match independent Build264 wire reference")
   // Active crypto retains old transform route, padded length and rejection.
   let encrypted=Session(profile); encrypted.start(); encrypted.crypto.active=true
   let link=encrypted.channels[2]!; link.deferCompletion=true
   encrypted.video(picture:picture(a[0]),keyframe:true,parameterSets:sets(a[0]))
   var transformed=annex(expectedFirst); transformed.append(0xAB)
   precondition(encrypted.crypto.calls==1 && link.messages==[referenceWire(transformed)])
   precondition(encrypted.framesSubmitted==1 && encrypted.framesWriteCompleted==0)
   link.completion?(true);precondition(encrypted.framesWriteCompleted==1)
   encrypted.crypto.fail=true
   encrypted.video(picture:picture(a[1]),keyframe:false,parameterSets:sets(a[0]))
   precondition(encrypted.framesSubmitted==1 && encrypted.waitingForKeyframe && encrypted.drainingVideo && link.messages.count==1)
   let plain=Session(profile); plain.start(); let plainLink=plain.channels[2]!; plainLink.deferCompletion=true
   plain.video(picture:picture(a[0]),keyframe:true,parameterSets:sets(a[0]))
   precondition(plain.crypto.calls==0 && plain.framesSubmitted==1 && plain.framesWriteCompleted==0)
   plainLink.completion?(false);precondition(plain.framesWriteCompleted==0)
   print("PASS \(profile): crypto routing fixture, failure and delayed write completion")
   try first.reduce(into:Data()){$0.append($1)}.write(to:URL(fileURLWithPath:CommandLine.arguments[3]+"/\(idx)-a.h264"))
   try second.reduce(into:Data()){$0.append($1)}.write(to:URL(fileURLWithPath:CommandLine.arguments[3]+"/\(idx)-b.h264"))
   session.lastKeyframeRequest = .now() - .seconds(10)
   session.channels[2]!.oldestVideoWrite = .now() - .milliseconds(100)
   let beforeSlow=requests; session.tick(); precondition(requests==beforeSlow)
   session.channels[2]!.oldestVideoWrite = nil
   session.tick();precondition(requests==beforeSlow+(profile == .legacy ? 1 : 0), "current receiver must not inject periodic IDR into healthy playback")
   // Media header preserves wire values; no clock is synthesized.
   for ch in [1,2,3,4,5,6,7] {
    let msg=CarLifeMessage(channel:ch,id:131073,payload:Data([1,2,3]),timestamp:0xFEDCBA98)
    let encoded=try CarLifeFraming.encode(msg);var partial=Data(encoded.prefix(encoded.count-1))
    let incomplete=try CarLifeFraming.take(from:&partial,channel:ch);precondition(incomplete==nil)
    partial.append(encoded.last!);let decoded=try CarLifeFraming.take(from:&partial,channel:ch)!
    precondition(decoded.payload==msg.payload && decoded.timestamp == ((ch==1 || ch==6) ? 0:msg.timestamp) && partial.isEmpty)
   }
   // Peer RESET must use a native keyframe and replay parameter sets, even for legacy.
   let resetOut=Output(),resetSession=Session(profile);resetOut.session=resetSession
   var resetRequests=0;resetSession.onKeyframeRequest={_ in resetRequests+=1};resetSession.start()
   resetOut.append(annex(a[0]));let beforeReset=resetRequests;resetSession.reset()
   precondition(resetRequests==beforeReset+1 && resetSession.waitingForKeyframe && resetSession.drainingVideo)
   resetOut.append(annex(a[1]));precondition(resetSession.framesSubmitted==1)
   resetOut.append(annex(a[6]));let resetPackets=try resetSession.packets();precondition(resetPackets.count==2)
   let resetUnits=try AnnexB.units(in:resetPackets[1]);precondition(sets(resetUnits).count==2)
   // A format change with a keyframe cannot jump ahead of already submitted old TCP bytes.
   let drain=Output(),s2=Session(profile);drain.session=s2;s2.start();drain.append(annex(a[0]))
   s2.channels[2]!.pendingBytes=32;drain.append(annex(b[0]));precondition(s2.framesSubmitted==1 && s2.waitingForKeyframe)
   s2.channels[2]!.pendingBytes=0;drain.append(annex(b[1]));precondition(s2.framesSubmitted==1)
   drain.append(annex(b[6]));precondition(s2.framesSubmitted==2 && !s2.drainingVideo)
   // Build022: source queue age is not a broken decoder chain on an idle current socket.
   // Keep old compatibility and real socket backlog gates unchanged.
   let ageOut=Output(), age=Session(profile);ageOut.session=age;age.start();ageOut.append(annex(a[0]))
   age.video(picture:picture(a[1]),keyframe:false,parameterSets:sets(a[0]),receivedAt:.now() - .milliseconds(200))
   precondition(age.framesSubmitted == (profile == .current ? 2:1), "idle current transport must not discard an intact AU solely by source age")
   if profile == .current {
    precondition(!age.waitingForKeyframe && !age.drainingVideo)
    let agePackets=try age.packets();precondition(agePackets.last==annex(picture(a[1])))
   } else {precondition(age.waitingForKeyframe && age.drainingVideo)}
   let beforeBusy=age.framesSubmitted
   age.channels[2]!.pendingBytes=32
   age.channels[2]!.oldestVideoWrite = .now()
   age.video(picture:picture(a[2]),keyframe:false,parameterSets:sets(a[0]),receivedAt:.now() - .milliseconds(200))
   precondition(age.framesSubmitted==beforeBusy && age.waitingForKeyframe && age.drainingVideo)
   age.channels[2]!.pendingBytes=0;age.channels[2]!.oldestVideoWrite=nil
   age.video(picture:picture(a[3]),keyframe:false,parameterSets:sets(a[0]))
   precondition(age.framesSubmitted==beforeBusy,"real dependency loss must still gate dependent pictures")
   age.video(picture:picture(a[6]),keyframe:true,parameterSets:sets(a[6]),receivedAt:.now() - .milliseconds(200))
   precondition(age.framesSubmitted==beforeBusy+(profile == .current ? 1:0),"idle recovery with a real IDR; legacy unchanged")
   if profile == .current {precondition(!age.waitingForKeyframe && !age.drainingVideo)}
   age.channels[2]!.pendingBytes=32;age.channels[2]!.oldestVideoWrite = .now() - .milliseconds(200)
   let beforeStaleWrite=age.framesSubmitted
   age.video(picture:picture(a[6]),keyframe:true,parameterSets:sets(a[6]))
   precondition(age.framesSubmitted==beforeStaleWrite,"actual stale TCP write still gates fresh frames")
   print("PASS \(profile): age-only admission on idle socket, occupied socket, actual stale write and dependency recovery")
   // Unsupported codec remains rejected (not a new CarLife HEVC path).
   drain.append(annex(b[6]),codec:.h265);precondition(s2.framesSubmitted==2)
   print("PASS \(profile): identical sets preserved; changed sets/old write drain/IDR retry/new headers; unsupported codec rejected")
  }
 }
}
'''
fixture=fixture.replace('// SESSION',part('    private func resetVideoFromPeer()', '    func retireStalledAuxiliaryChannels()')).replace('// SEND',part('    @discardableResult\n    private func send(', '    // MARK: Input')).replace('// INGRESS',part('    private func appendOnQueue(', '    // MARK: Discovery'))
fixture+=part('struct CarLifeMessage {','// MARK: - Protobuf subset')
def run(*args): return subprocess.check_output([str(x) for x in args],text=True)
def hashes(p):return [x.rsplit(',',1)[-1].strip() for x in run('ffmpeg','-v','error','-i',p,'-f','framemd5','-').splitlines() if x and not x.startswith('#')]
with tempfile.TemporaryDirectory() as d:
 p=Path(d);a=p/'a.h264';b=p/'b.h264'
 for path,profile in [(a,'baseline'),(b,'main')]:
  run('ffmpeg','-v','error','-f','lavfi','-i','testsrc2=size=320x240:rate=30','-frames:v','12','-c:v','libx264','-threads','1','-profile:v',profile,'-x264-params','aud=1:keyint=6:scenecut=0:repeat-headers=1:bframes=0','-f','h264',path)
 (p/'Main.swift').write_text(fixture);core=root/'Sources/DerPlayProtocolCore'
 run('swiftc','-parse-as-library','-swift-version','5',*[core/f'{n}.swift' for n in ('Binary','VideoCodec','AnnexB','Localization')],p/'Main.swift','-o',p/'test')
 print(run(p/'test',a,b,p),end='')
 for idx in range(2):
  assert hashes(p/f'{idx}-a.h264')==hashes(a) and len(hashes(a))==12
  assert hashes(p/f'{idx}-b.h264')==hashes(b)[6:] and len(hashes(b))==12
  print(f'PASS {("current","legacy")[idx]}: actual framing round-trip + FFmpeg 12 initial and 6 recovered pictures identical')

subprocess.run([__import__("sys").executable, str(root / "Tools/test_carlife_annexb_capacity.py")], check=True)

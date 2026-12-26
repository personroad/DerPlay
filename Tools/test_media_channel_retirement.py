#!/usr/bin/env python3
"""Run the actual legacy screen and event accept/close blocks with recording sockets.
No real Apple transport, encrypted session, or decoded video; only ownership and
late callback behavior. Verified-event one-use refusal is exercised as policy.
"""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
legacy=s[s.index('    private func setupLegacyScreen('):s.index('    private func acceptVideo(')].replace('private func setupLegacyScreen','func setupLegacyScreen',1)
event=s[s.index('    private func acceptEvent('):s.index('    var hasEventChannel:')].replace('private func acceptEvent','func acceptEvent',1)
assert 'guard let self, let listener, self.eventListener === listener else { connection.stop(); return }' in s
fixture=r'''
import Foundation
func CWL(_ text:String,_ args:[String]=[])->String{text}
final class MediaTCPListener {
 let port:UInt16=1234;var onConnection:((MediaTCPConnection)->Void)?
 func stop(){onConnection=nil}
}
final class MediaTCPConnection {
 var reportsTerminalState=false, stopped=false, started=false
 var onBytes:((Data)throws->Void)?;var onClose:((Int)->Void)?
 func start(){started=true};func stop(){stopped=true;onBytes=nil;if reportsTerminalState{onClose=nil}}
 func send(_ data:Data)throws{}
}
final class Verified {var claimed=false;func claimEvent()->Bool{if claimed{return false};claimed=true;return true}}
struct Codec{let displayName="fixture"}
final class ScreenStream {
 let codec=Codec();init(secret:Int,connectionID:UInt64,tracksOpeningPicture:Bool){}
 func append(_ bytes:Data)throws->[Data]{[bytes]}
}
struct Request{let method="POST",target="200";let headers:[String:String]=[:]}
final class Parser{func append(_ bytes:Data)throws->[Request]{[]}}
struct RTSPResponse{func encoded(for request:Request)->Data{Data()}}
struct PairVerify{static func derive(_ secret:Int,salt:String,info:String)->Int{0}}
final class ControlCipher{init(readKey:Int,writeKey:Int){};func receive(_ d:Data)throws->Data{fatalError("no crypto in ownership fixture")};func encrypt(_ d:Data)throws->Data{fatalError("no crypto in ownership fixture")}}
enum Milestone{case videoTCP}
final class Session {
 var video:MediaTCPConnection?,videoListener:MediaTCPListener?,event:MediaTCPConnection?,eventCipher:ControlCipher?,screen:ScreenStream?
 var videoPackets=0,videoBytes=0;let secret=0,tracksOpeningPicture=false,eventParser=Parser();var verifiedStreams:Verified?
 var onVideoSourceState:((UUID,Bool)->Void)?
 var onLog:((String)->Void)?,onStartupMilestone:((Milestone)->Void)?,onVideo:((Data,Codec)->Void)?
 func armFirstVideoRecovery(){};func flushNightMode(){}
'''+legacy+event+r'''
}
@main struct Main {
 static func main()throws{
   let session=Session();var seen:[Data]=[];session.onVideo={data,_ in seen.append(data)}
   session.setupLegacyScreen(1, listener: MediaTCPListener());let a=MediaTCPConnection(),oldListener=session.videoListener!.onConnection!
   oldListener(a);precondition(session.video===a && a.started)
   let oldBytes=a.onBytes!, oldClose=a.onClose!
   session.setupLegacyScreen(2, listener: MediaTCPListener());let b=MediaTCPConnection(),nextListener=session.videoListener!.onConnection!
   let stale=MediaTCPConnection();oldListener(stale);precondition(stale.stopped && session.video==nil)
   nextListener(b);precondition(session.video===b && b.started)
   try oldBytes(Data([1]));oldClose(0);precondition(session.video===b && seen.isEmpty)
   try b.onBytes!(Data([2]));precondition(seen==[Data([2])]);b.onClose!(0);precondition(session.video==nil)
   let e1=MediaTCPConnection();session.acceptEvent(e1);let late=e1.onClose!;e1.stop();session.event=nil;session.eventCipher=nil
   let e2=MediaTCPConnection();session.acceptEvent(e2);let cipher=session.eventCipher
   late(0);precondition(session.event===e2 && session.eventCipher===cipher)
   e2.onClose!(0);precondition(session.event==nil && session.eventCipher==nil)
   session.verifiedStreams=Verified();let first=MediaTCPConnection();session.acceptEvent(first);precondition(first.started && first.reportsTerminalState)
   first.onClose!(0);let rejected=MediaTCPConnection();session.acceptEvent(rejected);precondition(rejected.stopped && !rejected.started && session.event==nil)
   print("PASS: actual legacy listener/stream ownership and event close callbacks reject retired socket; current close and verified one-use policy retained (recording sockets)")
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);(p/'Test.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library','-warnings-as-errors',str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)

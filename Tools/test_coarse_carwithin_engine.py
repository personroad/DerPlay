#!/usr/bin/env python3
"""Compile the real coarse engine with recording platform endpoints.

No real Network.framework, credentials, crypto, codecs, or vehicle is exercised.
The existing control pump and Core admission/retirement have separate tests.
"""
from pathlib import Path
import os, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
fixture=r'''
import Foundation
import DerPlayIntegrationContracts
final class NWConnection { var sent:[Data]=[]; var ready:(()->Void)?; var terminal:(()->Void)?; var read:((Data)->Void)?; var eof:(()->Void)? }
struct ReceiverConfiguration {
    enum Codec { case h264, h265; var displayName:String { "fixture" } }
    var audioEnabled=true; var width=800; var height=480; var maxFPS=30; var videoCodec:Codec = .h265
    var deviceID="fixture-id"; var name="fixture-name"; var port:UInt16=12345
    var ninebotAddress:String?; var tracksLocalOpeningPicture=false
    static let discoveryType="_fixture._tcp."
}
final class NativeReceiver {
    typealias SourceFactory = (DispatchQueue, ReceiverConfiguration) -> CarWithinEngine
    let sourceFactory:SourceFactory?
    init(sourceFactory:SourceFactory?) { self.sourceFactory=sourceFactory }
}
enum Failure:Error { case fixture }
struct AirPlayCredentials { static var fail=false; let identifier="fixture"; let signingKey=Key(); struct Key { let publicKey=PublicKey() }; struct PublicKey { let rawRepresentation=Data([1,2]) }; init() throws { if Self.fail { throw Failure.fixture } } }
struct ReceiverAudioFormat { let sampleRate:Int; init(bits:UInt64) throws { sampleRate=Int(bits>>24) } }
struct NativeAudioDecoder { static var count=0; init(format:ReceiverAudioFormat) throws { Self.count+=1 } }
struct NativeOpusEncoder { static var fail=false; static var count=0; init(rate:Int) throws { if Self.fail { throw Failure.fixture }; Self.count+=1 } }
struct AccessoryIdentity {}
final class CarPlayMediaSession {}
enum CarPlayInfo { static func features(audio:Bool)->UInt64 { audio ? 0x100000002 : 0 }; static func build(_ c:ReceiverConfiguration)->[String:Int] { ["width":c.width] }; static func declarationEvidence(_ data:Data)->String { "fixture" } }
func CWL(_ s:String,_ a:[String]=[])->String { s }
final class CarWithinControlSession {
    let credentials:AirPlayCredentials?; let audioEnabled:Bool; let hevc:Bool; let verified:Bool; let picture:Bool
    init(credentials:AirPlayCredentials?,queue:DispatchQueue,audioEnabled:Bool,hevc:Bool,audioPolicy:any ProjectionAudioPolicy,useVerifiedStreams:Bool,tracksOpeningPicture:Bool) { self.credentials=credentials;self.audioEnabled=audioEnabled;self.hevc=hevc;verified=useVerifiedStreams;picture=tracksOpeningPicture }
    func receive(_ data:Data,identity:AccessoryIdentity,makeInfo:() throws->Data,configureMedia:(CarPlayMediaSession)->Void,onCommand:(String,String?)->Void,send:(Data)->Void,onVerified:()->Void,log:(String)->Void) throws { if data.isEmpty { throw Failure.fixture };send(try makeInfo());configureMedia(CarPlayMediaSession());onCommand("fixture",nil);onVerified() }
}
final class CarWithinControlListener {
    struct Advertisement { let name:String;let deviceID:String;let discoveryType:String;let airPlayTXT:[String:String] }
    static var last:CarWithinControlListener?; let advertisement:Advertisement?; let current:()->Bool; let ready:(UInt16)->Void; let connection:(NWConnection)->Void; var stopped=false
    init(queue:DispatchQueue,advertisement:Advertisement?,isCurrent:@escaping ()->Bool,localize:@escaping(String,[String])->String,log:@escaping(String)->Void,mainLog:@escaping(String)->Void,onReady:@escaping(UInt16)->Void,onFailure:@escaping(String)->Void,onConnection:@escaping(NWConnection)->Void) {self.advertisement=advertisement;current=isCurrent;ready=onReady;connection=onConnection;Self.last=self}
    func start(port:UInt16?) { if current(){ ready(port ?? 23456) } }
    func stop(){stopped=true}
}
enum CarWithinControlConnection {
    static func start(_ c:NWConnection,queue:DispatchQueue,isCurrent:@escaping(NWConnection)->Bool,onReady:@escaping(NWConnection)->Void,onTerminal:@escaping(NWConnection)->Void){ c.ready={if isCurrent(c){onReady(c)}};c.terminal={if isCurrent(c){onTerminal(c)}} }
    static func receive(_ c:NWConnection,isCurrent:@escaping()->Bool,process:@escaping(Data)throws->Void,finish:@escaping()->Void,reject:@escaping(Error)->Void){c.read={if isCurrent(){do{try process($0)}catch{reject(error)}}};c.eof={if isCurrent(){finish()}}}
    static func send(_ wire:Data,connection:NWConnection,onFailure:@escaping(Error)->Void){connection.sent.append(wire)}
}
struct Policy:ProjectionAudioPolicy {
    func microphone(streamType:Int,audioType:String,inputRequested:Bool,dataPort:Int?,isAAC:Bool,channels:Int)->ProjectionMicrophoneDecision { fatalError("not invoked") }
    func route(browserAvailable:Bool,privatePlayback:Bool,microphoneRequested:Bool)->ProjectionAudioRoute { .local }
    func makePlaybackFlow()->any ProjectionAudioPlaybackFlow { fatalError("not invoked") }
}
@main struct Test {
 static func main() throws {
    var cfg=ReceiverConfiguration(); cfg.tracksLocalOpeningPicture=true
    let absent=ReceiverAppHost.makeReceiver(includeCarWithin:false)
    precondition(absent.sourceFactory == nil && CarWithinControlListener.last == nil)
    let host=ReceiverAppHost.makeReceiver()
    let engine=host.sourceFactory!(DispatchQueue(label:"fixture"),cfg)
    var current=true, port:UInt16?, failures=0, log:[String]=[]
    func start(_ advertise:Bool) { engine.start(advertise:advertise,isCurrent:{current},log:{log.append($0)},mainLog:{_ in},onReady:{port=$0},onFailure:{_ in failures+=1},onConnection:{_ in}) }
    AirPlayCredentials.fail=true;start(true);precondition(failures==1 && CarWithinControlListener.last==nil)
    AirPlayCredentials.fail=false;NativeOpusEncoder.fail=true;start(true);precondition(failures==2 && CarWithinControlListener.last==nil)
    NativeOpusEncoder.fail=false;start(true);let listener=CarWithinControlListener.last!;precondition(port==12345 && listener.advertisement?.airPlayTXT["pk"]=="0102" && NativeOpusEncoder.count==3)
    let s=engine.makeSession(audioPolicy:Policy(),useVerifiedStreams:true);precondition(s.credentials != nil && s.audioEnabled && s.hevc && s.verified && s.picture)
    let c=NWConnection();var ready=0,media=0,commands=0,verified=0,eof=0,terminal=0;var receiving=true
    engine.attach(c,state:s,identity:AccessoryIdentity(),isTransportCurrent:{_ in current},isReceiving:{_ in current && receiving},onReady:{ready+=1},configureMedia:{_ in media+=1},onCommand:{_,_ in commands+=1},onVerified:{verified+=1},onReadEnd:{_ in eof+=1},onTerminal:{_ in terminal+=1},log:{log.append($0)})
    c.ready?(); c.read?(Data([1]));precondition(ready==1 && media==1 && commands==1 && verified==1 && c.sent.count==1)
    let info=try PropertyListSerialization.propertyList(from:c.sent[0],format:nil) as? [String:Int];precondition(info?["width"]==800)
    c.read?(Data());precondition(log.contains("控制连接被拒绝：{1}"));c.eof?();receiving=false;c.read?(Data([1]));c.terminal?();precondition(eof==1 && terminal==1 && c.sent.count==1)
    current=false;engine.stop();c.ready?();c.terminal?();precondition(listener.stopped && ready==1 && terminal==1)
    current=true;start(false);precondition(CarWithinControlListener.last?.advertisement==nil && engine.makeSession(audioPolicy:Policy(),useVerifiedStreams:false).credentials==nil);engine.stop()
    print("PASS: actual coarse adapter preflight, advertisement/port, session flags, control callback/response/EOF/terminal, stale suppression and non-advertised restart (recording platform endpoints only)")
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);name='DerPlayIntegrationContracts';ext='dylib' if sys.platform=='darwin' else 'so'
 sdk=sorted((root/'Modules'/name/'Sources'/name).glob('*.swift'))
 subprocess.run(['swiftc','-swift-version','5','-emit-library','-emit-module','-module-name',name,'-emit-module-path',str(p/(name+'.swiftmodule')),'-o',str(p/f'lib{name}.{ext}'),*map(str,sdk)],check=True)
 source=(root/'App/DerPlay/Adapters/CarWithinEngine.swift').read_text().replace('import Network\n','').replace('import DerPlayCarWithinTransport\n','')
 (p/'Engine.swift').write_text(source);(p/'Test.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors','-I',tmp,'-L',tmp,'-l'+name,str(p/'Engine.swift'),str(root/'App/DerPlay/Adapters/ReceiverAppHost.swift'),str(p/'Test.swift'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],env=dict(os.environ,LD_LIBRARY_PATH=tmp,DYLD_LIBRARY_PATH=tmp),check=True)

#!/usr/bin/env python3
"""Exercise actual CarLife receive and feature handling. Transport/crypto are fixtures.
The uploaded diagnostic has no failing command ID; this covers the historical
pre-auth feature-report regression without weakening authentication.
"""
from pathlib import Path
import argparse, subprocess, tempfile
from projection_contract_test_support import build_contracts
r=Path(__file__).resolve().parents[1]
p=argparse.ArgumentParser();p.add_argument('--source',type=Path);args=p.parse_args()
s=(args.source or r/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
def part(a,b):return s[s.index(a):s.index(b,s.index(a))]
fixture='''import Foundation
import DerPlayIntegrationContracts
func CWL(_ text:String,_ args:[String]=[])->String{text}
struct CarLifeCrypto {
 var active=false
 func transform(_ m:CarLifeMessage,encrypt:Bool)throws->CarLifeMessage{m}
 static func authenticate(brand:String,model:String,sdk:String,challenge:String)throws->String{"test-response"}
 func negotiate(publicKey:String)throws->String{"fixture-key"}
 mutating func activate()throws {active=true}
}
struct Session {
 // Actual receive is a class method; use class fixture below.
}
final class Harness {
'''.replace('struct Session {\n // Actual receive is a class method; use class fixture below.\n}\n','')
fixture+=part('    private enum Profile {','    // Device information')+'''    static let brand="fixture",model="fixture",sdk="fixture"
    var active=true,authenticated=false,deviceSent=false,authAnswered=false,authAccepted=false
    var streaming=false,hasRequestedVideo=false,videoRequiresStart=false
    var encryptionRequested=false
    var pendingPeerFeatures:CarLifeProto?
    private var profile:Profile?
    var crypto=CarLifeCrypto()
    let width=1920,height=1080,maxFPS=30,peer="fixture"
    var fps=30,encoderChannel=1,callPlaybackID:UUID?,audioFormats=[Int:Int](),navigationDeadline:Int?,lastBufferedMedia:Data?
    var log:((String)->Void)?,onState:((String)->Void)?,onAACCapability:((Bool?)->Void)?,onH264Request:(()->Void)?,onVideoNegotiation:((ProjectionVideoFormat,ProjectionVideoFormat)->Void)?
    var sent=[Int](),capabilities=[Bool?]()
    var onControl:((Int)->Void)?
    init(){onAACCapability={[weak self] in self?.capabilities.append($0)}}
    @discardableResult func send(_ ch:Int,_ id:Int,_ data:Data=Data())->Bool{sent.append(id);return true}
    func receiveVoiceMic(_ data:Data){}
    func startVideo(from:Int){streaming=true;hasRequestedVideo=true}
    func releaseTouches(){}
    func touch(_ data:Data,raw:Bool)throws{}
    static func control(forKey:Int64)->Int?{nil}
    // PRODUCTION
}
'''.replace('// PRODUCTION',part('    func receive(_ wire:', '    // MARK: Audio'))
fixture+=part('struct CarLifeMessage {','// MARK: - Crypto')+'''
func message(_ id:Int,_ data:Data=Data(),channel:Int=1)->CarLifeMessage{.init(channel:channel,id:id,payload:data)}
let version=CarLifeProtoWriter().number(1,4).number(2,1).data
func features(_ aac:Int64,_ encryption:Int64)->Data{
 CarLifeProtoWriter().bytes(2,CarLifeProtoWriter().text(1,"AAC_SUPPORT").number(2,aac).data).bytes(2,CarLifeProtoWriter().text(1,"CONTENT_ENCRYPTION").number(2,encryption).data).data
}
func rejected(_ body:()throws->Void){do{try body();fatalError("unexpectedly accepted")}catch{}}
let h=Harness();try h.receive(message(98305,version))
// Before authentication: do not reject an early report, do not publish or request encryption.
try h.receive(message(98386,features(0,0)))
try h.receive(message(98386,features(1,1)))
precondition(!h.authenticated && h.capabilities.isEmpty && !h.sent.contains(65642))
rejected{try h.receive(message(98313))}
rejected{try h.receive(message(98380))}
rejected{try h.receive(message(98411,CarLifeProtoWriter().text(1,"key").data))}
rejected{try h.receive(message(98386,features(0,0),channel:2))}
try h.receive(message(98376,CarLifeProtoWriter().text(1,"challenge").data))
rejected{try h.receive(message(98378,CarLifeProtoWriter().number(1,0).data))}
precondition(!h.authenticated && h.capabilities.isEmpty)
try h.receive(message(98378,CarLifeProtoWriter().number(1,1).data))
try h.receive(message(98380))
precondition(h.authenticated && h.capabilities == [true] && h.sent.filter{$0==65642}.count==1)
try h.receive(message(98386,features(0,1)))
precondition(h.capabilities == [true,false] && h.sent.filter{$0==65642}.count==1)
let other=Harness();try other.receive(message(98305,version))
precondition(other.capabilities.isEmpty && !other.sent.contains(65642))
print("PASS: pre-auth feature report retained; latest report applied after challenge/result/acceptance; authentication, encryption request, channel and session isolation preserved")
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);p=t/'main.swift';p.write_text(fixture);flags=build_contracts(r,t)
 subprocess.run(['swiftc','-swift-version','5',*flags,str(p),'-o',str(t/'test')],check=True)
 subprocess.run([str(t/'test')],check=True)

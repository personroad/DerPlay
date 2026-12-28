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
final class PictureStore { func reset() {} }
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
    var parameterSetsSent=true, waitingForKeyframe=false, projectionReady=true
    struct Link { var pendingBytes=0 }; var channels=[2:Link()]; var resets=0,requests=0
    func skipVideo(reason:String,pendingBytes:Int){resets+=1}
    func requestKeyframe(_ reason:String?){requests+=1}
    var encryptionRequested=false
    var pendingPeerFeatures:CarLifeProto?
    var peerVoiceMic:CarLifeCodecEvidence.VoiceMic?
    var reportedBluetoothAudio:Bool?
    var reportedVoiceInputUnavailable:Bool? {peerVoiceMic.map{$0 != .headUnit}}
    var voiceOwner:UUID?, micSink:((Data)->Void)?, callMicUnavailable:((String)->Void)?, siriMicUnavailable:(()->Void)?
    func stopVoiceMic(owner:UUID){micSink=nil;voiceOwner=nil;callMicUnavailable=nil;siriMicUnavailable=nil}
    var permitsDeferredVideoInit=false
    var pendingVideoInit:CarLifeProto?
    private var profile:Profile?
    var crypto=CarLifeCrypto()
    var width=1920,height=1080,maxFPS=30
    let peer="fixture"
    var videoGeometry=CarLifeVideoGeometry(width:1920,height:1080)
    let outputPictures=PictureStore()
    var fps=30,encoderChannel=1,callPlaybackID:UUID?,audioFormats=[Int:Int](),navigationDeadline:Int?,lastBufferedMedia:Data?
    var log:((String)->Void)?,onState:((String)->Void)?,onAACCapability:((Bool?)->Void)?,onH264Request:(()->Void)?,onVideoNegotiation:((ProjectionVideoFormat,ProjectionVideoFormat)->Void)?
    var prepareInitialVideo:((ProjectionVideoFormat)->ProjectionVideoFormat?)?
    var onInitialVideoCommitted:((ProjectionVideoFormat,ProjectionVideoFormat)->Void)?
    var sent=[Int](),capabilities=[Bool?](),replies=[Data](),releaseCount=0,failReply=false
    var onControl:((Int)->Void)?
    init(){onAACCapability={[weak self] in self?.capabilities.append($0)}}
    @discardableResult func send(_ ch:Int,_ id:Int,_ data:Data=Data())->Bool{if id == 65544 {if failReply{return false};replies.append(data)};sent.append(id);return true}
    func receiveVoiceMic(_ data:Data){}
    func startVideo(from:Int){streaming=true;hasRequestedVideo=true}
    func releaseTouches(){releaseCount+=1}
    func touch(_ data:Data,raw:Bool)throws{}
    static func control(forKey:Int64)->Int?{nil}
    // PRODUCTION
}
'''.replace('// PRODUCTION',part('    func receive(_ wire:', '    // MARK: Audio')+part('    func observeVideoDimensions(', '    private func startVideo('))
fixture+=part('struct CarLifeVideoGeometry {','// MARK: - Crypto')+'''
func message(_ id:Int,_ data:Data=Data(),channel:Int=1)->CarLifeMessage{.init(channel:channel,id:id,payload:data)}
let version=CarLifeProtoWriter().number(1,4).number(2,1).data
func features(_ aac:Int64,_ encryption:Int64,_ mic:Int64?=nil,_ transport:Int64?=nil)->Data{
 var writer=CarLifeProtoWriter().bytes(2,CarLifeProtoWriter().text(1,"AAC_SUPPORT").number(2,aac).data).bytes(2,CarLifeProtoWriter().text(1,"CONTENT_ENCRYPTION").number(2,encryption).data)
 if let mic {writer=writer.bytes(2,CarLifeProtoWriter().text(1,"VOICE_MIC").number(2,mic).data)}
 if let transport {writer=writer.bytes(2,CarLifeProtoWriter().text(1,"AUDIO_TRANSMISSION_MODE").number(2,transport).data)}
 return writer.data
}
func rejected(_ body:()throws->Void){do{try body();fatalError("unexpectedly accepted")}catch{}}
let h=Harness();try h.receive(message(98305,version))
// Before authentication: do not reject an early report, do not publish or request encryption.
try h.receive(message(98386,features(0,0)))
try h.receive(message(98386,features(1,1,1,1)))
precondition(h.reportedBluetoothAudio == nil && h.reportedVoiceInputUnavailable == nil)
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
precondition(h.reportedBluetoothAudio == true && h.reportedVoiceInputUnavailable == true)
try h.receive(message(98386,features(0,1)))
precondition(h.capabilities == [true,false] && h.sent.filter{$0==65642}.count==1)
precondition(h.reportedBluetoothAudio == nil && h.reportedVoiceInputUnavailable == nil)
var evidence=[String]();h.log={evidence.append($0)}
var selectedFPS=[Int](),reportedFPS=[Int]();h.onVideoNegotiation={reportedFPS.append($0.fps);selectedFPS.append($1.fps)}
try h.receive(message(98311,CarLifeProtoWriter().number(1,1920).number(2,1080).data))
try h.receive(message(98311,CarLifeProtoWriter().number(1,1920).number(2,1080).number(3,0).data))
try h.receive(message(98311,CarLifeProtoWriter().number(1,1920).number(2,1080).number(3,24).data))
precondition(reportedFPS == [-1,0,24] && selectedFPS == [30,30,30])
// Real receive branch, fake CoreMedia observation: no unsolicited response.
let oldCount=h.replies.count
h.observeVideoDimensions(CGSize(width:1080,height:2210))
precondition(h.replies.count==oldCount && h.videoGeometry.announced.width==1920)
precondition(evidence.contains{$0.contains("native SPS presentation: 1080x2210")})
h.failReply=true
try h.receive(message(98311,CarLifeProtoWriter().number(1,1080).number(2,2210).number(3,24).data))
precondition(h.videoGeometry.announced.width==1920 && h.releaseCount==0)
h.failReply=false
try h.receive(message(98311,CarLifeProtoWriter().number(1,1080).number(2,2210).number(3,24).data))
let reply=try CarLifeProto(parsing:h.replies.last!)
precondition(reply.number(1)==1080 && reply.number(2)==2210 && reply.number(3)==30)
precondition(h.videoGeometry.announced.width==1080 && h.videoGeometry.announced.height==2210 && h.releaseCount==1)
h.observeVideoDimensions(nil)
precondition(h.videoGeometry.observed==nil && h.videoGeometry.announced.width==1080)
precondition(h.videoGeometry.replyRaster.width==1920)
print("PASS: native geometry evidence, normal INIT reply, failed reply preserves coordinate space, missing metadata clears evidence")
try h.receive(message(98313));try h.receive(message(0x1800B,channel:2));precondition(h.resets==0)
try h.receive(message(0x1800B));precondition(h.resets==1 && h.requests==1 && h.waitingForKeyframe && !h.parameterSetsSent)
try h.receive(message(0x1800C,CarLifeProtoWriter().number(1,24).data))
precondition(!h.sent.contains(0x1000D) && evidence.contains{$0.contains("native frame-rate request: 24")})
rejected{try h.receive(message(0x1800C))}
let other=Harness();try other.receive(message(98305,version))
precondition(other.capabilities.isEmpty && !other.sent.contains(65642))
rejected{try other.receive(message(0x1800B))}
rejected{try other.receive(message(0x1800C,CarLifeProtoWriter().number(1,24).data))}
print("PASS: unrestricted/unknown/explicit FPS, native reset dispatch, no fabricated rate-change ACK")
let early=Harness();try early.receive(message(98305,CarLifeProtoWriter().number(1,4).number(2,0).data))
let initRequest=CarLifeProtoWriter().number(1,1080).number(2,2210).number(3,60).data
rejected{try early.receive(message(98311,initRequest,channel:2))}
rejected{try early.receive(message(98311))}
try early.receive(message(98311,initRequest))
precondition(!early.authenticated && early.replies.isEmpty)
rejected{try early.receive(message(98313))}
var commits=0
early.prepareInitialVideo={_ in ProjectionVideoFormat(width:2210,height:1080,fps:60)}
early.onInitialVideoCommitted={raw,selected in
 precondition(raw.width==1080 && raw.height==2210 && selected.width==2210 && selected.height==1080)
 commits += 1; early.prepareInitialVideo=nil
}
try early.receive(message(98376,CarLifeProtoWriter().text(1,"challenge").data))
try early.receive(message(98378,CarLifeProtoWriter().number(1,1).data))
precondition(!early.authenticated && early.replies.isEmpty)
early.failReply=true
try early.receive(message(98380))
precondition(early.authenticated && early.replies.isEmpty && commits==0 && early.videoGeometry.announced.width==1920)
early.failReply=false
try early.receive(message(98311,initRequest))
let selectedReply=try CarLifeProto(parsing:early.replies.last!)
precondition(commits==1 && selectedReply.number(1)==2210 && selectedReply.number(2)==1080 && selectedReply.number(3)==60 && early.videoGeometry.configured.width==2210)
try early.receive(message(98311,initRequest));precondition(commits==1)
let strict=Harness();try strict.receive(message(98305,version));rejected{try strict.receive(message(98311,initRequest))}
print("PASS: 4.0 deferred INIT without auth bypass; 4.1 strict; explicit selected raster committed only after queued reply; retry once")
print("PASS: pre-auth feature report retained; latest report applied after challenge/result/acceptance; authentication, encryption request, channel and session isolation preserved")
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);p=t/'main.swift';p.write_text(fixture);flags=build_contracts(r,t)
 subprocess.run(['swiftc','-swift-version','5',*flags,str(p),'-o',str(t/'test')],check=True)
 subprocess.run([str(t/'test')],check=True)

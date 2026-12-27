#!/usr/bin/env python3
"""Production plist and authenticated CarLife report semantics; not a physical route test."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
read=lambda p:(r/p).read_text()
c=read('App/Protocols/CarPlay/Session/CarPlayControlSession.swift')
u=read('App/DerPlay/UI/ReceiverViewController.swift')
h=read('App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
cl=read('App/Protocols/CarLife/CarLifeOutput.swift')
assert 'body = suppress ? try NativeAccessoryInputPolicy.withoutInput(baseline) : baseline' in c
assert 'system-audio-fallback' in c and 'actual OS route unverified' in c
assert 'NativeNoMicAudioProfile' not in c and 'noMicAudioProfile' not in u
assert 'carPlayAudioChannelSwitch()' in u and 'config.nativeInputPreflightEnabled' in u
assert 'self.carLife.currentSystemAudioReport(run: run)' in h
assert 'negotiationBluetoothAudio = nil' in cl and 'guard negotiationSessionID == sessionID else { return }' in cl
assert 'guard authenticated else { return }' in cl[cl.index('private func applyPeerFeatures'):cl.index('private func sendDevice')]
assert 'bluetoothAudio: session.reportedBluetoothAudio, sessionID: id' in cl
assert 'guard readinessRun == run, negotiationSessionID != nil else { return nil }' in cl
fixture=r'''
import Foundation
@main struct Main {
 static func main() throws {
  for enabled in [true,false] {
   let config=CarPlayInfo.Configuration(width:1080,height:2210,widthPhysicalMM:200,maxFPS:60,audioEnabled:enabled,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:false,oemIconPNG:nil,oemIconLabel:"fixture",view:["widthPixels":1080,"heightPixels":2210])
   let original=CarPlayInfo.build(config)
   let wire=try PropertyListSerialization.data(fromPropertyList:original,format:.binary,options:0)
   for report: Bool? in [nil,false,true] {
    var policy=NativeAccessoryInputPolicy()
    let fallback=policy.declaration(liveUnavailable:report == true)
    let actual=fallback ? try NativeAccessoryInputPolicy.withoutInput(wire) : wire
    if !enabled || report != true { precondition(actual==wire); continue }
    var expected=original
    var profiles=original["audioFormats"] as! [[String:Any]]
    precondition(profiles.count==9 && profiles.filter{$0["audioInputFormats"] != nil}.count==4)
    for i in profiles.indices { profiles[i].removeValue(forKey:"audioInputFormats") }
    expected["audioFormats"]=profiles
    let parsed=try PropertyListSerialization.propertyList(from:actual,format:nil) as! [String:Any]
    precondition(NSDictionary(dictionary:expected).isEqual(to:parsed))
    precondition(CarPlayInfo.inputFieldEvidence(actual).components(separatedBy:":absent").count==10)
   }
  }
  print("PASS: real plist; 4 input fields omitted only for explicit fallback; 9 output formats and all other fields unchanged; manual off/known available/unknown unchanged")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);(t/'main.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(r/'Sources/DerPlayProtocolCore/Localization.swift'),str(r/'App/ProjectionDisplayCompatibility.swift'),str(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
 subprocess.run([str(t/'test')],check=True,timeout=10)
src='import Foundation\nenum CarLifeError: Error { case protocolViolation(String) }\nfunc require(_ condition: Bool, _ reason: String) throws { if !condition { throw CarLifeError.protocolViolation(reason) } }\n'+cl[cl.index('struct CarLifeProto {'):cl.index('// MARK: - Crypto')]+r'''
func feature(_ value:Int64?) -> Data {
 var w=CarLifeProtoWriter().text(1,"AUDIO_TRANSMISSION_MODE")
 if let value { w=w.number(2,value) }; return w.data
}
func report(_ entries:[Data])throws->CarLifeProto {
 var w=CarLifeProtoWriter(); for entry in entries { w=w.bytes(2,entry) }; return try CarLifeProto(parsing:w.data)
}
let cases: [([Data],Bool?)]=[([feature(0)],false),([feature(1)],true),([],nil),([feature(nil)],nil),([feature(2)],nil),([feature(0),feature(1)],nil),([feature(1),feature(1)],nil)]
for (entries,expected) in cases { let p=try report(entries); precondition(CarLifeCodecEvidence.bluetoothAudio(p)==expected) }
for mic:Bool? in [nil,false,true] { for bt:Bool? in [nil,false,true] {
 precondition(CarLifeCodecEvidence.systemAudioReport(micUnavailable:mic,bluetoothAudio:bt)==((mic == true || bt == true) ? true : mic))
}}
print("PASS: 7 real protobuf transport report cases and 9 tri-state fallback combinations")
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);(t/'main.swift').write_text(src)
 subprocess.run(['swiftc','-swift-version','5',str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
 subprocess.run([str(t/'test')],check=True,timeout=10)
print('PASS: source wiring and session isolation (static), no experimental UI; no claim of physical routing')

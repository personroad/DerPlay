#!/usr/bin/env python3
"""Portable tests of real synchronization and JSON parsing; Apple host wiring is static."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
read=lambda p:(r/p).read_text()
h=read('App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
u=read('App/DerPlay/UI/ReceiverViewController.swift')
c=read('App/Protocols/CarPlay/Session/CarPlayControlSession.swift')
b=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
l=(b/'Link/LinkSession.swift').read_text();i=(b/'Protocol/ClientInfo.swift').read_text()
for x in ['easyConnStarted = true\n                self.startEasyConnOutput','self.awaitNativeInputReport(run: startupRun, carLife: false, timeout: 4.0) { launch(configuration) }','if !easyConnAlreadyStarted {','configuration.carLifeEnabled && !carLifeAlreadyStarted','self.runtime.isCurrent(startupRun), !launched','self.awaitNativeInputReport(run: run, carLife: true, timeout: 2.0) { launch(chosen) }','self.awaitNativeInputReport(run: startupRun, carLife: true, timeout: 4.0) { launch(configuration) }','guard runtime.isCurrent(run) else { return nil }','id == previousSession ? previousPolicy : NativeInputSynchronization()','voiceActive: control.hasActiveNativeVoice']:
 assert x in h,x
assert 'configuration.genericEasyConnCanvasPreflightEnabled' in h
assert 'self.awaitGenericEasyConnPreflight' in h
assert 'motorcyclePXC.peerGenericVideoReport()' in h
assert 'genericEasyConnCanvasPreflightEnabled = modeControl.selectedSegmentIndex == 1 && autoMatch' in u
assert 'media?.acceptedAudioEvidence.contains { $0.category == "call" || $0.category == "siri" }' in c
assert 'declaredAccessoryInputUnavailable: Bool? { nativeInputPolicy.declaredUnavailable }' in c
assert 'let report = unavailable()' in c and 'let live = report == true' in c and 'currentReport=' in c
assert 'BikeClientInfo.parse(info.rawJSON)?.reportedCarMicrophoneAdmission' in l and 'conn.reportedMicAdmission = nil' in l
cb=u[u.index('receiver.onNativeInputRenegotiationNeeded = {'):u.index('receiver.onGenericEasyConnVideoNegotiation = {')]
for x in ['localStartupID == startupID','UIApplication.shared.applicationState == .active','!self.isCallTransitionProtected','!self.nativeInputCorrectionAttempted','self.nativeInputCorrectionAttempted = true','self.restartCarPlay']:
 assert x in cb,x
assert cb.index('self.nativeInputCorrectionAttempted = true')<cb.index('self.restartCarPlay')
assert 'receiver.onNativeInputRenegotiationNeeded = nil' in u
assert 'nativeInputCorrectionAttempted = false' in u[u.index('if !projectionRestart.isAutomatic {'):]
fixture='import Foundation\n'+i[i.index('public struct BikeClientInfo:'):i.index('    // MARK: Fields')]+'}\n'+r'''
@main struct Main {
 static func main() throws {
  let reports: [(String,Bool?)]=[("{}",nil),("{supportMic:false}",false),("{supportMic:true}",true),("{supportMic:0}",false),("{supportMic:1}",true),("{supportMic:'FALSE'}",false),("{supportMic:'1'}",true),("{supportMic:null}",nil),("{supportMic:99}",nil),("{supportMic:1.5}",nil),("{supportMic:'invalid'}",nil)]
  for (json,expected) in reports { precondition(BikeClientInfo.parse(json)!.reportedCarMicrophoneAdmission == expected,json) }
  precondition(!NativeInputSynchronization.preflightReady(report:nil,elapsed:0,timeout:4))
  precondition(!NativeInputSynchronization.preflightReady(report:nil,elapsed:3.99,timeout:4))
  precondition(NativeInputSynchronization.preflightReady(report:nil,elapsed:4,timeout:4))
  precondition(NativeInputSynchronization.preflightReady(report:false,elapsed:0,timeout:4))
  precondition(NativeInputSynchronization.preflightReady(report:true,elapsed:0,timeout:4))
  var p=NativeInputSynchronization()
  precondition(p.observe(declared:nil,report:true,voiceActive:false,now:0)==nil)
  precondition(p.observe(declared:false,report:nil,voiceActive:false,now:1)==nil)
  precondition(p.observe(declared:false,report:true,voiceActive:false,now:2)==nil)
  precondition(p.observe(declared:false,report:true,voiceActive:true,now:4)==nil)
  precondition(p.observe(declared:false,report:true,voiceActive:false,now:5)==nil)
  precondition(p.observe(declared:false,report:true,voiceActive:false,now:5.99)==nil)
  precondition(p.observe(declared:false,report:true,voiceActive:false,now:6)==true)
  precondition(p.observe(declared:false,report:nil,voiceActive:false,now:7)==nil)
  precondition(p.observe(declared:false,report:true,voiceActive:false,now:20)==nil)
  precondition(p.observe(declared:false,report:false,voiceActive:false,now:21)==nil)
  precondition(p.observe(declared:true,report:false,voiceActive:false,now:22)==nil)
  precondition(p.observe(declared:true,report:false,voiceActive:false,now:23)==false)
  var newControl=NativeAccessoryInputPolicy()
  precondition(newControl.declaration(liveUnavailable:true))
  let config=CarPlayInfo.Configuration(width:1080,height:2210,widthPhysicalMM:200,maxFPS:60,audioEnabled:true,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:false,oemIconPNG:nil,oemIconLabel:"fixture",view:["widthPixels":1080,"heightPixels":2210])
  let original=CarPlayInfo.build(config)
  let wire=try PropertyListSerialization.data(fromPropertyList:original,format:.binary,options:0)
  let noMic=try NativeAccessoryInputPolicy.withoutInput(wire)
  let parsed=try PropertyListSerialization.propertyList(from:noMic,format:nil) as! [String:Any]
  let old=original["audioFormats"] as! [[String:Any]], new=parsed["audioFormats"] as! [[String:Any]]
  precondition(old.count==9 && new.count==9)
  for (o,n) in zip(old,new) { var expected=o;expected.removeValue(forKey:"audioInputFormats");precondition(NSDictionary(dictionary:expected).isEqual(to:n)) }
  precondition(CarPlayInfo.audioDeclarationEvidence(noMic).components(separatedBy:"/in=0x0").count==10)
  print("PASS: 11 explicit/unknown CLIENT_INFO cases, bounded preflight, quiet mismatch/voice protection, unknown reset, reverse change, fresh native declaration, 9 unchanged output masks")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);(t/'main.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(b/'Util/OrderedJSON.swift'),str(b/'Protocol/PxcOrgJSON.swift'),str(r/'Sources/DerPlayProtocolCore/Localization.swift'),str(r/'App/ProjectionDisplayCompatibility.swift'),str(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
 subprocess.run([str(t/'test')],check=True,timeout=10)
print('PASS: host wiring assertions (not iOS execution)')

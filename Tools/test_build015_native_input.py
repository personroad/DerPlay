#!/usr/bin/env python3
"""Native accessory declaration / application-capture gate. No claim about actual iOS route selection."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
read=lambda p:(r/p).read_text()
a=read('App/Protocols/CarPlay/Media/CarPlayAudio.swift')
m=read('App/Protocols/CarPlay/Media/CarPlayMediaSession.swift')
c=read('App/Protocols/CarPlay/Session/CarPlayControlSession.swift')
h=read('App/Protocols/CarPlay/Receiver/NativeReceiver.swift')
cl=read('App/Protocols/CarLife/CarLifeOutput.swift')
l=read('App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore/Link/LinkSession.swift')
assert 'control.isEncrypted && authenticated ? nativeInputPolicy.declaration(liveUnavailable: live) : live' in c
assert 'suppress ? try NativeAccessoryInputPolicy.withoutInput(baseline) : baseline' in c
assert 'nativeInputPolicy.suppressCapture(liveUnavailable:' in c
assert 'privatePlayback: requestedMicrophone.privatePlayback, capturePort: nil' in m
assert 'requested: requestedMicrophone.requested' in m
assert 'microphonePort: microphone.capturePort' in m
assert 'nativeVoiceRoutingOnly: privateVehicleVoice && self.nativeAccessoryInputSuppressed != nil' in m
assert 'if suppressAccessoryInput && requestedMicrophone.requested' in m
assert 'actual OS microphone unknown' in m
assert 'if let callMic' in a and 'else if let vehicleMic' in a
assert 'microphone.preferBuiltInVoiceFallback = preferBuiltInVoiceFallback && !nativeVoiceRoutingOnly' in a
fallback=a[a.index('    private func startCallMic('):a.index('    private func startSystemMicrophone()')]
assert fallback.index('self.retireVehicleMic()') < fallback.index('if self.nativeVoiceRoutingOnly') < fallback.index('self.startSystemMicrophone()')
assert 'return\n                }' in fallback[fallback.index('if self.nativeVoiceRoutingOnly'):]
assert 'if let forward = onBrowserAudio ?? onVehicleVoice' in a
assert 'self.runtime.isCurrent(run)' in h and 'resolved.usesGenericEasyConnAudio' in h
assert 'self.carLife.currentSystemAudioReport(run: run)' in h
assert 'negotiationVoiceInputUnavailable = nil' in cl and 'self.recordVoiceInputUnavailable(session.reportedVoiceInputUnavailable, bluetoothAudio: session.reportedBluetoothAudio, sessionID: id)' in cl
assert 'guard authenticated else { return }' in cl[cl.index('private func applyPeerFeatures'):cl.index('private func sendDevice')]
assert 'Set(connections.values.compactMap { $0.reportedMicAdmission })' in l
assert 'connections[conn.id] === conn' in l and 'conn.reportedMicAdmission = admission' in l
assert 'return reports.count == 1 ? reports.first : nil' in l
# Real production declaration, not a reimplementation. Compile with actual helper dependencies.
fixture=r'''
import Foundation
@main struct Main {
 static func main() throws {
  let config = CarPlayInfo.Configuration(width:1080,height:2210,widthPhysicalMM:200,maxFPS:60,audioEnabled:true,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:false,oemIconPNG:nil,oemIconLabel:"fixture",view:["widthPixels":1080,"heightPixels":2210])
  let original=CarPlayInfo.build(config)
  let wire=try PropertyListSerialization.data(fromPropertyList:original,format:.binary,options:0)
  let actual=try NativeAccessoryInputPolicy.withoutInput(wire)
  let parsed=try PropertyListSerialization.propertyList(from:actual,format:nil) as! [String:Any]
  let old=original["audioFormats"] as! [[String:Any]], new=parsed["audioFormats"] as! [[String:Any]]
  precondition(old.count==9 && new.count==9)
  precondition(old.filter{$0["audioInputFormats"] != nil}.count==4)
  for (o,n) in zip(old,new) { var expected=o;expected.removeValue(forKey:"audioInputFormats");precondition(NSDictionary(dictionary:expected).isEqual(to:n)) }
  var expected=original; expected["audioFormats"]=new
  precondition(NSDictionary(dictionary:expected).isEqual(to:parsed))
  precondition(CarPlayInfo.audioDeclarationEvidence(actual).components(separatedBy:"/in=0x0").count==10)
  precondition(CarPlayInfo.audioDeclarationEvidence(wire).contains("speechRecognition:out=0x20000040/in=0x20000040"))
  var off=original;off.removeValue(forKey:"audioFormats")
  let offWire=try PropertyListSerialization.data(fromPropertyList:off,format:.binary,options:0)
  precondition(try NativeAccessoryInputPolicy.withoutInput(offWire)==offWire)
  var p=NativeAccessoryInputPolicy()
  precondition(!p.suppressCapture(liveUnavailable:false))
  precondition(p.declaration(liveUnavailable:true))
  precondition(p.declaration(liveUnavailable:false)) // no stale upgrade inside same control
  precondition(p.suppressCapture(liveUnavailable:false))
  var q=NativeAccessoryInputPolicy()
  precondition(!q.declaration(liveUnavailable:false))
  precondition(!q.declaration(liveUnavailable:true)) // late report must not silently renegotiate
  precondition(q.suppressCapture(liveUnavailable:true))
  precondition(!q.suppressCapture(liveUnavailable:false))
  print("PASS: actual 9-profile plist: remove only four input masks; all outputs/resources/features/geometry unchanged; disabled audio preserved; frozen and late capability decisions")
 }
}
'''.replace('precondition(try NativeAccessoryInputPolicy.withoutInput(offWire)==offWire)','let offActual=try NativeAccessoryInputPolicy.withoutInput(offWire);precondition(offActual==offWire)')
with tempfile.TemporaryDirectory() as d:
 t=Path(d);(t/'main.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(r/'Sources/DerPlayProtocolCore/Localization.swift'),str(r/'App/ProjectionDisplayCompatibility.swift'),str(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
 subprocess.run([str(t/'test')],check=True,timeout=10)
# Actual guard with recording stubs. The only allowed activation remains the existing unscoped path.
method=a[a.index('    private func startSystemMicrophone()'):a.index('    private func externalMicSink(')].replace('private func','func',1)
fixture=r'''
import Foundation
final class Gate {var allowsActivation=true;var activationState:String{"interrupted"}}
final class NativeMicrophone {var onLog:((String)->Void)?;var starts=0;func start(){starts+=1}}
final class Audio {
 var nativeVoiceRoutingOnly=false, active=true, isRetiring=false, microphoneStartRequested=false
 var startMicrophoneWithoutDownlink=true, reportedBlockedVoiceInput=false
 let microphone:NativeMicrophone?=NativeMicrophone();let interruptionGate=Gate()
 var onLog:((String)->Void)?;let queue=DispatchQueue(label:"fixture")
'''+method+r'''
}
let owned=Audio();owned.nativeVoiceRoutingOnly=true;owned.startSystemMicrophone();precondition(!owned.microphoneStartRequested)
let blocked=Audio();blocked.interruptionGate.allowsActivation=false;blocked.startSystemMicrophone();precondition(!blocked.microphoneStartRequested && blocked.reportedBlockedVoiceInput)
let allowed=Audio();allowed.startSystemMicrophone();precondition(allowed.microphoneStartRequested)
RunLoop.current.run(until:Date().addingTimeInterval(0.05))
precondition(owned.microphone!.starts==0 && blocked.microphone!.starts==0 && allowed.microphone!.starts==1)
print("PASS: actual startSystemMicrophone guard (native route only, interruption, unscoped permission path; recording stubs)")
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);(t/'guard.swift').write_text(fixture)
 subprocess.run(['swift',str(t/'guard.swift')],check=True,timeout=90)
print('PASS: current report isolation, private input gating, no application fallback, unchanged downlink wiring (static)')

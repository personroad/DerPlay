#!/usr/bin/env python3
"""Real serialized no-mic trial profiles; scope wiring is static, not iOS routing."""
from pathlib import Path
import subprocess,tempfile
r=Path(__file__).resolve().parents[1]
read=lambda p:(r/p).read_text()
c=read('App/Protocols/CarPlay/Session/CarPlayControlSession.swift')
h=read('App/DerPlay/Adapters/ReceiverAppHost.swift')
e=read('App/Protocols/CarPlay/Session/CarPlayReceiverEngine.swift')
u=read('App/DerPlay/UI/ReceiverViewController.swift')
m=read('App/Protocols/CarPlay/Media/CarPlayMediaSession.swift')
a=read('App/Protocols/CarPlay/Media/CarPlayAudio.swift')
for x in ['nativeNoMicAudioProfile.declaration(baseline, unavailable: suppress)','CarPlayInfo.inputFieldEvidence(body)','nativeInputPolicy.suppressCapture(liveUnavailable:', 'captureSuppressed=', 'CarPlay app state evidence:']:
 assert x in c,x
assert 'NativeAccessoryInputPolicy.withoutInput(baseline)' not in c
assert 'nativeNoMicAudioProfile: configuration.nativeNoMicAudioProfile' in h and 'nativeNoMicAudioProfile: configuration.nativeNoMicAudioProfile' in e
assert 'config.nativeNoMicAudioProfile = noMicAudioProfile' in u
assert 'modeControl.selectedSegmentIndex == 1' in u[u.index('private var noMicAudioProfileKey'):u.index('private let videoOutputSwitch')]
assert 'key == self.noMicAudioProfileKey' in u and 'self.connectionSettingsEditable' in u[u.index('private func noMicAudioProfileMenu'):u.index('private let videoOutputSwitch')]
assert 'capturePort: nil) : requestedMicrophone' in m and 'nativeVoiceRoutingOnly: privateVehicleVoice && self.nativeAccessoryInputSuppressed != nil' in m
assert 'guard !nativeVoiceRoutingOnly, let microphone, active, !isRetiring, !microphoneStartRequested' in a
fixture=r'''
import Foundation
@main struct Main {
 static func main() throws {
  for enabled in [true,false] {
   let config=CarPlayInfo.Configuration(width:1080,height:2210,widthPhysicalMM:200,maxFPS:60,audioEnabled:enabled,deviceID:"fixture",name:"fixture",rightHandDrive:false,hevc:false,oemIconPNG:nil,oemIconLabel:"fixture",view:["widthPixels":1080,"heightPixels":2210])
   let original=CarPlayInfo.build(config)
   let wire=try PropertyListSerialization.data(fromPropertyList:original,format:.binary,options:0)
   for mode in NativeNoMicAudioProfile.allCases {
    let available=try mode.declaration(wire,unavailable:false)
    precondition(available==wire)
    let actual=try mode.declaration(wire,unavailable:true)
    if !enabled || mode == .playbackCompatibility { precondition(actual==wire) }
    guard enabled else { continue }
    var expected=original
    var profiles=original["audioFormats"] as! [[String:Any]]
    precondition(profiles.count==9)
    var changes=0
    for i in profiles.indices {
     let role=profiles[i]["audioType"] as! String
     if profiles[i]["audioInputFormats"] != nil && (mode == .allExplicitZero || (mode == .voiceRolesExplicitZero && ["telephony","speechRecognition"].contains(role))) {
      profiles[i]["audioInputFormats"]=0; changes+=1
     }
    }
    precondition(changes == (mode == .allExplicitZero ? 4 : mode == .voiceRolesExplicitZero ? 2 : 0))
    expected["audioFormats"]=profiles
    let parsed=try PropertyListSerialization.propertyList(from:actual,format:nil) as! [String:Any]
    precondition(NSDictionary(dictionary:expected).isEqual(to:parsed),mode.evidenceName)
    let evidence=CarPlayInfo.inputFieldEvidence(actual)
    precondition(evidence.contains("101/compatibility:absent"))
    precondition(evidence.contains("102/media:absent"))
    precondition(evidence.contains(mode == .allExplicitZero ? "100/compatibility:0x0" : "100/compatibility:0x54"))
    precondition(evidence.contains(mode == .playbackCompatibility ? "100/speechRecognition:0x20000040" : "100/speechRecognition:0x0"))
    print("PASS \(mode.evidenceName): \(changes) explicit changes; full plist equal except expected masks; \(evidence)")
   }
  }
  precondition(NativeNoMicAudioProfile(rawValue:99)==nil)
  var p=NativeAccessoryInputPolicy()
  precondition(p.declaration(liveUnavailable:true) && p.suppressCapture(liveUnavailable:false))
  var q=NativeAccessoryInputPolicy()
  precondition(!q.declaration(liveUnavailable:false) && q.suppressCapture(liveUnavailable:true))
  print("PASS: audio off unchanged, available/unknown-compatible unchanged, frozen admission and late withdrawal")
 }
}
'''
with tempfile.TemporaryDirectory() as d:
 t=Path(d);(t/'main.swift').write_text(fixture)
 subprocess.run(['swiftc','-swift-version','5','-parse-as-library',str(r/'Sources/DerPlayProtocolCore/Localization.swift'),str(r/'App/ProjectionDisplayCompatibility.swift'),str(r/'App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift'),str(t/'main.swift'),'-o',str(t/'test')],check=True,timeout=90)
 subprocess.run([str(t/'test')],check=True,timeout=10)
print('PASS: scoped UI and provider wiring, no permission/route bypass (static)')

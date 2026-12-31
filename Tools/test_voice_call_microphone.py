#!/usr/bin/env python3
"""Production admission and gate state methods; no Apple capture/peer success claim."""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
c=(r/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
a=(r/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
m=(r/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
h=(r/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
b=r/'App/Protocols/EasyConn/Core/Sources/DerPlayEasyConnCore'
l=(b/'Link/LinkSession.swift').read_text()
i=(b/'Protocol/ClientInfo.swift').read_text()
bridge=(r/'App/Protocols/EasyConn/EasyConnPxcBridge.swift').read_text()
output=(r/'App/Protocols/EasyConn/EasyConnVideoOutput.swift').read_text()
assert 'peerVoiceMic = CarLifeCodecEvidence.voiceMic(featurePayload)' in c
assert 'guard authenticated else { return }' in c[c.index('private func applyPeerFeatures'):c.index('private func sendDevice')]
assert 'readinessRun == run && peerAllowsCarMic' in c
assert 'voiceMicAdmitted && (callPlayback != nil || useSiriMic)' in m
assert 'if voiceMicAdmitted, callPlayback == nil, voice != nil' in m
assert 'isCurrent() && self?.carLife.allowsVehicleMic(run: run) == true' in h
assert 'guard info.admitsCarMicrophone else' in l and 'guard session.admitsGenericCarMicrophone else' in output
assert 'guard profile.negotiatedFPSLimit != nil else { return true }' in output
assert 'guard interruptionGate.allowsActivation else' in a and 'ticket.claim()' in a
assert 'retryPermittedVoiceResume: privateVehicleVoice && self.prefersSystemVoiceFallback' in m
assert 'self.cancelCallMic == nil, !self.microphoneStartRequested' in a
assert 'interruptionGate.removeResumeObserver(id)' in a
assert 'options.protectTelephonyLaneFromProgram = true' in bridge
assert l.index('if WiFiAudioLaneAdmission.programBlocked') < l.index('let sameFormat = wifiAudio[type]')
assert 'callOwnsPlayback' in l
# Audio category observability must not infer a peer volume domain from SETUP/ACK.
assert 'CarPlay audio role SETUP:' in m and 'admission only, vehicle volume unverified' in m
assert 'let observedRole = ["compatibility", "default", "media", "alert", "navigation", "telephony", "speechrecognition"]' in m
assert 'audioRoleEvidence.updateValue(observedRole, forKey: streamType)' in m
assert 'audioRoleEvidence.removeValue(forKey: type.intValue)' in m and 'audioRoleEvidence.removeAll()' in m
assert 'reason=replaced' in m and 'reason=teardown' in m and 'reason=session-stop' in m
control=(r/'App/Protocols/CarPlay/Session/CarPlayControlSession.swift').read_text()
assert 'if audioEnabled || nativeAccessoryInputUnavailable != nil' in control
assert 'telephony, channel=3 shared media lane; TCP write completed, vehicle call volume unverified' in c
assert 'Siri/VR, channel=5; format queued, vehicle voice volume unverified' in c
assert 'let localRole = audio.telephony ? "telephony" : (type == 1 ? "prompt" : "media")' in l
assert 'vehicle volume unverified' in l
print('PASS: native category lifecycle and existing protocol lane evidence (static only)')
src='import Foundation\n'+a[a.index('final class MediaAudioInterruptionGate'):a.index('// Local render backlog')]+"\n"
src+='enum CarLifeError: Error { case protocolViolation(String) }\nfunc require(_ condition: Bool, _ reason: String) throws { if !condition { throw CarLifeError.protocolViolation(reason) } }\n'
src+=c[c.index('struct CarLifeProto {'):c.index('// MARK: - Crypto')]
src+=i[i.index('public struct BikeClientInfo:'):i.index('    // MARK: Fields')]+"}\n"
src+=l[l.index('struct WiFiAudioLaneAdmission'):l.index('final class LinkSession:')]
src+=r'''
func feature(_ n:Int64?) -> Data {
    var w=CarLifeProtoWriter().text(1,"VOICE_MIC")
    if let n { w=w.number(2,n) }
    return w.data
}
func report(_ entries:[Data])throws->CarLifeProto {
    var w=CarLifeProtoWriter()
    for entry in entries { w=w.bytes(2,entry) }
    return try CarLifeProto(parsing:w.data)
}
for (v,expected) in [(0,CarLifeCodecEvidence.VoiceMic.headUnit),(1,.mobile),(2,.unsupported)] {
    let p=try report([feature(Int64(v))]); precondition(CarLifeCodecEvidence.voiceMic(p)==expected)
}
for entries in [[],[feature(nil)],[feature(99)],[feature(0),feature(1)],[feature(1),feature(1)]] {
    let p=try report(entries); precondition(CarLifeCodecEvidence.voiceMic(p)==nil)
}
for (json,admitted) in [("{}",false),("{supportMic:false}",false),("{supportMic:true}",true),("{supportMic:0}",false),("{supportMic:1}",true),("{supportMic:'true'}",true),("{supportMic:'1'}",true),("{supportMic:null}",false),("{supportMic:'invalid'}",false)] {
    precondition(BikeClientInfo.parse(json)!.admitsCarMicrophone==admitted,json)
}
let gate=MediaAudioInterruptionGate()
var callbacks=0
let id=gate.observePermittedResume { callbacks += 1; precondition(gate.allowsActivation) }
precondition(gate.allowsActivation)
gate.update(began:true,mayResume:false); precondition(!gate.allowsActivation && gate.activationState=="interrupted")
gate.update(began:false,mayResume:false); precondition(!gate.allowsActivation && callbacks==0 && gate.activationState=="resumeDenied")
gate.update(began:false,mayResume:true); precondition(!gate.allowsActivation && callbacks==0)
gate.update(began:true,mayResume:false); gate.update(began:false,mayResume:true)
precondition(gate.allowsActivation && callbacks==1)
gate.update(began:false,mayResume:true); precondition(callbacks==1)
gate.removeResumeObserver(id); gate.update(began:true,mayResume:false); gate.update(began:false,mayResume:true)
precondition(callbacks==1)
for protect in [false,true] { for type in [1,4] { for incoming in [false,true] { for active in [false,true] {
    precondition(WiFiAudioLaneAdmission.programBlocked(protect:protect,type:type,telephony:incoming,activeTelephony:active)==(protect && type==4 && !incoming && active))
}}}}
print("PASS: actual CarLife raw feature selection (3 values/5 invalid cases), actual EasyConn JSON admission (9 vectors), interruption gate permitted resume/deny/removal, 16 lane ownership vectors")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(src)
    exe=Path(d)/'test'
    subprocess.run(['swiftc','-swift-version','5',str(b/'Util/OrderedJSON.swift'),str(b/'Protocol/PxcOrgJSON.swift'),str(p),'-o',str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

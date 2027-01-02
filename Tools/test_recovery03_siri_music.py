#!/usr/bin/env python3
"""Run production mode/SETUP decision expressions in portable Swift; Apple I/O stays untested."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
config=(root/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
receiver=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
media=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
audio=(root/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
profile=(root/'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
fixed=config[config.index('    var fixedProtocolMusicSampleRates:'):config.index('    var motorcycleAddress:')]
rates=config[config.index('    var browserMusicSampleRate:'):config.index('    // Existing browser report, scoped')]
cases=profile[profile.index('enum MotorcycleProfile:'):profile.index('    private var derPlayDefinition:')]
mode=receiver[receiver.index('        let genericSiri ='):receiver.index('        let pxcAudio =')]
selection=media[media.index('                let useSiriMic ='):media.index('                let callMic: CarPlayCallMicSource?')]
fixture=cases+'}\n'+'''struct ReceiverConfiguration {
    var carLifeEnabled = false
    var motorcycleProfile: MotorcycleProfile? = nil
    var usesCarLinkAAC = false
    var audioEnabled = true
    var effectiveBrowserAudio = false
'''+fixed+rates+'''
}
func siriEnabled(_ configuration: ReceiverConfiguration) -> Bool {
'''+mode+'''
    return genericSiri
}
func selectedMic(usesCallMicForSiri: Bool, streamType: Int, voiceType: String, hasVoice: Bool, hasCallPlayback: Bool, hasPort: Bool, rate: Int, available: Bool, admitted: Bool = true) -> Int? {
    let isSiri = streamType == 100 && voiceType == "speechrecognition"
    let privateVehicleVoice = streamType == 100 && (voiceType == "telephony" || isSiri)
    let vehicleMicAdmission: (() -> Bool)? = { admitted }
    let voice: Int? = hasVoice ? 1 : nil
    let callPlayback: Int? = hasCallPlayback ? 1 : nil
    let microphone = (capturePort: hasPort ? Optional(42) : nil, unused: 0)
    let format = (sampleRate: rate, unused: 0)
    let vehicleCallMicSource: ((Int) -> Int?)? = available ? { $0 } : nil
'''+selection+'''
    return rawCallMic
}
var modes=0
for p in [nil]+MotorcycleProfile.allCases.map(Optional.some) {
 for carLife in [false,true] { for link in [false,true] { for enabled in [false,true] { for browser in [false,true] { for rate in [nil,44100,48000,96000] as [Int?] {
    let cfg=ReceiverConfiguration(carLifeEnabled:carLife,motorcycleProfile:p,usesCarLinkAAC:link,audioEnabled:enabled,effectiveBrowserAudio:browser,browserMusicSampleRate:rate)
    let generic=enabled && !link && !carLife && (p == .easyConnGeneric || p == .automotiveEasyConn)
    precondition(siriEnabled(cfg)==generic)
    let expected: [Int]?
    if !enabled || link { expected=nil }
    else if (carLife && p == nil) || generic { expected=[44100,48000] }
    else if browser && !carLife && p == nil, let rate, [44100,48000].contains(rate) { expected=[rate] }
    else { expected=nil }
    // effectiveBrowserAudio already rejects CarLife in the real configuration.
    if !(carLife && browser) { precondition(cfg.nativeMusicSampleRates==expected) }
    modes+=1
 }}}}}
}
func privateVehicleVoiceCase(_ stream:Int,_ type:String)->Bool { stream == 100 && ["telephony","speechrecognition"].contains(type) }
var decisions=0
for enabled in [false,true] { for stream in [100,101,102] { for type in ["speechrecognition","telephony","navigation","media"] { for voice in [false,true] { for call in [false,true] { for port in [false,true] { for available in [false,true] { for rate in [16000,24000,48000] {
    let expected = (call || (enabled && stream == 100 && type == "speechrecognition" && voice)) && port && available ? rate : nil
    precondition(selectedMic(usesCallMicForSiri:enabled,streamType:stream,voiceType:type,hasVoice:voice,hasCallPlayback:call,hasPort:port,rate:rate,available:available)==expected)
    let denied = privateVehicleVoiceCase(stream, type) ? nil : expected
    precondition(selectedMic(usesCallMicForSiri:enabled,streamType:stream,voiceType:type,hasVoice:voice,hasCallPlayback:call,hasPort:port,rate:rate,available:available,admitted:false)==denied)
    decisions+=2
}}}}}}}}
print("PASS: \\(modes) mode/rate vectors (contradictory browser/CarLife cases excluded from rate assertion); \\(decisions) actual SETUP microphone selection vectors")
'''
assert 'callSource.usesCallMicForSiri = genericSiri || (configuration.effectiveBrowserAudio && !sendsCarLifeAudio && !configuration.usesCarLinkAAC && configuration.motorcycleProfile == nil)' in receiver
assert 'if isSiri { browserCallRecipient = recipient }' in receiver
assert 'preferBuiltInVoiceFallback: privateVehicleVoice && (self.usesCallMicForSiri || self.prefersSystemVoiceFallback)' in media
assert 'if genericSiri, isPrompt, pxcAudio != nil' in receiver
assert 'return self?.motorcyclePXC.wifiNavigationOutput(isCurrent: isCurrent)' in receiver
assert 'return isPrompt && type != "speechrecognition" ? navigation : nil' in receiver
assert 'self.startCallMic(callMic, microphone: microphone)' in audio
assert 'self.startSystemMicrophone()' in audio[audio.index('private func startCallMic'):audio.index('private func externalMicSink')]
assert 'let browserAudioReport = config.browserAudio && primaryViewer != nil ? reportedBrowserDisplay : nil' in host
assert 'config.browserMusicSampleRate = browserAudioReport?.nativeMusicRate' in host
assert 'reportedBrowserDisplay = nil' in host
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)

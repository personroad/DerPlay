#!/usr/bin/env python3
"""Portable execution of actual configuration choices and current generic media route."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
config=(root/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
profile=(root/'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
receiver=(root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
media=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
fixed=config[config.index('    var fixedProtocolMusicSampleRates:'):config.index('    var motorcycleAddress:')]
rates=config[config.index('    var browserMusicSampleRate:'):config.index('    var eryaVideoPort:')]
cases=profile[profile.index('enum MotorcycleProfile:'):profile.index('    private var derPlayDefinition:')]
route=receiver[receiver.index('                if genericSiri, stream == 100, type == "media", let pxcAudio {'):receiver.index('                let isCall = stream == 100 && type == "telephony"')]
fixture=cases+'}\n'+'''struct ReceiverConfiguration {
    var carLifeEnabled = false
    var motorcycleProfile: MotorcycleProfile? = nil
    var usesCarLinkAAC = false
    var audioEnabled = true
    var effectiveBrowserAudio = false
'''+fixed+rates+'''
}
var count=0
for p in [nil]+MotorcycleProfile.allCases.map(Optional.some) {
 for carLife in [false,true] { for link in [false,true] { for enabled in [false,true] { for browser in [false,true] {
    for evidence in [nil,false,true] as [Bool?] { for channels in [nil,1,2,8] as [Int?] { for rate in [nil,44100,48000] as [Int?] {
      var cfg=ReceiverConfiguration(carLifeEnabled:carLife,motorcycleProfile:p,usesCarLinkAAC:link,audioEnabled:enabled,effectiveBrowserAudio:browser)
      cfg.browserAAC48=evidence; cfg.browserMusicChannels=channels; cfg.browserMusicSampleRate=rate
      let expected: Int?
      if !enabled || link { expected=nil }
      else if !carLife && (p == .easyConnGeneric || p == .automotiveEasyConn) { expected=0xc00000 }
      else if carLife && p == nil { expected=0xc00000 }
      else if browser && !carLife && p == nil { expected=0xc00000 }
      else { expected=nil }
      precondition(cfg.nativeMusicAACMask(rates:cfg.nativeMusicSampleRates,channels:cfg.nativeMusicChannels) == expected)
      let expectedChannels = enabled && !link && browser && !carLife && p == nil && (channels == 1 || channels == 2) ? channels : nil
      precondition(cfg.nativeMusicChannels == expectedChannels)
      count+=1
    }}}
 }}}}
}
var cfg=ReceiverConfiguration(effectiveBrowserAudio:true)
cfg.browserAAC48=true
cfg.browserMaximumChannels=1; precondition(cfg.nativeMusicChannels==1 && cfg.nativeMusicAACMask(rates:cfg.nativeMusicSampleRates,channels:cfg.nativeMusicChannels)==0xc00000)
cfg.browserMusicChannels=2; precondition(cfg.nativeMusicChannels==nil && cfg.nativeMusicAACMask(rates:cfg.nativeMusicSampleRates,channels:cfg.nativeMusicChannels)==0xc00000)
cfg.browserMaximumChannels=8; precondition(cfg.nativeMusicChannels==2 && cfg.nativeMusicAACMask(rates:cfg.nativeMusicSampleRates,channels:cfg.nativeMusicChannels)==0xc00000)
cfg.browserMusicChannels=nil; precondition(cfg.nativeMusicChannels==nil)
func mediaRoute(genericSiri: Bool, stream: Int, type: String, pxcAudio: ((Int)->Void)?) -> ((Int?,UInt64)->Void)? {
'''+route+'''
    return nil
}
var routeCount=0
for generic in [false,true] { for stream in [100,101,102] { for type in ["media","telephony","speechrecognition","navigation","default", "compatibility"] { for available in [false,true] {
    var frames=0
    let sink: ((Int)->Void)? = available ? { frames += $0 } : nil
    let selected=mediaRoute(genericSiri:generic,stream:stream,type:type,pxcAudio:sink)
    let expected=generic && stream==100 && type=="media" && available
    precondition((selected != nil)==expected)
    selected?(nil,0); selected?(3,0)
    precondition(frames==(expected ? 3 : 0)); routeCount+=1
}}}}
print("PASS: \\(count) mode/rate/channel/AAC evidence vectors, four max-channel cases, \\(routeCount) generic Type100 route vectors")
'''
assert '(!microphone.privatePlayback || privateVehicleVoice) ? vehicleVoiceSink?(streamType, voiceType, voiceOwner)' in media
assert 'carLifeAACCapability' not in config and 'carLifeAACCapability' not in receiver
car=(root/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
assert 'currentAACCapability(run: run) == true' in car
assert 'negotiationAACCapability == true' in car
assert 'if packet.streamID == 102 { pxcAudio(packet.buffer) }' in receiver
assert 'let genericSiri = configuration.audioEnabled && configuration.usesGenericEasyConnAudio' in receiver
assert '!usesCarLinkAAC && !carLifeEnabled && motorcycleProfile?.usesGenericEasyConnMedia == true' in config
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)

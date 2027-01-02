#!/usr/bin/env python3
"""Portable compilation of production evidence model and CarLife/browser read-only accessors.
The Apple media setup and retirement ownership checks below are static only.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
def text(p): return (root/p).read_text()
contract=root/'Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift'
car=text('App/Protocols/CarLife/CarLifeOutput.swift')
property_code=car[car.index('    var declaredAudioChannels:'):car.index('    private var callPlaybackID:')]
video=text('App/DerPlay/Outputs/Browser/VideoOutputServer.swift')
parser=video.split('audioCurrentChannels: ',2)[2].split(',\n                supportsAAC:',1)[0]
numeric_helpers=video[video.index('            func number(_ key:'):video.index('            func bool(_ key:')]
# The only extracted methods are actual production expressions; protocol state is a fixture.
fixture='''import Foundation
import CoreFoundation
final class Session {
    struct Format { var channels: Int }
    struct Link { var ready: Bool }
    var active = true, authenticated = true, voiceReady = false
    var audioFormats: [Int: Format] = [:]
    var channels: [Int: Link] = [:]
    var voiceFormat: Format?
'''+property_code+'''}
func browserChannel(_ object: [String: Any]) -> Int? {
'''+numeric_helpers+'''    return '''+parser+'''
}
let s = Session()
precondition(s.declaredAudioChannels.isEmpty)
s.audioFormats=[3:.init(channels:2),4:.init(channels:1)]
s.channels=[3:.init(ready:true),4:.init(ready:false)]
precondition(s.declaredAudioChannels == [3:2])
s.channels[4]?.ready=true
precondition(s.declaredAudioChannels == [3:2,4:1])
s.voiceFormat = .init(channels:1); s.voiceReady=true
precondition(s.declaredAudioChannels == [3:2,4:1,5:1])
s.voiceReady=false; s.channels.removeValue(forKey:3)
precondition(s.declaredAudioChannels == [4:1])
s.authenticated=false; precondition(s.declaredAudioChannels.isEmpty)
s.authenticated=true; s.active=false; precondition(s.declaredAudioChannels.isEmpty)
let cases:[(Int,String,String)]=[(102,"media","music"),(100,"media","music"),(101,"media","sharedPrompt"),(100,"telephony","call"),(100,"speechrecognition","siri"),(100,"navigation","navigation"),(101,"navigation","navigation"),(100,"alert","alert"),(101,"alert","alert"),(101,"default","sharedPrompt"),(100,"compatibility","mainUnknown"),(101,"telephony","sharedPrompt")]
for (id,type,result) in cases { precondition(ReceiverAudioStreamEvidence.category(stream:id,type:type)==result) }
var e=ReceiverAudioStreamEvidence(stream:100,category:"call",codec:"PCM16 BE",sampleRate:16000,channels:1,outputRoute:"directed",inputRequested:true,initialInputRoute:"external")
precondition(e.submittedMicrophoneSource == nil)
precondition(e.observedOutput == nil && e.outputMatchesSetupShape == nil)
e.observedOutput = .init(stage:"forwarded-buffer-submission",representation:"PCM",sampleRate:16000,channels:1,bitsPerChannel:16,interleaved:true)
precondition(e.outputMatchesSetupShape == true && e.observedOutput?.bitsPerChannel == 16)
e.observedOutput = .init(stage:"native-player-buffer-submission",representation:"PCM",sampleRate:48000,channels:2,bitsPerChannel:32,interleaved:false)
precondition(e.outputMatchesSetupShape == false)
e.observedOutput = .init(stage:"authenticated-compressed-submission",representation:"AAC-LC (SETUP)")
precondition(e.outputMatchesSetupShape == nil)

e.submittedMicrophoneSource="external"; precondition(e.submittedMicrophoneSource == "external")
e.submittedMicrophoneSource="system"; precondition(e.initialInputRoute == "external" && e.submittedMicrophoneSource == "system")
for value in [NSNumber(value:true),NSNumber(value:0),NSNumber(value:-1),NSNumber(value:1.5)] { precondition(browserChannel(["audioCurrentChannels":value]) == nil) }
precondition(browserChannel([:]) == nil)
precondition(browserChannel(["audioCurrentChannels":NSNumber(value:2)]) == 2)
print("PASS: CarLife declared-channel lifecycle, 12 native stream categories, submission source, browser numeric validation")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d); (p/'main.swift').write_text(fixture)
    subprocess.run(['swiftc',str(contract),str(p/'main.swift'),'-o',str(p/'test')],check=True)
    subprocess.run([str(p/'test')],check=True)
media=text('App/Protocols/CarPlay/Media/CarPlayMediaSession.swift'); audio=text('App/Protocols/CarPlay/Media/CarPlayAudio.swift'); receiver=text('App/Protocols/CarPlay/Receiver/NativeReceiver.swift'); host=text('App/DerPlay/UI/ReceiverViewController.swift')
assert 'audio.values.compactMap { $0.audioEvidence }' in media
assert media.index('if self.audioEvidenceEnabled') < media.index('self.audio.updateValue(output, forKey: streamType)?.stop()')
assert 'self.verifiedControlSessionID' in receiver and 'media.audioEvidenceEnabled' in receiver
assert 'configuration.fixedProtocolMusicSampleRates != nil' in receiver and 'configuration.audioEnabled, !configuration.usesCarLinkAAC' in receiver
assert 'mode.motorcycleProfile?.usesGenericEasyConnMedia == true' in host and 'self.localStartupID == startupID' in host
assert 'guard let mode = genericAudioEvidenceMode else { return }' in host
assert audio.index('let wire = try packetizer.seal') < audio.index('onPacketSubmitted(source)')
assert 'try sendPCM(bigEndian, frames: frames, source: "external", externalNonzero: nonZero > 0)' in audio
assert 'try sendPCM(pcm, frames: frames, source: "system")' in audio
assert 'reportedBrowserDisplay = nil' in host
assert 'config.browserMusicChannels = browserAudioReport?.audioCurrentChannels' in host
print('PASS: media owner and setup/retirement integration checks (static only)')

assert 'storedAudioEvidence?.observedOutput = value' in audio
assert 'value != lastObservedOutput' in audio
assert audio.index('forward(buffer, browserTimestamp(packet.timestamp, arrival: arrival))') < audio.index('notePCMOutput(buffer, stage: "forwarded-buffer-submission")')
assert audio.index('player.scheduleBuffer(buffer, completionCallbackType: .dataRendered)') < audio.index('notePCMOutput(buffer, stage: "native-player-buffer-submission")')
assert 'shapeMatchesSETUP=' in host
print('PASS: current SETUP output shape equality, mismatch and compressed unknown; submission wiring (static only)')

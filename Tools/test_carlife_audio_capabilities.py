#!/usr/bin/env python3
"""Production diagnostic helpers, no Apple audio codec or peer simulation claimed."""
from pathlib import Path
import subprocess, tempfile
r=Path(__file__).resolve().parents[1]
a=(r/'App/Protocols/CarPlay/Media/CarPlayAudio.swift').read_text()
c=(r/'App/Protocols/CarLife/CarLifeOutput.swift').read_text()
h=(r/'App/DerPlay/Adapters/ReceiverAppHost.swift').read_text()
m=(r/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
assert 'configuration.carLifeEnabled && configuration.motorcycleProfile == nil && !configuration.usesCarLinkAAC' in h
assert 'if self.carLifeVoiceEvidenceEnabled, privateVehicleVoice' in m
assert 'timestamp: wire.be32(4)' in a and 'timestamp: packet.timestamp' in a
assert 'source == "external", wire.count >= 12' in a
assert 'voiceFeatureEvidence(featurePayload)' in c and 'videoFieldShape(payload)' in c
src='import Foundation\n'+a[a.index('struct CarLifeVoiceEvidence {'):a.index('// Per-stream, bounded aggregate diagnostics.')]+'''\nenum CarLifeError: Error { case protocolViolation(String) }
func require(_ condition: Bool, _ reason: String) throws { if !condition { throw CarLifeError.protocolViolation(reason) } }
'''+c[c.index('struct CarLifeProto {'):c.index('// MARK: - Crypto')]+r'''
var pcm = CarLifePCMLevelEvidence()
precondition(pcm.observe(Data([1])) == nil)
precondition(pcm.observe(Data()) == nil)
let zero=pcm.observe(Data([0,0]))!
precondition(zero.contains("peak=0 rms=0 clipped=0"))
for _ in 0..<49 { precondition(pcm.observe(Data([0,128,255,127])) == nil) }
let report=pcm.observe(Data([0,128,255,127]))!
precondition(report.contains("packets=50 samples=100 peak=32768 rms=32768 clipped=100"),report)
for step: UInt32 in [480,960] {
    var wire=CarLifeVoiceEvidence()
    var stamp=UInt32.max-100
    precondition(wire.observe(timestamp:stamp,frames:Int(step),opusTOC:0xA3)!.contains("rtpStep=unobserved"))
    for _ in 0..<49 { stamp &+= step; precondition(wire.observe(timestamp:stamp,frames:Int(step),opusTOC:0xA3)==nil) }
    stamp &+= step
    let report=wire.observe(timestamp:stamp,frames:Int(step),opusTOC:0xA3)!
    precondition(report.contains("rtpStep=\(step)...\(step)"),report)
    precondition(report.contains("config=20 stereo=0 countCode=3"))
}
let initMessage=try CarLifeProto(parsing:CarLifeProtoWriter().number(1,1080).number(2,2210).number(3,60).bytes(8,Data([1,2,3])).data)
precondition(CarLifeCodecEvidence.videoFieldShape(initMessage)=="parsedVarints=[1,2,3] parsedLengthDelimited=[8:1]")
let mic=CarLifeProtoWriter().text(1,"VOICE_MIC").number(2,0).data
let wake=CarLifeProtoWriter().text(1,"VOICE_WAKEUP").data
let f=try CarLifeProto(parsing:CarLifeProtoWriter().bytes(2,mic).bytes(2,mic).bytes(2,wake).data)
precondition(CarLifeCodecEvidence.voiceFeatureEvidence(f)=="VOICE_MIC=ambiguous VOICE_WAKEUP=missing AUDIO_TRANSMISSION_MODE=absent MEDIA_SAMPLE_RATE=absent")
let f2=try CarLifeProto(parsing:CarLifeProtoWriter().bytes(2,mic).data)
precondition(CarLifeCodecEvidence.voiceFeatureEvidence(f2).hasPrefix("VOICE_MIC=0 "))
print("PASS: actual CarLife helpers: PCM levels, malformed PCM, 480/960 RTP wrap, Opus TOC metadata, parsed INIT fields, absent/ambiguous raw features; scope wiring checked")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift';p.write_text(src);subprocess.run(['swift',str(p)],check=True)

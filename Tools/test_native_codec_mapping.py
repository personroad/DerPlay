#!/usr/bin/env python3
"""Execute production codec decision with a portable Swift fixture."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
block=s[s.index('    private static func nativeCodecDecision'):s.index('    private func genericNativeCodecDecision')].replace('private static func','func',1)
config=s.split('private func configureDisplay(',1)[1].split('config.dockPosition',1)[0]
assert config.index('reportedH265 = hevc') < config.index('var plan = planDisplay(for: screen)')
assert 'config.maxFPS = plan.fps; config.videoCodec = plan.codec' in s
assert 'Self.nativeCodecDecision(h264: reportedH264,' in s
assert 'let codec = genericNativeCodecDecision().codec' in s
# Current generic mode reaches the shared plan; the native codec policy
# enforces the H.264 baseline outside the browser/local route.
assert 'manual: codecControl.selectedSegmentIndex, baselineOnly: outputMode != .browser)' in s
assert 'hevc: config.videoCodec == .h265' in (root/'App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift').read_text()
fixture='enum VideoCodec { case h264,h265 }\n'+block+'''
for h264 in [true, false, nil] as [Bool?] {
 for hevc in [true, false, nil] as [Bool?] {
  for manual in [0,1,2] {
   for baseline in [true,false] {
    let d = nativeCodecDecision(h264: h264, hevc: hevc, manual: manual, baselineOnly: baseline)
    let expected: VideoCodec = !baseline && (manual == 2 || (manual == 0 && hevc == true)) ? .h265 : .h264
    assert(d.codec == expected)
    if expected == .h264 && (baseline || manual == 0) {
     assert((d.reason == "reported H264") == (h264 == true))
    }
   }
  }
 }
}
print("PASS 54 codec decision combinations; positive evidence, unknown/negative, manual, HEVC priority, baseline isolation")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'test.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)

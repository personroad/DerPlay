#!/usr/bin/env python3
"""Compile the actual platform-independent browser wire quantizer on Linux or macOS."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
source = (root / 'App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift').read_text()
assert 'BrowserPCM16.quantize(BrowserPCM16.sample(planes,' in source
helper = source[source.index('enum BrowserPCM16 {'):]
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp) / 'main.swift'
    p.write_text(helper + '''
for rate in [8000.0, 16000, 24000, 32000, 44100, 48000] {
    precondition(BrowserPCM16.supportsRate(rate))
}
for rate in [Double.nan, .infinity, 7999, 48001, 44100.5] {
    precondition(!BrowserPCM16.supportsRate(rate))
}
var native: [Int16] = [.min, .max, -1, 0]
native.withUnsafeMutableBufferPointer { p in
    let planes = [p.baseAddress!]
    for frame in 0..<2 {
        for channel in 0..<2 {
            precondition(BrowserPCM16.sample(planes, frame: frame, channel: channel, stride: 2, interleaved: true) == p[frame * 2 + channel])
        }
    }
}
for raw in Int(Int16.min)...Int(Int16.max) {
    let sample = Int16(raw)
    precondition(BrowserPCM16.quantize(Float(sample) / 32768) == sample)
}
precondition(BrowserPCM16.quantize(-2) == .min)
precondition(BrowserPCM16.quantize(2) == .max)
for invalid in [Float.nan, .infinity, -.infinity] {
    precondition(BrowserPCM16.quantize(invalid) == 0)
}
var left: [Float] = [0.25, -0.5, 0.75]
var right: [Float] = [-0.25, 0.5, -0.75]
var packed: [Float] = [0.25, -0.25, -0.5, 0.5, 0.75, -0.75]
left.withUnsafeMutableBufferPointer { l in
    right.withUnsafeMutableBufferPointer { r in
        packed.withUnsafeMutableBufferPointer { p in
            let planar = [l.baseAddress!, r.baseAddress!]
            let interleaved = [p.baseAddress!]
            for frame in 0..<3 {
                for channel in 0..<2 {
                    let expected = channel == 0 ? l[frame] : r[frame]
                    precondition(BrowserPCM16.sample(planar, frame: frame, channel: channel, stride: 1, interleaved: false) == expected)
                    precondition(BrowserPCM16.sample(interleaved, frame: frame, channel: channel, stride: 2, interleaved: true) == expected)
                }
            }
        }
    }
}
print("PASS: planar and interleaved stereo sample selection")
print("PASS: all 65536 PCM16 samples and 5 edge cases")
''')
    subprocess.run(['swift', str(p)], check=True)

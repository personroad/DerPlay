#!/usr/bin/env python3
"""Verify the authenticated native->browser PCM16 source path.

The static-only mode checks wiring, not Swift runtime behavior. The default
mode also executes the production endian-copy and wire-sample helpers in Swift;
AVAudioPCMBuffer integration still requires Tools/AudioDecodeSmoke.swift on Apple.
"""
import argparse
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--static-only", action="store_true", help="Check source routing only; do not claim Swift runtime validation")
args = parser.parse_args()
source = (ROOT / "Engines/CarWithin/Source/CarPlayAudio.swift").read_text()
session = (ROOT / "Engines/CarWithin/Source/CarPlayMediaSession.swift").read_text()
wire = (ROOT / "App/VideoOutputServer.swift").read_text()

receive = source[source.index("private func receive("):source.index("private func browserTimestamp(")]
assert receive.index("cipher.receive(wire)") < receive.index("lastTimestamp = packet.timestamp")
assert receive.index("lastTimestamp = packet.timestamp") < receive.index("if let onBrowserAudio")
browser_branch = receive[receive.index("if let onBrowserAudio"):receive.index("// A negotiated private input")]
assert browser_branch.count("decodeForBrowser(packet.samples)") == 1
assert browser_branch.index("decodeForBrowser(packet.samples)") < browser_branch.index("onBrowserAudio(buffer,")
assert browser_branch.index("onBrowserAudio(buffer,") < browser_branch.rindex("return")
vehicle_branch = receive[receive.index("if let onVehicleVoice"):receive.index("// SETUP admits exactly one sink")]
assert vehicle_branch.count("decodeForBrowser(packet.samples)") == 1
assert vehicle_branch.index("decodeForBrowser(packet.samples)") < vehicle_branch.index("onVehicleVoice(buffer,")
assert vehicle_branch.index("onVehicleVoice(buffer,") < vehicle_branch.rindex("return")
assert receive.index("// A negotiated private input") < receive.index("if let onVehicleVoice")
assert receive.index("if let onVehicleVoice") < receive.index("decoder.decode(packet.samples)") < receive.index("scheduleBuffer(buffer")
privacy_gate = session[session.index("if voice == nil, let onBrowserAudio, audioPolicy.route"):session.index("let negotiatedFormatName")]
assert "privatePlayback: microphone.privatePlayback" in privacy_gate
assert "microphoneRequested: microphone.requested) == .browser" in privacy_gate
assert privacy_gate.index("== .browser") < privacy_gate.index("output.start(onBrowserAudio: browser,")
start = source[source.index("func start(onBrowserAudio:"):source.index("private func receive(")]
assert start.index("queue.async") < start.index("self.onBrowserAudio = onBrowserAudio") < start.index("self.data.onPacket =")
assert source.index("data.onPacket =") > source.index("func start(onBrowserAudio:")

decoder = source[source.index("final class NativeAudioDecoder"):source.index("private enum BrowserPCM16Payload")]
native = decoder[decoder.index("func decode(_"):decoder.index("func decodeForBrowser(_")]
browser = decoder[decoder.index("func decodeForBrowser(_"):decoder.index("private func validatePayloadSize(")]
assert "standardFormatWithSampleRate:" in decoder
assert "commonFormat: .pcmFormatInt16" in decoder
assert "interleaved: true" in decoder
assert "private lazy var browserPCM16Format" in decoder
assert "if format.isAAC || format.isOpus { return try decode(payload) }" in browser
for guard in ("try validatePayloadSize(payload)", "try pcmFrameCount(payload)"):
    assert guard in native and guard in browser
for guard in ("buffer.format.commonFormat == .pcmFormatInt16",
              "buffer.format.sampleRate == Double(format.sampleRate)",
              "buffer.format.channelCount == AVAudioChannelCount(format.channels)",
              "buffer.format.isInterleaved || format.channels == 1",
              "buffer.stride == format.channels", "let planes = buffer.int16ChannelData"):
    assert guard in browser
assert browser.count("return try decode(payload)") == 3
assert "let samples = UnsafeMutableBufferPointer(start: planes[0], count: frames * format.channels)" in browser
assert "BrowserPCM16Payload.copyBigEndian(payload, into: samples)" in browser
assert "Float(" not in browser and "AVAudioConverter" not in browser
assert "AVAudioConverter" in decoder and "Float(sample) / 32768" in native
assert "!payload.isEmpty, payload.count <= 65507" in decoder
assert "payload.count % frameBytes == 0" in decoder
assert "frames <= format.sampleRate / 4" in decoder

append = wire[wire.index("func appendAudio("):wire.index("func readPlayerStats(")]
assert append.index("if let planes = int16Planes") < append.index("else if let planes = floatPlanes")
assert "value = BrowserPCM16.sample(planes," in append
assert "bytes[offset] = UInt8(truncatingIfNeeded: sample)" in append
assert "bytes[offset + 1] = UInt8(truncatingIfNeeded: sample >> 8)" in append
print("PASS: static authenticated PCM16 browser route, private/native/compressed paths and unchanged little-endian wire admission")

if args.static_only:
    print("NOT RUN: Swift payload/wire sample helper runtime and Apple AVAudioPCMBuffer integration")
    raise SystemExit(0)

swift = shutil.which("swift")
if not swift:
    raise SystemExit("BLOCKED: Swift is required for runtime sample validation; use --static-only only for source checks")

# Compile the actual production copy and wire sample implementations, not a
# second implementation of the code under test.
copy_helper = source[source.index("private enum BrowserPCM16Payload"):source.index("/// On-demand mono PCM/Opus capture")]
wire_helper = wire[wire.index("enum BrowserPCM16 {"):]
test = r'''
for channelCount in 1...2 {
    // Every signed sample value per channel, with right channel reversed.
    var packed = Data()
    var expected = [Int16]()
    for index in 0..<65536 {
        for channel in 0..<channelCount {
            let value = Int16(channel == 0 ? index - 32768 : 32767 - index)
            expected.append(value)
            let word = UInt16(bitPattern: value)
            packed.append(UInt8(truncatingIfNeeded: word >> 8))
            packed.append(UInt8(truncatingIfNeeded: word))
        }
    }
    var decoded = [Int16](repeating: 0, count: expected.count)
    decoded.withUnsafeMutableBufferPointer { p in
        precondition(BrowserPCM16Payload.copyBigEndian(packed, into: p))
        let planes = [p.baseAddress!]
        for frame in 0..<65536 {
            for channel in 0..<channelCount {
                let index = frame * channelCount + channel
                let actual = BrowserPCM16.sample(planes, frame: frame, channel: channel,
                                                stride: channelCount, interleaved: true)
                precondition(actual == expected[index])
                // Compare to previous Float32 quantization: exact old wire
                // values, now without intermediate floating point conversion.
                precondition(BrowserPCM16.quantize(Float(expected[index]) / 32768) == actual)
            }
        }
    }
    precondition(decoded == expected)
}
let malformed: [Data] = [Data(), Data([1]), Data([0, 1]),
                         Data([1, 2, 3, 4, 5]), Data(count: 6)]
for payload in malformed {
    var dest: [Int16] = [-12, 34]
    dest.withUnsafeMutableBufferPointer {
        precondition(!BrowserPCM16Payload.copyBigEndian(payload, into: $0))
    }
    precondition(dest == [-12, 34])  // rejected input must not modify destination
}
var empty = [Int16]()
empty.withUnsafeMutableBufferPointer {
    precondition(!BrowserPCM16Payload.copyBigEndian(Data(), into: $0))
}
print("PASS: production endian copy -> wire sample selection: 65,536 signed values/channel, mono/stereo, malformed/no-write")
'''
with tempfile.TemporaryDirectory() as tmp:
    file = Path(tmp) / "main.swift"
    file.write_text("import Foundation\n" + copy_helper + wire_helper + "\n" + test)
    subprocess.run([swift, str(file)], check=True)
print("NOT RUN: Apple AVAudioPCMBuffer integration (run Apple audio smoke separately)")

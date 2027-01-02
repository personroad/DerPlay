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
source = (ROOT / "App/Protocols/CarPlay/Media/CarPlayAudio.swift").read_text()
session = (ROOT / "App/Protocols/CarPlay/Media/CarPlayMediaSession.swift").read_text()
wire = (ROOT / "App/DerPlay/Outputs/Browser/VideoOutputServer.swift").read_text()

# A07: native capture uses a persistent converter and only selects SRC
# quality when the negotiated and hardware rates differ.
capture = source[source.index("private func beginCapture()"):source.index("private func send(_ input: AVAudioPCMBuffer)")]
assert capture.count("AVAudioConverter(from: input, to: output)") == 1
assert "if input.sampleRate != output.sampleRate {\n                converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue\n            }" in capture
assert capture.index("converter.sampleRateConverterQuality") < capture.index("self.converter = converter") < capture.index("installTap(")
convert = source[source.index("private func send(_ input: AVAudioPCMBuffer)"):source.index("/// One 20-ms mono voice packet")]
assert "guard let converter else" in convert
assert "AVAudioConverter(from:" not in convert and "converter.reset()" not in convert
assert "input.format.isEqual(converter.inputFormat)" in convert

receive = source[source.index("private func receive("):source.index("private func browserTimestamp(")]
assert receive.index("cipher.receive(wire)") < receive.index("lastTimestamp = packet.timestamp")
assert receive.index("lastTimestamp = packet.timestamp") < receive.index("if let forward = onBrowserAudio ?? onVehicleVoice")
forward_branch = receive[receive.index("// A negotiated private input"):receive.index("// SETUP admits exactly one sink")]
assert forward_branch.count("decodeForBrowser(packet.samples)") == 1
assert forward_branch.index("if onBrowserAudio == nil { startSystemMicrophone() }") < forward_branch.index("if let forward = onBrowserAudio ?? onVehicleVoice")
assert forward_branch.index("decodeForBrowser(packet.samples)") < forward_branch.index("forward(buffer,") < forward_branch.rindex("return")
assert receive.index("if let forward = onBrowserAudio ?? onVehicleVoice") < receive.index("decoder.decode(packet.samples)") < receive.index("scheduleBuffer(buffer")
# Run the shared forwarding block with recording decoder/sinks; the real Apple
# decoder remains covered by the Apple-only audio smoke test.
fixture = r"""
import Foundation
struct Packet { var samples=Data([1,2]); var timestamp: UInt64=7 }
struct Buffer { let value: Data; var frameLength: Int { 480 } }
struct Format { var isOpus=false; var sampleRate=24000 }
final class Evidence {
 var calls=0
 func observe(timestamp:UInt64,frames:Int,opusTOC:UInt8?)->String? {
  precondition(timestamp==7 && frames==480 && opusTOC==nil); calls += 1; return "fixture"
 }
}
final class Decoder {
 var calls=0; var empty=false
 func decodeForBrowser(_ data: Data) throws -> Buffer? { calls += 1; return empty ? nil : Buffer(value:data) }
}
final class Test {
 var onBrowserAudio: ((Buffer, UInt64)->Void)?
 var onVehicleVoice: ((Buffer?, UInt64)->Void)?
 var mic=0, native=0, timestamps=0
 var observedPCM: [Data] = []
 let decoder=Decoder()
 var carLifeVoiceRole:String?
 let carLifeDownlinkEvidence=Evidence()
 let format=Format()
 var onLog:((String)->Void)?
 func startSystemMicrophone(){mic += 1}
 func notePCMOutput(_ buffer: Buffer, stage: String) {
  precondition(stage == "forwarded-buffer-submission")
  observedPCM.append(buffer.value)
 }
 func browserTimestamp(_ ts:UInt64, arrival:UInt64)->UInt64{timestamps += 1; return ts+arrival}
 func run() throws {
 let packet=Packet(), arrival:UInt64=5
 let measured=true
 var decodeDuration:UInt64=0
 defer { _ = decodeDuration }
"""+forward_branch+r"""
 native += 1
 }
}
for browser in [false,true] { for vehicle in [false,true] { for empty in [false,true] {
 let t=Test(); t.decoder.empty=empty
 var b=0,v=0
 if browser { t.onBrowserAudio={buf,ts in assert(buf.value==Data([1,2]) && ts==12); b += 1} }
 if vehicle { t.onVehicleVoice={buf,ts in assert(buf?.value==Data([1,2]) && ts==12); v += 1} }
 try t.run()
 assert(t.mic == (browser ? 0 : 1))
 assert(t.decoder.calls == (browser || vehicle ? 1 : 0))
 assert(t.native == (browser || vehicle ? 0 : 1))
 assert(b == (browser && !empty ? 1 : 0))
 assert(v == (!browser && vehicle && !empty ? 1 : 0))
 assert(t.timestamps == ((browser || vehicle) && !empty ? 1 : 0))
 assert(t.carLifeDownlinkEvidence.calls==0)
 assert(t.observedPCM == ((browser || vehicle) && !empty ? [Data([1,2])] : []))
}}}
let carLife=Test(); carLife.carLifeVoiceRole="speechrecognition"; carLife.onVehicleVoice={_,_ in}
var logs=0; carLife.onLog={line in precondition(line.contains("speechrecognition")); logs += 1}
try carLife.run(); precondition(carLife.carLifeDownlinkEvidence.calls==1 && logs==1 && carLife.observedPCM == [Data([1,2])])
print("PASS: CarLife diagnostics enabled only for explicit role; browser eight cases unchanged")
print("PASS: shared production forwarding block, 8 browser/vehicle/empty cases, one decode and timestamp, microphone and native route isolation")
"""
if not args.static_only:
    with tempfile.TemporaryDirectory() as d:
        path = Path(d)/"forward.swift"
        path.write_text(fixture)
        subprocess.run(["swift", str(path)], check=True)
privacy_start = session.index("if voice == nil, let onBrowserAudio, audioPolicy.route")
privacy_gate = session[privacy_start:session.index("case let .screen(type, id):", privacy_start)]
assert "privatePlayback: microphone.privatePlayback" in privacy_gate
assert "microphoneRequested: microphone.requested) == .browser" in privacy_gate
assert privacy_gate.index("== .browser") < privacy_gate.index("output.start(onBrowserAudio: browser,")
start = source[source.index("func start(onBrowserAudio:"):source.index("private func receive(")]
assert start.index("queue.async") < start.index("self.onBrowserAudio = onBrowserAudio") < start.index("self.data.onPacket =")
assert source.index("data.onPacket =") > source.index("func start(onBrowserAudio:")

# An admitted AAC-only sink must not allocate an unused native converter.
assert "private var decoder: NativeAudioDecoder?" in source
assert "decoder = (aacPassthrough || compatibleAAC) ? nil : try NativeAudioDecoder(format: format)" in source
assert "guard self.aacPassthrough == (onMediaAAC != nil)" in start
assert receive.index("if let onMediaAAC") < receive.index("guard let decoder else") < receive.index("if let forward = onBrowserAudio ?? onVehicleVoice")
assert session.index("let mediaAAC = streamType == 102") < session.index("let output = try CarPlayAudio(")
assert "aacPassthrough: mediaAAC != nil" in session
assert "!microphone.privatePlayback && !microphone.requested ? onMediaAAC48 : nil" in session

# A05: admitted paths are mutually exclusive; forwarding must use the decoded
# buffer rather than decode again per destination or browser subscriber.
aac_branch = receive[receive.index("if let onMediaAAC"):receive.index("guard let decoder else")]
assert "onMediaAAC(packet.samples," in aac_branch and "return" in aac_branch
assert "decode(" not in aac_branch and "decodeForBrowser(" not in aac_branch
assert receive.count("decoder.decode(packet.samples)") == 2 # native + initial graph fallback
assert receive.count("decoder.decodeForBrowser(packet.samples)") == 2 # shared forwarding + native candidate
receiver = (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
forward = receiver[receiver.index("let audioRouter = AudioRouter<AVAudioPCMBuffer>"):receiver.index("if configuration.audioEnabled, configuration.usesCarLinkAAC,")]
assert forward.count("audioRouter.publish(") == 1
assert "ProjectionDecodedAudioPacket(buffer: buffer, streamID: stream, browserClockMicroseconds: stamp)" in forward
assert "if sendsCarLifeAudio" in forward and "else if let pxcAudio" in forward
assert "decode(" not in forward and "AVAudioConverter" not in forward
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
assert append.index("BrowserPCM16.copyContiguous(planes,") < append.index("var offset = payloadOffset")
assert "into: bytes, at: payloadOffset" in append
assert "bytes[offset] = UInt8(truncatingIfNeeded: sample)" in append
assert "bytes[offset + 1] = UInt8(truncatingIfNeeded: sample >> 8)" in append
print("PASS: static authenticated PCM16 browser route, private/native/compressed paths and unchanged little-endian wire admission")

# A10: reject invalid AAC lengths before format or packet side effects.
aac_guards = []
for name in ("CarLinkDirect", "CarLinkRelay"):
    adapter = (ROOT / f"App/Protocols/CarLink/{name}.swift").read_text()
    entry = adapter.split("func appendAAC(_ data: Data, pts: UInt64) {", 1)[1].split("func appendVoice", 1)[0]
    guard = entry.split("guard ", 1)[1].split(" else { return }", 1)[0]
    assert guard.startswith("!data.isEmpty, data.count <= 8184,")
    assert entry.index("else { return }") < entry.index("if !sentAACFormat")
    aac_guards.append(guard.split(",\n", 1)[0].replace(", ", " && "))
assert aac_guards[0] == aac_guards[1]
assert "!(1..=8184).contains(&length)" in (ROOT / "App/Protocols/CarLink/Native/src/lib.rs").read_text()
assert "!bytes.isEmpty, bytes.count <= 8184" in (ROOT / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()
print("PASS: AAC entry length guards precede format initialization (static)")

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
// Compare production bulk payload to the prior scalar little-endian writer.
// Cover every Int16 value on both channels, max packet sizes, odd header offset,
// mono planar/interleaved, and a rejected planar-stereo/invalid-layout path.
for channels in 1...2 {
    for start in stride(from: 0, to: 65536, by: 4096) {
        var samples = [Int16]()
        for n in start..<(start+4096) {
            samples.append(Int16(n-32768))
            if channels == 2 { samples.append(Int16(32767-n)) }
        }
        var storage = samples
        storage.withUnsafeMutableBufferPointer { src in
            let planes = [src.baseAddress!]
            for interleaved in (channels == 1 ? [false,true] : [true]) {
                for frames in [1, 17, 4096] {
                    let header = Data(repeating: 0xA5, count: 15)
                    var packet = header + Data(count: frames*channels*2) + Data([0x5A])
                    let original = packet
                    let copied = packet.withUnsafeMutableBytes { raw in
                        BrowserPCM16.copyContiguous(planes, frames: frames, channels: channels,
                                                   stride: channels, interleaved: interleaved,
                                                   into: raw, at: 15)
                    }
                    #if _endian(little)
                    precondition(copied)
                    var expected = header
                    for value in samples.prefix(frames*channels) {
                        let word = UInt16(bitPattern: value)
                        expected.append(UInt8(truncatingIfNeeded: word))
                        expected.append(UInt8(truncatingIfNeeded: word >> 8))
                    }
                    expected.append(0x5A)
                    precondition(packet == expected)
                    #else
                    precondition(!copied && packet == original)
                    #endif
                    for (f,c,s,i,o) in [(0,channels,channels,interleaved,15),
                                        (4097,channels,channels,interleaved,15),
                                        (frames,channels,channels+1,interleaved,15),
                                        (frames,channels,channels,interleaved,-1),
                                        (frames,channels,channels,interleaved,packet.count),
                                        (frames,2,1,false,15)] {
                        var rejected = original
                        precondition(!rejected.withUnsafeMutableBytes { raw in
                            BrowserPCM16.copyContiguous(planes, frames:f, channels:c, stride:s,
                                                       interleaved:i, into:raw, at:o)
                        })
                        precondition(rejected == original)
                    }
                }
            }
        }
    }
}
print("PASS: production contiguous PCM16 bulk writer; all 65,536 values/channel, 1/17/4096 frames, header/trailer unchanged, rejected layout/bounds no write")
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
    aac_test = "\n".join(
        f"for n in [0, 1, 1024, 8183, 8184, 8185, 65507] {{ let data = Data(count: n); precondition(({guard}) == (1...8184).contains(n)) }}"
        for guard in aac_guards
    )
    file.write_text("import Foundation\n" + copy_helper + wire_helper + "\n" + test + "\n" + aac_test)
    subprocess.run([swift, str(file)], check=True)
print("PASS: extracted AAC length predicates, seven boundary vectors per adapter")
print("NOT RUN: Apple AVAudioPCMBuffer integration (run Apple audio smoke separately)")

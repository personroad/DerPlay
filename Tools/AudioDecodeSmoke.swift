import Foundation
import AVFoundation
import CryptoKit

@main
struct AudioDecodeSmoke {
    // Independent decoder instances receive identical compressed packets in the same
    // order. Browser routing must not bypass decoding or change its output geometry.
    static func checkCompressedBrowser(_ native: AVAudioPCMBuffer?, _ browser: AVAudioPCMBuffer?,
                                       rate: Int, channelCount: Int) {
        guard native?.frameLength == browser?.frameLength else {
            fatalError("Browser compressed decode changed frame count")
        }
        guard let native, let browser else { return }
        guard native.format.sampleRate == Double(rate),
              native.format.channelCount == AVAudioChannelCount(channelCount),
              browser.format.commonFormat == .pcmFormatFloat32,
              browser.format.sampleRate == Double(rate),
              browser.format.channelCount == AVAudioChannelCount(channelCount),
              let nativePlanes = native.floatChannelData, let browserPlanes = browser.floatChannelData else {
            fatalError("Browser compressed decode changed PCM format")
        }
        for channel in 0..<channelCount {
            for frame in 0..<Int(native.frameLength) {
                // Independently instantiated codec implementations can differ by tiny
                // floating point rounding. Detect a genuine output or channel change.
                guard abs(nativePlanes[channel][frame] - browserPlanes[channel][frame]) <= 0.00001 else {
                    fatalError("Browser compressed decode changed sample values")
                }
            }
        }
    }

    static func checkReject(_ decoder: NativeAudioDecoder, _ raw: Data) {
        do { _ = try decoder.decode(raw); fatalError("Native accepted malformed PCM payload") } catch {}
        do { _ = try decoder.decodeForBrowser(raw); fatalError("Browser accepted malformed PCM payload") } catch {}
    }

    static func main() throws {
        for (name, rate, bits) in [("44100", 44100, UInt64(0x400000)), ("48000", 48000, UInt64(0x800000))] {
            let decoder = try NativeAudioDecoder(format: ReceiverAudioFormat(bits: bits))
            let browserDecoder = try NativeAudioDecoder(format: ReceiverAudioFormat(bits: bits))
            let wire = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".aac")))
            var offset = 0, frames = 0, energy = [Double](repeating: 0, count: 2)
            while offset + 7 <= wire.count {
                guard wire[offset] == 0xff, wire[offset + 1] & 0xf6 == 0xf0 else { fatalError("Invalid ADTS fixture") }
                let length = (Int(wire[offset + 3] & 3) << 11) | (Int(wire[offset + 4]) << 3) | Int(wire[offset + 5] >> 5)
                let header = wire[offset + 1] & 1 == 1 ? 7 : 9
                guard length > header, offset + length <= wire.count else { fatalError("Truncated fixture") }
                let payload = Data(wire[(offset + header)..<(offset + length)])
                let decoded = try decoder.decode(payload)
                let browserDecoded = try browserDecoder.decodeForBrowser(payload)
                checkCompressedBrowser(decoded, browserDecoded, rate: rate, channelCount: 2)
                if let pcm = decoded, let channels = pcm.floatChannelData {
                    for channel in 0..<2 {
                        for frame in 0..<Int(pcm.frameLength) { energy[channel] += pow(Double(channels[channel][frame]), 2) }
                    }
                    frames += Int(pcm.frameLength)
                }
                offset += length
            }
            // Independently encoded one-second sine, left 0.5 amplitude, right 0.25.
            guard frames >= rate, frames < rate + 8192 else { fatalError("Unexpected AAC sample count: \(frames)") }
            let rms = energy.map { sqrt($0 / Double(frames)) }
            guard (0.30...0.38).contains(rms[0]), (0.15...0.20).contains(rms[1]) else { fatalError("Wrong decoded channels/amplitude: \(rms)") }
            print("PASS: AAC-LC \(rate) Hz stereo decoded \(frames) frames; RMS \(rms)")
        }
        for (bits, rate) in [(UInt64(0x10000000), 16000), (UInt64(0x20000000), 24000), (UInt64(0x40000000), 48000)] {
            let encoder = try NativeOpusEncoder(rate: rate)
            let decoder = try NativeAudioDecoder(format: ReceiverAudioFormat(bits: bits))
            let browserDecoder = try NativeAudioDecoder(format: ReceiverAudioFormat(bits: bits))
            let secret = SymmetricKey(data: Data(repeating: 0x53, count: 32))
            let connectionID: UInt64 = 42
            let packetizer = MicrophonePacketizer(secret: secret, connectionID: connectionID)
            let key = PairVerify.derive(secret, salt: "DataStream-Salt\(connectionID)", info: "DataStream-Input-Encryption-Key")
            var total = 0, energy = 0.0, packets = 0
            for packetIndex in 0..<50 {
                var input = Data()
                for frame in 0..<(rate / 50) {
                    let t = Double(packetIndex * (rate / 50) + frame) / Double(rate)
                    let sample = UInt16(bitPattern: Int16(sin(t * 2 * .pi * 440) * 16384))
                    input.append(UInt8(truncatingIfNeeded: sample >> 8)); input.append(UInt8(truncatingIfNeeded: sample))
                }
                if let payload = try encoder.encode(input) {
                    let wire = try packetizer.seal(payload, frames: UInt32(rate / 50))
                    precondition(wire.count == payload.count + 36 && wire.byte(0) == 0x80 && wire.byte(1) == 100)
                    precondition(Int(wire.byte(2)) * 256 + Int(wire.byte(3)) == packets)
                    precondition(wire.be32(4) == UInt32(packets * rate / 50))
                    let box = try ChaChaPoly.SealedBox(nonce: .init(data: Data(count: 4) + Data(wire.suffix(8))),
                        ciphertext: wire.dropFirst(12).dropLast(24), tag: wire.dropLast(8).suffix(16))
                    let opened = try ChaChaPoly.open(box, using: key, authenticating: wire.dropFirst(4).prefix(8))
                    precondition(opened == payload)
                    packets += 1
                    let nativeDecoded = try decoder.decode(payload)
                    let browserDecoded = try browserDecoder.decodeForBrowser(payload)
                    checkCompressedBrowser(nativeDecoded, browserDecoded, rate: rate, channelCount: 1)
                    if let decoded = nativeDecoded {
                        total += Int(decoded.frameLength)
                        for frame in 0..<Int(decoded.frameLength) { energy += pow(Double(decoded.floatChannelData![0][frame]), 2) }
                    }
                }
            }
            let rms = sqrt(energy / Double(total))
            guard packets == 50, total >= rate * 9 / 10, total <= rate,
                  (0.30...0.39).contains(rms) else { fatalError("Opus \(rate) failed: \(packets) packets, \(total) frames, RMS \(rms)") }
            print("PASS: Opus \(rate) Hz mono: \(packets) raw packets, \(total) decoded frames; RMS \(rms)")
        }
        // Test the real decoder, not a copied PCM conversion. Every negotiated
        // PCM16 rate/channel pair retains its source geometry and all signed
        // sample values exactly in native Float32 and browser Int16 (including
        // -32768 and +32767). Browser routing must not quantize or mix them.
        let pcmFormats: [(UInt64, Int, Int)] = [
            (4, 8000, 1), (8, 8000, 2), (16, 16000, 1), (32, 16000, 2),
            (64, 24000, 1), (128, 24000, 2), (256, 32000, 1), (512, 32000, 2),
            (1024, 44100, 1), (2048, 44100, 2), (16384, 48000, 1), (32768, 48000, 2)
        ]
        for (bits, rate, channelCount) in pcmFormats {
            let decoder = try NativeAudioDecoder(format: ReceiverAudioFormat(bits: bits))
            guard decoder.output.sampleRate == Double(rate),
                  decoder.output.channelCount == AVAudioChannelCount(channelCount),
                  decoder.output.commonFormat == .pcmFormatFloat32 else {
                fatalError("Wrong PCM format: \(rate) Hz / \(channelCount)")
            }
            // 512 frames stay within the decoder's rate-specific admission limit.
            // Right channel reverses the sample order to expose channel swaps.
            for offset in stride(from: 0, to: 65536, by: 512) {
                var raw = Data()
                for frame in 0..<512 {
                    for channel in 0..<channelCount {
                        let index = offset + frame
                        let sample = Int16(channel == 0 ? index - 32768 : 32767 - index)
                        let word = UInt16(bitPattern: sample)
                        raw.append(UInt8(truncatingIfNeeded: word >> 8))
                        raw.append(UInt8(truncatingIfNeeded: word))
                    }
                }
                guard let buffer = try decoder.decode(raw), buffer.frameLength == 512,
                      let planes = buffer.floatChannelData else { fatalError("Missing PCM frames") }
                guard let browser = try decoder.decodeForBrowser(raw), browser.frameLength == 512,
                      browser.format.sampleRate == Double(rate),
                      browser.format.channelCount == AVAudioChannelCount(channelCount),
                      browser.format.commonFormat == .pcmFormatInt16,
                      browser.format.isInterleaved || channelCount == 1,
                      browser.stride == channelCount,
                      let browserPlanes = browser.int16ChannelData else { fatalError("Missing direct browser PCM16 frames") }
                for frame in 0..<512 {
                    for channel in 0..<channelCount {
                        let index = offset + frame
                        let expected = channel == 0 ? index - 32768 : 32767 - index
                        guard planes[channel][frame] == Float(expected) / 32768 else {
                            fatalError("PCM conversion changed a sample: \(rate)/\(channelCount), \(index), \(channel)")
                        }
                        guard browserPlanes[0][frame * browser.stride + channel] == Int16(expected) else {
                            fatalError("Browser PCM16 changed a sample: \(rate)/\(channelCount), \(index), \(channel)")
                        }
                    }
                }
            }
            for invalid in [Data(), Data([1]), Data(count: 65508), Data(count: (rate / 4 + 1) * channelCount * 2)] {
                checkReject(decoder, invalid)
            }
            let maximum = Data(count: rate / 4 * channelCount * 2)
            guard try decoder.decode(maximum)?.frameLength == AVAudioFrameCount(rate / 4),
                  try decoder.decodeForBrowser(maximum)?.frameLength == AVAudioFrameCount(rate / 4) else {
                fatalError("Decoder lost the admitted maximum PCM frame count")
            }
            print("PASS: PCM16 \(rate) Hz / \(channelCount) channel(s), 65,536 exact samples per channel on both routes; malformed frames rejected")
        }
    }
}

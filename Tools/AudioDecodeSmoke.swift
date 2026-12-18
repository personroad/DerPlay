import Foundation
import AVFoundation

@main
struct AudioDecodeSmoke {
    static func main() throws {
        for (name, rate, bits) in [("44100", 44100, UInt64(0x400000)), ("48000", 48000, UInt64(0x800000))] {
            let decoder = try NativeAudioDecoder(format: ReceiverAudioFormat(bits: bits))
            let wire = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".aac")))
            var offset = 0, frames = 0, energy = [Double](repeating: 0, count: 2)
            while offset + 7 <= wire.count {
                guard wire[offset] == 0xff, wire[offset + 1] & 0xf6 == 0xf0 else { fatalError("Invalid ADTS fixture") }
                let length = (Int(wire[offset + 3] & 3) << 11) | (Int(wire[offset + 4]) << 3) | Int(wire[offset + 5] >> 5)
                let header = wire[offset + 1] & 1 == 1 ? 7 : 9
                guard length > header, offset + length <= wire.count else { fatalError("Truncated fixture") }
                if let pcm = try decoder.decode(Data(wire[(offset + header)..<(offset + length)])), let channels = pcm.floatChannelData {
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
            var total = 0, energy = 0.0, packets = 0
            for packetIndex in 0..<50 {
                var input = Data()
                for frame in 0..<(rate / 50) {
                    let t = Double(packetIndex * (rate / 50) + frame) / Double(rate)
                    let sample = UInt16(bitPattern: Int16(sin(t * 2 * .pi * 440) * 16384))
                    input.append(UInt8(truncatingIfNeeded: sample >> 8)); input.append(UInt8(truncatingIfNeeded: sample))
                }
                if let payload = try encoder.encode(input) {
                    packets += 1
                    if let decoded = try decoder.decode(payload) {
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
        // sample values exactly in Float32 (including -32768 and +32767).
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
                for frame in 0..<512 {
                    for channel in 0..<channelCount {
                        let index = offset + frame
                        let expected = Float(channel == 0 ? index - 32768 : 32767 - index) / 32768
                        guard planes[channel][frame] == expected else {
                            fatalError("PCM conversion changed a sample: \(rate)/\(channelCount), \(index), \(channel)")
                        }
                    }
                }
            }
            do { _ = try decoder.decode(Data([1])); fatalError("Accepted partial PCM frame") } catch {}
            print("PASS: PCM16 \(rate) Hz / \(channelCount) channel(s), 65,536 exact samples per channel; partial frame rejected")
        }
    }
}

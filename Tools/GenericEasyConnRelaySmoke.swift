import Foundation

@main
struct GenericEasyConnRelaySmoke {
    static func main() throws {
        let inputURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let outputURL = URL(fileURLWithPath: CommandLine.arguments[2])
        let input = try Data(contentsOf: inputURL)
        let units = try AnnexB.units(in: input)
        var accessUnits: [Data] = []
        var current = Data()
        for unit in units {
            if VideoCodec.h264.nalType(unit) == 9, !current.isEmpty {
                accessUnits.append(current); current.removeAll(keepingCapacity: true)
            }
            current.append(contentsOf: [0, 0, 0, 1]); current.append(unit)
        }
        if !current.isEmpty { accessUnits.append(current) }
        precondition(accessUnits.count >= 80, "expected a 90-frame AUD-delimited stream")

        var relay = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 10_000_000)
        var parameters = VideoParameterSets(codec: .h264)
        var output = Data()
        var relayed = 0
        for (index, accessUnit) in accessUnits.enumerated() {
            switch relay.append(accessUnit, parameters: &parameters, now: Double(index) / 30) {
            case .queued:
                guard let frame = relay.pop() else { preconditionFailure("queued frame missing") }
                output.append(frame); relayed += 1
            case .waiting:
                break
            case .incompatible(let reason):
                preconditionFailure("compatible baseline stream rejected: \(reason)")
            }
        }
        precondition(relayed == accessUnits.count, "not every compatible access unit was relayed")
        try output.write(to: outputURL)

        var mismatch = GenericEasyConnH264Relay(width: 640, height: 480, fps: 30, bitrate: 10_000_000)
        var mismatchParameters = VideoParameterSets(codec: .h264)
        let mismatchResult = accessUnits.lazy.map { mismatch.append($0, parameters: &mismatchParameters, now: 0) }
            .first { if case .incompatible = $0 { return true }; return false }
        guard case .incompatible = mismatchResult else { preconditionFailure("canvas mismatch did not reject direct relay") }

        var overloaded = GenericEasyConnH264Relay(width: 320, height: 240, fps: 15, bitrate: 10_000_000)
        var overloadedParameters = VideoParameterSets(codec: .h264)
        let overloadResult = accessUnits.enumerated().map { index, frame in
            overloaded.append(frame, parameters: &overloadedParameters, now: Double(index) / 30)
        }.first { if case .incompatible = $0 { return true }; return false }
        guard case .incompatible = overloadResult else { preconditionFailure("repeated FIFO overflow did not trigger fallback") }

        var highBitrate = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000)
        var highBitrateParameters = VideoParameterSets(codec: .h264)
        let bitrateResult = accessUnits.enumerated().map { index, frame in
            let result = highBitrate.append(frame, parameters: &highBitrateParameters, now: Double(index) / 30)
            _ = highBitrate.pop()
            return result
        }.first { if case .incompatible = $0 { return true }; return false }
        guard case .incompatible = bitrateResult else { preconditionFailure("over-budget bitrate did not trigger fallback") }

        print("PASS: \(relayed) H.264 access units relayed unchanged; canvas mismatch, sustained overload, and bitrate excess rejected")
    }
}

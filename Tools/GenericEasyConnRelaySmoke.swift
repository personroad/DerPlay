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

        let sourceRate = CommandLine.arguments.count > 4 ? Double(CommandLine.arguments[4])! : 30
        let profileTrial = CommandLine.arguments.count > 3 && CommandLine.arguments[3] != "baseline"
        if profileTrial {
            var safe = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 10_000_000)
            var p = VideoParameterSets(codec: .h264)
            let rejected = accessUnits.contains { unit in
                if case .incompatible = safe.append(unit, parameters: &p, now: 0) { return true }; return false
            }
            precondition(rejected, "dedicated legacy path must reject non-Baseline")
        }
        var relay = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 10_000_000, usePeerRateEvidence: true)
        var parameters = VideoParameterSets(codec: .h264)
        var output = Data()
        var relayed = 0
        for (index, accessUnit) in accessUnits.enumerated() {
            switch relay.append(accessUnit, parameters: &parameters, now: Double(index) / sourceRate) {
            case .queued:
                guard let frame = relay.pop() else { preconditionFailure("queued frame missing") }
                output.append(frame); relayed += 1
            case .waiting:
                break
            case .incompatible(let reason):
                preconditionFailure("selected compatible stream rejected: \(reason)")
            }
        }
        precondition(relayed == accessUnits.count, "not every compatible access unit was relayed")
        try output.write(to: outputURL)

        // Native production bypass: no retained local FIFO and no fabricated frame.
        var direct = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 10_000_000, usePeerRateEvidence: true)
        var directParameters = VideoParameterSets(codec: .h264)
        var directBytes = Data(), directFrames = 0, resets = 0
        for (index, accessUnit) in accessUnits.enumerated() {
            let result = direct.append(accessUnit, parameters: &directParameters, now: Double(index) / sourceRate,
                directSubmit: { bytes, idr in
                    precondition((try! AnnexB.units(in: bytes)).contains { VideoCodec.h264.nalType($0) == 5 } == idr)
                    directBytes.append(bytes); directFrames += 1
                    return true
                }, retireDirectReferences: { resets += 1 }, nalRanges: try AnnexB.unitRanges(in: accessUnit))
            if case .incompatible(let reason) = result { preconditionFailure(reason) }
            precondition(!direct.hasFrame && direct.pop() == nil, "native path retained a second FIFO")
        }
        precondition(directFrames == accessUnits.count && directBytes == output && resets >= 1)
        // Ordinary native-only mode must never convert based on a measured rate.
        var nativeOnly = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000,
            explicitlyRequestedFPS: 24, usePeerRateEvidence: true, manualFPSLimit: 30, nativeOnly: true)
        var nativeParameters = VideoParameterSets(codec: .h264)
        var count = 0
        for i in 0..<180 {
            let result = nativeOnly.append(accessUnits[i % accessUnits.count], parameters: &nativeParameters, now: Double(i)/60,
                directSubmit: { _, _ in count += 1; return true })
            if case .incompatible(let reason) = result { preconditionFailure(reason) }
        }
        precondition(count == 180 && !nativeOnly.hasFrame)
        print("PASS: native-only output does not fall back to encoding on measured rate or bitrate")
        print("PASS: native direct-submit route forwards identical access units without retaining any local frames")
        precondition(direct.nativeRateLimit == nil)
        // 0/missing FPS is not 30; positive peer/manual policy is the minimum of real limits.
        for peer in [nil, -1, 0, 24, 30, 53, 60] as [Int?] {
            for manual in [nil, 0, 30, 60] as [Int?] {
                let trial = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000,
                    explicitlyRequestedFPS: peer, usePeerRateEvidence: true, manualFPSLimit: manual)
                let expected = [peer, manual].compactMap { $0 }.filter { $0 > 0 }.min()
                precondition(trial.nativeRateLimit == expected)
            }
        }
        print("PASS: 28 peer/manual reference combinations; unknown ignores fallback target at \(sourceRate) FPS")

        var mismatch = GenericEasyConnH264Relay(width: 640, height: 480, fps: 30, bitrate: 10_000_000, usePeerRateEvidence: true)
        var mismatchParameters = VideoParameterSets(codec: .h264)
        let mismatchResult = accessUnits.lazy.map { mismatch.append($0, parameters: &mismatchParameters, now: 0) }
            .first { if case .incompatible = $0 { return true }; return false }
        guard case .incompatible = mismatchResult else { preconditionFailure("canvas mismatch did not reject direct relay") }

        // Non-generic legacy relay retains old overload behaviour; generic
        // uses positive peer/manual evidence and IDR recovery instead.
        var overloaded = GenericEasyConnH264Relay(width: 320, height: 240, fps: 15, bitrate: 10_000_000)
        var overloadedParameters = VideoParameterSets(codec: .h264)
        let overloadResult = accessUnits.enumerated().map { index, frame in
            overloaded.append(frame, parameters: &overloadedParameters, now: Double(index) / 30)
        }.first { if case .incompatible = $0 { return true }; return false }
        if !profileTrial {
            guard case .incompatible = overloadResult else { preconditionFailure("legacy repeated FIFO overflow did not trigger fallback") }
        }

        var recovering = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000,
            usePeerRateEvidence: true)
        var recoverParameters = VideoParameterSets(codec: .h264)
        // Force several full queues without pulling: overload is not evidence of
        // codec incompatibility. After draining, a valid keyframe resumes relay.
        for (i, frame) in accessUnits.enumerated() {
            if case .incompatible(let reason) = recovering.append(frame, parameters: &recoverParameters, now: Double(i) / 30) {
                preconditionFailure("generic FIFO overload incorrectly became incompatibility: \(reason)")
            }
        }
        while recovering.pop() != nil {}
        recovering.resynchronize()
        if case .queued = recovering.append(accessUnits[0], parameters: &recoverParameters, now: 5) {
            precondition(recovering.pop() != nil)
        } else { preconditionFailure("generic IDR did not restore direct relay") }
        print("PASS: generic repeated FIFO overload retains bounded IDR recovery")

        var highBitrate = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000, usePeerRateEvidence: true)
        var highBitrateParameters = VideoParameterSets(codec: .h264)
        let bitrateResult = accessUnits.enumerated().map { index, frame in
            let result = highBitrate.append(frame, parameters: &highBitrateParameters, now: Double(index) / 30)
            _ = highBitrate.pop()
            return result
        }.first { if case .incompatible = $0 { return true }; return false }
        if case .some = bitrateResult { preconditionFailure("inferred bitrate must not reject generic native stream") }
        if !profileTrial {
            // Production generic auto uses peer evidence independent of Profile.
            for manual in [nil, 30] as [Int?] {
                var generic = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000,
                    usePeerRateEvidence: true, manualFPSLimit: manual)
                var gp = VideoParameterSets(codec: .h264)
                var rejected = false
                for i in 0..<180 {
                    if case .incompatible = generic.append(accessUnits[i % accessUnits.count], parameters: &gp, now: Double(i)/60) {
                        rejected = true; break
                    }
                    _ = generic.pop()
                }
                precondition(rejected == (manual != nil), "auto ignores encoder budget; manual cap remains effective")
            }
            print("PASS: generic Baseline auto rate policy and explicit manual cap")
        }
        if profileTrial {
            // Simulate a source twice the fallback FPS, but every access unit is consumed.
            var trial = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000, usePeerRateEvidence: true)
            var tp = VideoParameterSets(codec: .h264)
            for i in 0..<180 {
                let result = trial.append(accessUnits[i % accessUnits.count], parameters: &tp, now: Double(i) / 60)
                if case .incompatible = result { preconditionFailure("unknown FPS / inferred bitrate rejected") }
                _ = trial.pop()
            }
            var requested = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000, explicitlyRequestedFPS: 30, usePeerRateEvidence: true)
            var rp = VideoParameterSets(codec: .h264)
            var rejected = false
            for i in 0..<180 {
                let result = requested.append(accessUnits[i % accessUnits.count], parameters: &rp, now: Double(i) / 60)
                if case .incompatible = result { rejected = true; break }
                _ = requested.pop()
            }
            precondition(rejected, "positive peer FPS request must still constrain trial")
            // Two isolated overflows with a healthy drain interval do not equal sustained pressure.
            var isolated = GenericEasyConnH264Relay(width: 320, height: 240, fps: 30, bitrate: 1_000, usePeerRateEvidence: true)
            var ip = VideoParameterSets(codec: .h264)
            for base in [0.0, 4.0] {
                for i in 0..<7 {
                    if case .incompatible = isolated.append(accessUnits[i], parameters: &ip, now: base + Double(i)/60) { preconditionFailure("isolated overflow incorrectly rejected") }
                }
                while isolated.pop() != nil {}
            }
            print("PASS: native trial ignores inferred caps, honors explicit FPS, isolated overflow recovery")
        }

        print("PASS: \(relayed) H.264 access units relayed unchanged; canvas mismatch, legacy overload and generic recovery; bitrate policy verified")
    }
}

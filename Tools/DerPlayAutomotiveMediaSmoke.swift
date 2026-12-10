import Foundation

@main struct AutomotiveMediaSmoke {
    static func main() throws {
        typealias A = AutomotiveEasyConnAdapter
        let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let units = try AnnexB.units(in: input)
        var frames: [Data] = [], current = Data()
        for unit in units {
            if VideoCodec.h264.nalType(unit) == 9 && !current.isEmpty { frames.append(current); current = Data() }
            current.append(contentsOf: [0,0,0,1]); current.append(unit)
        }
        if !current.isEmpty { frames.append(current) }
        precondition(frames.count == 15)
        let valid: (VideoParameterSets, Int, Int) -> Bool = { $0.isComplete && $1 == 320 && $2 == 240 }
        var relay = AutomotiveH264Relay(width: 320, height: 240, bitrate: 10_000_000)
        var output = Data()
        for (i, frame) in frames.enumerated() {
            precondition(relay.append(frame, now: Double(i)/30, validate: valid) == .accepted)
            let forwarded = relay.pop()!
            let inPictures = try AnnexB.units(in: frame).filter { [1,5].contains(VideoCodec.h264.nalType($0) ?? 0) }
            let outPictures = try AnnexB.units(in: forwarded).filter { [1,5].contains(VideoCodec.h264.nalType($0) ?? 0) }
            precondition(inPictures == outPictures) // the encoded slices are unchanged
            output.append(forwarded)
        }
        try output.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        var wrongSize = AutomotiveH264Relay(width: 640, height: 480, bitrate: 10_000_000)
        precondition(wrongSize.append(frames[0], now: 0, validate: valid) == .incompatible)
        var wrongProfile = frames[0]
        // SPS profile_idc at the second raw NAL byte; alter only the profile for negative case.
        let prefix = Data([0,0,0,1,0x67])
        let sps = wrongProfile.range(of: prefix)!
        wrongProfile[sps.upperBound] = 100
        var high = AutomotiveH264Relay(width: 320, height: 240, bitrate: 10_000_000)
        precondition(high.append(wrongProfile, now: 0, validate: valid) == .incompatible)
        relay.reset()
        precondition(relay.append(frames[1], now: 1, validate: valid) == .waiting)
        precondition(relay.pop() == nil)
        precondition(relay.append(frames[5], now: 2, validate: valid) == .accepted)
        precondition(relay.pop() != nil)
        var capped = AutomotiveH264Relay(width: 320, height: 240, bitrate: 1000)
        precondition(capped.append(frames[0], now: 0, validate: valid) == .accepted)
        _ = capped.pop()
        precondition(capped.append(frames[0], now: 1, validate: valid) == .accepted)
        _ = capped.pop()
        precondition(capped.append(frames[0], now: 2, validate: valid) == .incompatible)
        precondition(!AutomotiveH264Relay.compatible(sourceWidth: 320, sourceHeight: 240, sourceFPS: 60, width: 320, height: 240, fps: 30))
        var policy = A.CongestionPolicy()
        var bitrate = 8_000_000
        for i in 0...120 {
            if let target = policy.observe(now: Double(i)/30, writeSeconds: 0.1, fps: 30, current: bitrate, ceiling: 8_000_000) { bitrate = target }
        }
        precondition(bitrate == 6_000_000)
        for i in 121...740 {
            if let target = policy.observe(now: Double(i)/30, writeSeconds: 0.001, fps: 30, current: bitrate, ceiling: 8_000_000) { bitrate = target }
        }
        precondition(bitrate > 6_000_000 && bitrate <= 8_000_000)
        var tracker = A.TouchTracker()
        let down = A.TouchEvent(phase: .down, x: 100, y: 100, slot: 0)
        let other = A.TouchEvent(phase: .down, x: 200, y: 200, slot: 1)
        precondition(tracker.update(down, point: (0.1,0.1))?.map { $0.0 } == [0])
        precondition(tracker.update(other, point: (0.2,0.2))?.map { $0.0 } == [0,1])
        precondition(tracker.update(.init(phase: .up, x: 100, y: 100, slot: 0), point: nil)?.map { $0.0 } == [1])
        precondition(tracker.update(.init(phase: .move, x: 100, y: 100, slot: 0), point: (0.1,0.1)) == nil)
        precondition(tracker.update(.init(phase: .up, x: 200, y: 200, slot: 1), point: nil)?.isEmpty == true)
        let a = A.TouchEvent(phase: .down, x: 1, y: 2, slot: 17)
        let b = A.TouchEvent(phase: .down, x: 3, y: 4, slot: 42)
        let third = A.TouchEvent(phase: .down, x: 5, y: 6, slot: 99)
        precondition(tracker.update(a, point: (0.1,0.2))?.map { $0.0 } == [17])
        precondition(tracker.update(b, point: (0.3,0.4))?.map { $0.0 } == [17,42])
        precondition(tracker.update(third, point: (0.5,0.6))?.map { $0.0 } == [17,42,99])
        for id in [100,101,65535] {
            precondition(tracker.update(.init(phase: .down,x: 5,y: 6,slot: id), point: (0.5,0.6))?.contains(where: {$0.0 == id}) == true)
        }
        precondition(tracker.update(.init(phase: .up,x: 5,y: 6,slot: 99), point: nil)?.count == 5)
        precondition(tracker.update(a, point: (0.6,0.7)) == nil)
        precondition(tracker.reset() && !tracker.reset())
        precondition(tracker.update(a, point: nil) == nil)
        precondition(tracker.update(.init(phase: .move, x: 3, y: 4, slot: 17), point: (0.3,0.4)) == nil)
        _ = tracker.update(.init(phase: .up, x: 3, y: 4, slot: 17), point: nil)
        precondition(tracker.update(a, point: (0.1,0.2))?.count == 1)
        precondition(tracker.reset())
        print("PASS: real H.264 encoded slices preserved, incompatible profile/dimension/rate fallback, IDR recovery; congestion and independent finger slots")
    }
}

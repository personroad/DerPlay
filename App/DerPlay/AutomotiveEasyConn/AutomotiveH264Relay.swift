import Foundation
#if canImport(CoreMedia)
import CoreMedia
#endif

/// Automotive use of the existing Zeeho compressed GOP FIFO. No new decoder or encoder.
/// All operations are confined to CfmotoOutput's output queue. Never discard individual
/// dependent pictures to satisfy a reduced frame rate or bitrate: switch to transcode.
struct AutomotiveH264Relay {
    enum Result: Equatable { case accepted, waiting, incompatible }
    private var buffer = ZeehoRelayBuffer(maximumFrames: 12, maximumBytes: 8 * 1024 * 1024)
    private var parameters = VideoParameterSets(codec: .h264)
    private var validated = false
    private var windowStart: TimeInterval?
    private var windowBytes = 0
    private var exceededWindows = 0
    let width: Int
    let height: Int
    let bitrate: Int
    init(width: Int, height: Int, bitrate: Int) {
        self.width = width; self.height = height; self.bitrate = bitrate
    }
    static func compatible(sourceWidth: Int, sourceHeight: Int, sourceFPS: Int,
                           width: Int, height: Int, fps: Int) -> Bool {
        sourceWidth == width && sourceHeight == height && sourceFPS == fps && (30...60).contains(fps)
    }
    mutating func reset() {
        buffer.reset(); parameters = VideoParameterSets(codec: .h264); validated = false
        windowStart = nil; windowBytes = 0; exceededWindows = 0
    }
    mutating func append(_ data: Data, now: TimeInterval,
                         validate: (VideoParameterSets, Int, Int) -> Bool) -> Result {
        do {
            let units = try AnnexB.units(in: data)
            var picture: [Data] = []
            for unit in units {
                guard let first = unit.first, first & 0x80 == 0 else { return .incompatible }
                if VideoCodec.h264.parameterSet(unit) != nil {
                    if parameters.absorb(unit) { buffer.reset(); validated = false }
                } else { picture.append(unit) }
            }
            guard parameters.isComplete else { return .waiting }
            if !validated {
                // Ford specifies Baseline; do not claim High/Main profile compatibility.
                guard let sps = parameters.sps, sps.count >= 4, sps[sps.startIndex + 1] == 66,
                      validate(parameters, width, height) else { return .incompatible }
                validated = true
            }
            guard picture.contains(where: { [1, 5].contains(Int(VideoCodec.h264.nalType($0) ?? 0)) }) else { return .waiting }
            // Reject partitioned/extension pictures rather than forwarding unknown picture syntax.
            guard !picture.contains(where: { [2,3,4,14,19,20,21].contains(Int(VideoCodec.h264.nalType($0) ?? 0)) }) else { return .incompatible }
            let idr = picture.contains { VideoCodec.h264.isRandomAccess($0) }
            var frame = Data()
            for unit in (idr ? parameters.ordered : []) + picture {
                frame.append(contentsOf: [0,0,0,1]); frame.append(unit)
            }
            // Direct transmission cannot control the source bitrate. If the measured input
            // exceeds the requested cap in two consecutive full-second windows, transcode.
            // This is a measured fallback, not an assertion of a hard instantaneous cap.
            if let start = windowStart, now - start >= 1 {
                let rate = Double(windowBytes) * 8 / (now - start)
                exceededWindows = rate > Double(bitrate) ? exceededWindows + 1 : 0
                windowStart = now; windowBytes = 0
                if exceededWindows >= 2 { return .incompatible }
            } else if windowStart == nil { windowStart = now }
            windowBytes += frame.count
            let waiting = buffer.append(frame, keyframe: idr)
            if buffer.discardedGroups >= 2 { return .incompatible }
            return waiting ? .waiting : .accepted
        } catch { return .incompatible }
    }
    var waitingForKeyframe: Bool { buffer.waitingForKeyframe }
    mutating func pop() -> Data? { buffer.pop() }

    #if canImport(CoreMedia)
    /// Same CoreMedia parameter-set validation already used by ZeehoOutput.appendRelay.
    static func validateDimensions(_ parameters: VideoParameterSets, _ width: Int, _ height: Int) -> Bool {
        let units = parameters.ordered.map { $0 as NSData }
        let pointers = units.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        var description: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault,
            parameterSetCount: pointers.count, parameterSetPointers: pointers,
            parameterSetSizes: units.map(\.length), nalUnitHeaderLength: 4, formatDescriptionOut: &description)
        guard status == noErr, let description else { return false }
        let dimensions = CMVideoFormatDescriptionGetPresentationDimensions(description,
            usePixelAspectRatio: false, useCleanAperture: true)
        return Int(dimensions.width.rounded()) == width && Int(dimensions.height.rounded()) == height
    }
    #endif
}

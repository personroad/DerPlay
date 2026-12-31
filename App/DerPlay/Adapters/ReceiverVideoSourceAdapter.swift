import Foundation
import DerPlayIntegrationContracts

/// The selected media engine stays unchanged. Its native callback is converted
/// here to the DerPlay-owned source contract, on the same receiver queue.
final class ReceiverVideoSourceAdapter: ProjectionVideoFrameSourcePort {
    var onFrame: ((ProjectionVideoFrame) -> Void)?
    var onTiming: ((Int, VideoCodec, TimeInterval, TimeInterval) -> Void)?
    #if DEBUG
    private(set) var lastArrivalUptime: TimeInterval = 0
    #endif

    func connect(to media: any ReceiverMediaSession, accepting: @escaping () -> Bool = { true }) {
        // The callback retains this adapter for exactly the source's lifetime.
        // The adapter does not retain the media engine.
        media.onVideo = { [self] data, codec in
            guard accepting() else { return }
            let arrived = onTiming.map { _ in ProcessInfo.processInfo.systemUptime }
            #if DEBUG
            lastArrivalUptime = arrived ?? ProcessInfo.processInfo.systemUptime
            #endif
            let ranges = try? AnnexB.unitRanges(in: data)
            let keyframe = ranges?.contains {
                codec.isRandomAccess(firstByte: data[$0.lowerBound])
            } ?? false
            if let arrived { onTiming?(data.count, codec, arrived, ProcessInfo.processInfo.systemUptime - arrived) }
            onFrame?(ProjectionVideoFrame(data: data, codec: codec == .h264 ? .h264 : .hevc,
                presentationTimeNanoseconds: nil, isKeyFrame: keyframe, annexBUnitRanges: ranges))
        }
    }
}

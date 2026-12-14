import Foundation
#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif

/// Product audio routing. Calls and speech recognition, including a requested
/// microphone whose port cannot be used, must not be sent to LAN viewers.
public struct DerPlayAudioPolicy: ProjectionAudioPolicy {
    private let backgroundAudioSession: () -> Bool
    public init(holdsBackgroundAudioSession: @escaping () -> Bool = { false }) {
        backgroundAudioSession = holdsBackgroundAudioSession
    }
    public func holdsBackgroundAudioSession() -> Bool { backgroundAudioSession() }
    public func microphone(streamType: Int, audioType: String, inputRequested: Bool,
                           dataPort: Int?, isAAC: Bool, channels: Int) -> ProjectionMicrophoneDecision {
        let type = audioType.lowercased()
        let privatePlayback = ["telephony", "speechrecognition"].contains(type)
        let requested = streamType == 100 && (privatePlayback || type == "default")
            && (inputRequested || (dataPort ?? 0) > 0)
        let port = requested && !isAAC && channels == 1
            ? dataPort.flatMap { UInt16(exactly: $0) }.flatMap { $0 > 0 ? $0 : nil } : nil
        return .init(requested: requested, privatePlayback: privatePlayback, capturePort: port)
    }
    public func route(browserAvailable: Bool, privatePlayback: Bool,
                      microphoneRequested: Bool) -> ProjectionAudioRoute {
        browserAvailable && !privatePlayback && !microphoneRequested ? .browser : .local
    }
    public func makePlaybackFlow() -> any ProjectionAudioPlaybackFlow { AudioPlaybackFlow() }
}

/// Queue-confined local PCM playback policy. Decoder, engine, actual player and
/// feedback remain provider-owned. Keeps the existing two-second bound, 180/40ms
/// prebuffer, 500ms engine retry and underrun semantics.
public struct AudioPlaybackFlow: ProjectionAudioPlaybackFlow {
    public private(set) var queuedFrames = 0
    public private(set) var buffering = true
    public private(set) var underruns = 0
    private var retryPlaybackAt = 0.0
    public init() {}
    public func canEnqueue(frames: Int, sampleRate: Int) -> Bool {
        queuedFrames + frames <= sampleRate * 2
    }
    public mutating func beginPlaybackAttempt(now: TimeInterval) -> Bool {
        guard now >= retryPlaybackAt else { return false }
        retryPlaybackAt = now + 0.5
        return true
    }
    public mutating func scheduled(frames: Int) { queuedFrames += frames }
    /// True means pause the concrete player until sufficient audio is buffered again.
    public mutating func played(frames: Int) -> Bool {
        queuedFrames = max(0, queuedFrames - frames)
        guard queuedFrames == 0, !buffering else { return false }
        buffering = true; underruns += 1; return true
    }
    public mutating func readyToResume(sampleRate: Int, isAAC: Bool) -> Bool {
        let prebuffer = sampleRate * (isAAC ? 180 : 40) / 1000
        guard buffering, queuedFrames >= prebuffer else { return false }
        buffering = false; return true
    }
    public mutating func clearQueue() { queuedFrames = 0 }
}

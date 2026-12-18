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
        let type = audioType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Explicit input is private even for an unknown or unsupported stream type.
        let privateType = ["telephony", "speechrecognition"].contains(type)
        // /info declares input formats for type-100 "compatibility", but
        // the legacy capture policy intentionally does not open its microphone.
        // A positive peer audio port on this bidirectional profile is ambiguous:
        // keep playback local rather than risk forwarding a conversation to LAN.
        // The type-101 compatibility and media/alert profiles are output-only.
        let ambiguousCompatibilityInput = streamType == 100 && type == "compatibility"
            && (dataPort ?? 0) > 0
        let privatePlayback = inputRequested || privateType || ambiguousCompatibilityInput
        let requested = streamType == 100 && (privateType || type == "default")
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
        guard frames > 0, sampleRate > 0, sampleRate <= Int.max / 2 else { return false }
        let limit = sampleRate * 2
        return queuedFrames <= limit && frames <= limit - queuedFrames
    }
    public mutating func beginPlaybackAttempt(now: TimeInterval) -> Bool {
        guard now.isFinite, now >= retryPlaybackAt else { return false }
        retryPlaybackAt = now + 0.5
        return true
    }
    public mutating func scheduled(frames: Int) {
        guard frames > 0, frames <= Int.max - queuedFrames else { return }
        queuedFrames += frames
    }
    /// True means pause the concrete player until sufficient audio is buffered again.
    public mutating func played(frames: Int) -> Bool {
        guard frames > 0 else { return false }
        queuedFrames -= min(queuedFrames, frames)
        guard queuedFrames == 0, !buffering else { return false }
        buffering = true; underruns += 1; return true
    }
    public mutating func readyToResume(sampleRate: Int, isAAC: Bool) -> Bool {
        guard sampleRate > 0, sampleRate <= Int.max / 180 else { return false }
        let prebuffer = max(1, sampleRate * (isAAC ? 180 : 40) / 1000)
        guard buffering, queuedFrames >= prebuffer else { return false }
        buffering = false; return true
    }
    public mutating func clearQueue() {
        queuedFrames = 0
        buffering = true
        retryPlaybackAt = 0
    }
}

import Foundation

/// Audio decisions are supplied by the host's Core, not imported from a
/// concrete Core implementation by the projection provider.
public enum ProjectionAudioRoute: Equatable { case local, browser }

public protocol ProjectionAudioPlaybackFlow {
    var queuedFrames: Int { get }
    var underruns: Int { get }
    func canEnqueue(frames: Int, sampleRate: Int) -> Bool
    mutating func beginPlaybackAttempt(now: TimeInterval) -> Bool
    mutating func scheduled(frames: Int)
    mutating func played(frames: Int) -> Bool
    mutating func readyToResume(sampleRate: Int, isAAC: Bool) -> Bool
    mutating func clearQueue()
}

public protocol ProjectionAudioPolicy {
    func route(browserAvailable: Bool, privatePlayback: Bool, microphoneRequested: Bool) -> ProjectionAudioRoute
    /// A new independent flow for each stream; confinement to its render queue
    /// is the provider's responsibility. No AVFoundation objects cross the port.
    func makePlaybackFlow() -> any ProjectionAudioPlaybackFlow
}

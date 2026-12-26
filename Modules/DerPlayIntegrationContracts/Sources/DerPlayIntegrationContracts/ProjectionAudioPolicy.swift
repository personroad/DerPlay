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

/// A requested uplink remains private even when the peer port or codec is
/// unusable. A nil capture port means no recording or permission request.
public struct ProjectionMicrophoneDecision: Equatable {
    public let requested: Bool
    public let privatePlayback: Bool
    public let capturePort: UInt16?
    public init(requested: Bool, privatePlayback: Bool, capturePort: UInt16?) {
        self.requested = requested; self.privatePlayback = privatePlayback; self.capturePort = capturePort
    }
}

public protocol ProjectionAudioPolicy {
    func microphone(streamType: Int, audioType: String, inputRequested: Bool,
                    dataPort: Int?, isAAC: Bool, channels: Int) -> ProjectionMicrophoneDecision
    func route(browserAvailable: Bool, privatePlayback: Bool, microphoneRequested: Bool) -> ProjectionAudioRoute
    /// A new independent flow for each stream; confinement to its render queue
    /// is the provider's responsibility. No AVFoundation objects cross the port.
    func makePlaybackFlow() -> any ProjectionAudioPlaybackFlow
    /// Live system audio-session lease, queried on the existing render queue.
    func holdsBackgroundAudioSession() -> Bool
}

public extension ProjectionAudioPolicy {
    func holdsBackgroundAudioSession() -> Bool { false }
}

/// Accepted native SETUP evidence, not proof of playback or recording permission.
public struct ReceiverAudioStreamEvidence: Equatable, Sendable {
    public let stream: Int
    public let category: String
    public let codec: String
    public let sampleRate: Int
    public let channels: Int
    public let outputRoute: String
    public let inputRequested: Bool
    public let initialInputRoute: String
    public var submittedMicrophoneSource: String? = nil

    public init(stream: Int, category: String, codec: String, sampleRate: Int, channels: Int,
                outputRoute: String, inputRequested: Bool, initialInputRoute: String) {
        self.stream = stream; self.category = category; self.codec = codec
        self.sampleRate = sampleRate; self.channels = channels; self.outputRoute = outputRoute
        self.inputRequested = inputRequested; self.initialInputRoute = initialInputRoute
    }

    public static func category(stream: Int, type: String) -> String {
        if stream == 102 || (stream == 100 && type == "media") { return "music" }
        if stream == 100 && type == "telephony" { return "call" }
        if stream == 100 && type == "speechrecognition" { return "siri" }
        if (stream == 100 || stream == 101) && type == "navigation" { return "navigation" }
        if (stream == 100 || stream == 101) && type == "alert" { return "alert" }
        if stream == 101 { return "sharedPrompt" }
        return "mainUnknown"
    }
}

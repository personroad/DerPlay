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

/// Observed submission at the existing media sink boundary, not remote playback.
/// A compressed submission retains the SETUP codec label: encrypted transport
/// authentication does not independently identify the compressed bitstream.
public struct ReceiverAudioOutputEvidence: Equatable, Sendable {
    public let stage: String
    public let representation: String
    public let sampleRate: Double?
    public let channels: Int?
    public let bitsPerChannel: Int?
    public let interleaved: Bool?

    public init(stage: String, representation: String, sampleRate: Double? = nil,
                channels: Int? = nil, bitsPerChannel: Int? = nil, interleaved: Bool? = nil) {
        self.stage = stage; self.representation = representation; self.sampleRate = sampleRate
        self.channels = channels; self.bitsPerChannel = bitsPerChannel; self.interleaved = interleaved
    }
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
    public var observedOutput: ReceiverAudioOutputEvidence? = nil
    // Compressed submissions have no independent sample shape observation.
    public var outputMatchesSetupShape: Bool? {
        guard let observedOutput, let rate = observedOutput.sampleRate, let channels = observedOutput.channels else { return nil }
        return rate == Double(sampleRate) && channels == self.channels
    }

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

/// One concrete accepted SETUP, independent of the outer control/run lifetime.
/// The token outlives the native audio object when an output queue retains data.
public final class ReceiverAudioSetupLifetime: @unchecked Sendable {
    public let stream: Int
    public let connectionID: UInt64
    public let codec: String
    public let sampleRate: Int
    public let channels: Int
    private let lock = NSLock()
    private var retired = false
    private var onRetire: (() -> Void)?
    public init(stream: Int, connectionID: UInt64, codec: String, sampleRate: Int, channels: Int, onRetire: (() -> Void)? = nil) {
        self.onRetire = onRetire
        self.stream = stream; self.connectionID = connectionID
        self.codec = codec; self.sampleRate = sampleRate; self.channels = channels
    }
    public var isCurrent: Bool {
        lock.lock(); defer { lock.unlock() }
        return !retired
    }
    public func retire() {
        lock.lock()
        guard !retired else { lock.unlock(); return }
        retired = true
        let callback = onRetire
        onRetire = nil
        lock.unlock()
        callback?()
    }
}

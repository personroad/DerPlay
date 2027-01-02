import Foundation
import Network
import AVFoundation
import DerPlayIntegrationContracts

/// Apple host boundary, not a new SDK or protocol engine. The stable SDK
/// supplies capability and input contracts; native buffer/transport values stay
/// on the existing owner queue. These references let Core retain a selected
/// engine and admitted sessions without naming their concrete implementations.
public protocol ReceiverMediaSession: ProjectionInputEndpoint {
    var videoSourceID: UUID? { get }
    var videoSourceActive: Bool { get }
    var hasEventChannel: Bool { get }
    var onLog: ((String) -> Void)? { get set }
    var onBrowserAudio: ((Int, AVAudioPCMBuffer, UInt64) -> Void)? { get set }
    var onVideo: ((Data, VideoCodec) -> Void)? { get set }
    var onVideoSourceState: ((UUID, Bool) -> Void)? { get set }
    var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)? { get set }
    func requestKeyFrame() -> Bool
}

/// Optional observation of the existing native playback mixer format.
public protocol ReceiverNativePCMFormatSession: ReceiverMediaSession {
    var onNativePCMFormat: ((AVAudioFormat) -> Void)? { get set }
    var prefersNativePCM16: Bool { get set }
}

public protocol ReceiverAudioEvidenceSession: ReceiverMediaSession {
    var audioEvidenceEnabled: Bool { get set }
    var acceptedAudioEvidence: [ReceiverAudioStreamEvidence] { get }
}

/// Generic EasyConn has a single program wire lane, including legacy type 100
/// and buffered type 102. Retire the entire coalesced generation if a contributing
/// SETUP retires; never let one stream's stale PCM survive in the other stream's lane.
final class ReceiverAudioProgramGeneration: @unchecked Sendable {
    let id = UUID()
    private let lock = NSLock()
    private var members: [ReceiverAudioSetupLifetime] = []
    var isCurrent: Bool {
        lock.lock(); defer { lock.unlock() }
        return !members.isEmpty && members.allSatisfy { $0.isCurrent }
    }
    func admit(_ member: ReceiverAudioSetupLifetime) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard member.isCurrent, members.allSatisfy({ $0.isCurrent }) else { return false }
        if !members.contains(where: { $0 === member }) { members.append(member) }
        return true
    }
}

/// Opt-in for standard CarLife and generic EasyConn. Other providers and all
/// dedicated protocol routes retain the previous callbacks and stop contract.
public protocol ReceiverScopedAudioMediaSession: ReceiverMediaSession {
    var scopedAudioRetired: (() -> Void)? { get set }
    var scopedDecodedAudio: ((ReceiverAudioSetupLifetime, AVAudioPCMBuffer, UInt64) -> Void)? { get set }
    var scopedCompatibleAAC: ((ReceiverAudioSetupLifetime, Data, UInt64, Int) -> Bool)? { get set }
    var scopedVehicleVoiceSink: ((ReceiverAudioSetupLifetime, String, UUID) -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)? { get set }
}

/// Optional access to the negotiated, authenticated media AAC access units.
public protocol ReceiverAACMediaSession: ReceiverMediaSession {
    var onMediaAAC48: ((Data, UInt64) -> Void)? { get set }
}

/// Optional generic media access-unit route. False requests the existing PCM path.
public protocol ReceiverCompatibleAACMediaSession: ReceiverMediaSession {
    var compatibleMediaAAC: ((Data, UInt64, Int) -> Bool)? { get set }
}

/// Directed PCM voice output for a selected vehicle protocol.
public protocol ReceiverVehicleVoiceSession: ReceiverMediaSession {
    var vehicleMicRequest: ((Int, Int, UUID, ((Data) -> Void)?, (() -> Void)?) -> Void)? { get set }
    var vehicleVoiceSink: ((Int, String, UUID) -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)? { get set }
}

/// Dedicated call downlink for vehicle outputs.
public protocol ReceiverVehicleCallPlaybackSession: ReceiverMediaSession {
    var vehicleCallPlaybackSink: (() -> ((AVAudioPCMBuffer?, UInt64) -> Void)?)? { get set }
}

/// Start a negotiated vehicle microphone and return its stream-specific cancellation.
public typealias ReceiverVehicleCallMic = (_ receive: @escaping (Data) -> Void,
                                           _ unavailable: @escaping () -> Void) -> () -> Void

public protocol ReceiverVehicleCallMicrophoneSession: ReceiverMediaSession {
    var usesCallMicForSiri: Bool { get set }
    var vehicleCallMicSource: ((Int) -> ReceiverVehicleCallMic?)? { get set }
    var prefersSystemVoiceFallback: Bool { get set }
    var vehicleMicAdmission: (() -> Bool)? { get set }
}

public extension ReceiverVehicleCallMicrophoneSession {
    // Opt-in native policy; replacement providers retain their original behavior.
    var prefersSystemVoiceFallback: Bool { get { false } set {} }
    var vehicleMicAdmission: (() -> Bool)? { get { nil } set {} }
}

/// Optional native secondary-display capability; existing replacement engines need not implement it.
public protocol ReceiverSecondaryDisplayMedia: ReceiverMediaSession {
    var showingExternalMap: Bool { get }
    var externalMapEnabled: Bool { get }
    var externalVideoSourceID: UUID? { get }
    var onExternalVideoSourceState: ((UUID, Bool) -> Void)? { get set }
    func enableExternalMap(output: @escaping (Data, VideoCodec, Bool, Bool) -> Void,
                           resumeMain: @escaping () -> Void)
    func requestMapKeyFrame()
}

public extension ReceiverMediaSession {
    var outputVideoSourceID: UUID? {
        if let secondary = self as? any ReceiverSecondaryDisplayMedia, secondary.externalMapEnabled {
            return secondary.externalVideoSourceID
        }
        return videoSourceID
    }
}

public protocol ReceiverControlSessionPort: AnyObject {
    var receiverMedia: (any ReceiverMediaSession)? { get }
    var peerAddress: String { get set }
    var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)? { get set }
    func retireVerification() -> Bool
    func stopMedia(retire: Bool)
    func receive(_ data: Data, identity: AccessoryIdentity, makeInfo: () throws -> Data,
                 configureMedia: (any ReceiverMediaSession) -> Void,
                 onCommand: (String, String?) -> Void, send: (Data) -> Void,
                 onVerified: () -> Void, log: (String) -> Void) throws
}

/// One reference per admitted control session, not per packet/frame. Core's
/// existing reference identity checks and retirement tickets remain unchanged.
public final class ReceiverControlSession {
    public let implementation: any ReceiverControlSessionPort
    public init(_ implementation: any ReceiverControlSessionPort) { self.implementation = implementation }
    public var media: (any ReceiverMediaSession)? { implementation.receiverMedia }
    public var peerAddress: String {
        get { implementation.peerAddress }
        set { implementation.peerAddress = newValue }
    }
    public var onStartupMilestone: ((ProjectionStartupMilestone) -> Void)? {
        get { implementation.onStartupMilestone }
        set { implementation.onStartupMilestone = newValue }
    }
    public func retireVerification() -> Bool { implementation.retireVerification() }
    public func stopMedia(retire: Bool = false) { implementation.stopMedia(retire: retire) }
}

public protocol ReceiverProjectionEngine: DerPlayProvider {
    /// Fail closed for existing receivers. An alternate provider may explicitly
    /// declare it owns a different authentication mechanism.
    var requiresAccessoryIdentity: Bool { get }
    func start(advertise: Bool, isCurrent: @escaping () -> Bool,
               log: @escaping (String) -> Void, mainLog: @escaping (String) -> Void,
               onReady: @escaping (UInt16) -> Void, onFailure: @escaping (String) -> Void,
               onConnection: @escaping (NWConnection) -> Void)
    func makeSession(audioPolicy: any ProjectionAudioPolicy, useVerifiedStreams: Bool) -> ReceiverControlSession
    func attach(_ connection: NWConnection, state: ReceiverControlSession, identity: AccessoryIdentity?,
                isTransportCurrent: @escaping (NWConnection) -> Bool,
                isReceiving: @escaping (NWConnection) -> Bool,
                onReady: @escaping () -> Void,
                configureMedia: @escaping (any ReceiverMediaSession) -> Void,
                onCommand: @escaping (String, String?) -> Void,
                onVerified: @escaping () -> Void,
                onReadEnd: @escaping (NWConnection) -> Void,
                onTerminal: @escaping (NWConnection) -> Void,
                log: @escaping (String) -> Void)
    func stop()
}

public extension ReceiverProjectionEngine {
    var requiresAccessoryIdentity: Bool { true }
}

/// Core's generic registry needs a reference-conforming type, rather than a
/// protocol existential. Exactly one handle per selected source/run.
public final class ReceiverProjectionSource: DerPlayProvider {
    public let implementation: any ReceiverProjectionEngine
    public init(_ implementation: any ReceiverProjectionEngine) { self.implementation = implementation }
    public var descriptor: ProviderDescriptor { implementation.descriptor }
    public func stop() { implementation.stop() }
}

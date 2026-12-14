import Foundation

/// DerPlay-owned instrument kinds that support the receiver's stale-video recovery UI.
/// This enum is presentation-neutral; the AppHost owns localization and user messaging.
public enum ReconnectingInstrument: String, CaseIterable, Codable, Sendable {
    case ninebot
    case zeeho62
    case cfmoto

    public var displayName: String {
        switch self {
        case .ninebot: return "九号"
        case .zeeho62: return "极核 6.2 寸"
        case .cfmoto: return "春风"
        }
    }
}

/// Immutable token for one reconnect attempt. A newer attempt or receiver generation
/// invalidates this token, preventing stale delayed callbacks from affecting a new session.
public struct InstrumentRecoveryProbe: Equatable, Sendable {
    public let id: UUID
    public let instrument: ReconnectingInstrument
    public let address: String
    public let receiverGeneration: UUID
    public let reconnectStartedAt: TimeInterval

    public init(
        id: UUID = UUID(),
        instrument: ReconnectingInstrument,
        address: String,
        receiverGeneration: UUID,
        reconnectStartedAt: TimeInterval
    ) {
        self.id = id
        self.instrument = instrument
        self.address = address
        self.receiverGeneration = receiverGeneration
        self.reconnectStartedAt = reconnectStartedAt
    }
}

/// Pure decision policy shared by the receiver composition root and deterministic tests.
public enum InstrumentRecoveryPolicy {
    public static let staleVideoDelay: TimeInterval = 3

    /// Report a reconnect as stale only if this is still the active attempt, the receiver
    /// generation and Wi-Fi address are unchanged, and no new video arrived after reconnect.
    public static func shouldReportStale(
        probe: InstrumentRecoveryProbe,
        activeProbe: InstrumentRecoveryProbe?,
        currentGeneration: UUID,
        currentAddress: String?,
        lastInstrumentVideoAt: TimeInterval?
    ) -> Bool {
        guard activeProbe == probe,
              currentGeneration == probe.receiverGeneration,
              currentAddress == probe.address else { return false }
        return (lastInstrumentVideoAt ?? 0) < probe.reconnectStartedAt
    }
}

/// Queue-confined ownership of the real reconnect probe and video readiness.
/// The host schedules callbacks, performs I/O and emits UI events only.
public struct InstrumentRecoveryState {
    private var probe: InstrumentRecoveryProbe?
    public private(set) var lastVideoAt: TimeInterval?
    private var videoStale = false
    public init() {}

    public mutating func begin(instrument: ReconnectingInstrument, address: String,
                               generation: UUID, now: TimeInterval) -> InstrumentRecoveryProbe {
        let token = InstrumentRecoveryProbe(instrument: instrument, address: address,
            receiverGeneration: generation, reconnectStartedAt: now)
        probe = token
        return token
    }
    public mutating func reportStale(_ token: InstrumentRecoveryProbe, generation: UUID,
                                     address: String?) -> Bool {
        guard InstrumentRecoveryPolicy.shouldReportStale(probe: token, activeProbe: probe,
            currentGeneration: generation, currentAddress: address,
            lastInstrumentVideoAt: lastVideoAt) else { return false }
        // Ninebot retains its original diagnostic-only stale behavior.
        if token.instrument != .ninebot { videoStale = true }
        return true
    }
    /// Report first usable video and recovery, not arbitrary inter frames before an IDR.
    public mutating func observeVideo(isKeyFrame: Bool, now: TimeInterval) -> Bool {
        guard lastVideoAt != nil || isKeyFrame else { return false }
        let announce = lastVideoAt == nil || videoStale
        videoStale = false
        lastVideoAt = now
        return announce
    }
    public mutating func reset() { probe = nil; lastVideoAt = nil; videoStale = false }
}

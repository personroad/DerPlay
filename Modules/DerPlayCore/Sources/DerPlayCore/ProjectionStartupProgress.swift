import DerPlayIntegrationContracts

/// Main-queue product observation. Only the actual Pair-Verify and video
/// callbacks establish those facts; transport milestones cannot imply either.
public struct ProjectionStartupProgress {
    public enum DeadlineFailure: Equatable {
        case notAuthorized, noControlTCP, notVerified, noVideoSetup, noVideoTCP, noKeyFrame, noFirstFrame
    }
    public private(set) var milestone: ProjectionStartupMilestone?
    public private(set) var controlVerified = false
    public private(set) var receivedVideo = false
    public init() {}
    public mutating func reset() { self = Self() }
    @discardableResult
    public mutating func markVerified() -> Bool {
        guard !controlVerified else { return false }
        controlVerified = true; return true
    }
    public mutating func markVideo() { receivedVideo = true }
    public mutating func note(_ next: ProjectionStartupMilestone, expectsLocalControl: Bool) {
        guard expectsLocalControl, !receivedVideo, next.rawValue > (milestone?.rawValue ?? -1) else { return }
        milestone = next
    }
    public func deadlineFailure(requested: Bool, expectsLocalControl: Bool, tracksOpeningPicture: Bool,
                                allowsLongVideoWait: Bool) -> DeadlineFailure? {
        guard !receivedVideo else { return nil }
        if !requested && !controlVerified { return .notAuthorized }
        guard expectsLocalControl else { return nil }
        if !controlVerified { return tracksOpeningPicture && milestone == nil ? .noControlTCP : .notVerified }
        guard !allowsLongVideoWait else { return nil }
        switch milestone {
        case .record: return .noVideoSetup
        case .screenSetup: return .noVideoTCP
        case .videoTCP: return .noKeyFrame
        default: return .noFirstFrame
        }
    }
}

/// Admission for an encoded-video output queue. The engine owns its queue,
/// decoder and external lock; the injected flow owns the backlog policy.
public enum ProjectionOutputAdmission: Equatable {
    case deliver, skip, requestKeyFrame
}

public protocol ProjectionOutputFlow {
    var queued: Int { get }
    mutating func admit(isKeyFrame: Bool) -> ProjectionOutputAdmission
    /// An engine with stricter protocol-specific gating may admit a frame itself.
    mutating func recordExternalAdmission()
    mutating func consumed()
    /// Reset reference-loss tracking without forgetting outstanding queue work.
    mutating func resetReferenceLoss()
}

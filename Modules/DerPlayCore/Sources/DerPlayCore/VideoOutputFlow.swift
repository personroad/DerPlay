#if canImport(DerPlayIntegrationContracts)
import DerPlayIntegrationContracts
#endif

/// Existing six-frame bound and keyframe recovery semantics shared by native
/// vehicle outputs. All calls are serialized by the concrete engine's lock.
public struct VideoOutputFlow: ProjectionOutputFlow {
    public private(set) var queued = 0
    private var skipping = false
    public init() {}
    public mutating func admit(isKeyFrame: Bool) -> ProjectionOutputAdmission {
        if queued >= 6 {
            let request = !skipping
            skipping = true
            return request ? .requestKeyFrame : .skip
        }
        guard !skipping || isKeyFrame else { return .skip }
        skipping = false
        queued += 1
        return .deliver
    }
    public mutating func recordExternalAdmission() { queued += 1 }
    public mutating func consumed() { queued -= 1 }
    public mutating func resetReferenceLoss() { skipping = false }
}

import Foundation
import DerPlayIntegrationContracts

/// Queue-confined vehicle observations. Each instance uses one clock domain.
/// Preserve the provider's full sample, including fields unknown to the core.
/// No projection session, device substitution, or synthetic observations.
public struct VehicleDataHub<Sample> {
    private var samples: [String: (sample: Sample, observedAt: TimeInterval)] = [:]
    public init() {}
    @discardableResult public mutating func update(sourceID: String, sample: Sample, observedAt: TimeInterval) -> Bool {
        guard !sourceID.isEmpty, observedAt.isFinite,
              samples[sourceID].map({ $0.observedAt <= observedAt }) ?? true else { return false }
        samples[sourceID] = (sample, observedAt); return true
    }
    public func latest(sourceID: String) -> Sample? { samples[sourceID]?.sample }
    public func sample(sourceID: String, now: TimeInterval, maximumAge: TimeInterval) -> Sample? {
        guard maximumAge.isFinite, maximumAge >= 0, let entry = samples[sourceID] else { return nil }
        let age = now - entry.observedAt
        return age >= 0 && age <= maximumAge ? entry.sample : nil
    }
    public mutating func remove(sourceID: String) { samples.removeValue(forKey: sourceID) }
    public mutating func removeAll() { samples.removeAll() }
}

public extension VehicleDataHub where Sample == VehicleDataSample {
    @discardableResult mutating func update(sourceID: String, sample: VehicleDataSample) -> Bool {
        update(sourceID: sourceID, sample: sample, observedAt: sample.observedAt.timeIntervalSinceReferenceDate)
    }
    func sample(sourceID: String, now: Date, maximumAge: TimeInterval) -> VehicleDataSample? {
        sample(sourceID: sourceID, now: now.timeIntervalSinceReferenceDate, maximumAge: maximumAge)
    }
}

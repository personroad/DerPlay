import Foundation
import DerPlayIntegrationContracts

/// Independent, queue-confined vehicle observations. Never requires a projection session.
/// Data from different devices is not silently merged or substituted.
public struct VehicleDataHub {
    private var samples: [String: VehicleDataSample] = [:]
    public init() {}
    @discardableResult public mutating func update(sourceID: String, sample: VehicleDataSample) -> Bool {
        guard !sourceID.isEmpty, samples[sourceID].map({ $0.observedAt <= sample.observedAt }) ?? true else { return false }
        samples[sourceID] = sample; return true
    }
    public func sample(sourceID: String, now: Date, maximumAge: TimeInterval) -> VehicleDataSample? {
        guard maximumAge.isFinite, maximumAge >= 0, let sample = samples[sourceID] else { return nil }
        let age = now.timeIntervalSince(sample.observedAt)
        return age >= 0 && age <= maximumAge ? sample : nil
    }
    public mutating func remove(sourceID: String) { samples.removeValue(forKey: sourceID) }
}

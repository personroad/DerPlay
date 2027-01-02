import Foundation

/// The CarPlay audio declaration switch, saved by the selected vehicle when available.
public final class SoundSettingsStore {
    public enum Vehicle: Equatable {
        case instrument(Int)
        case preset(String)

        fileprivate var preferenceKey: String {
            switch self {
            case .instrument(let mode): return "carPlayInstrumentAudioChannel.\(mode)"
            case .preset(let id): return "carPlayPresetAudioChannel.\(id)"
            }
        }
    }

    private static let globalAudioChannelKey = "unifiedCarPlayAudioChannelEnabled"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func carPlayAudioChannelEnabled(for vehicle: Vehicle?) -> Bool {
        carPlayAudioChannelEnabled(for: vehicle, fallbackToGlobal: false)
    }

    /// Distinguish an explicit saved preference from an inherited/default value.
    public func storedCarPlayAudioChannelEnabled(for vehicle: Vehicle?) -> Bool? {
        defaults.object(forKey: vehicle?.preferenceKey ?? Self.globalAudioChannelKey) as? Bool
    }

    public func carPlayAudioChannelEnabled(for vehicle: Vehicle?, fallbackToGlobal: Bool) -> Bool {
        if let value = storedCarPlayAudioChannelEnabled(for: vehicle) { return value }
        if fallbackToGlobal { return defaults.object(forKey: Self.globalAudioChannelKey) as? Bool ?? true }
        return true
    }

    public func setCarPlayAudioChannelEnabled(_ enabled: Bool, for vehicle: Vehicle?) {
        let key = vehicle?.preferenceKey ?? Self.globalAudioChannelKey
        defaults.set(enabled, forKey: key)
    }
}

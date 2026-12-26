import Foundation

/// Product-owned persisted device selection. The host supplies the existing
/// preference keys so upgrades retain the installed settings and per-device
/// profile IDs. Reads remain live; no second cache or storage migration.
public struct VehicleSelectionStore {
    public struct Keys {
        public let identifier: String
        public let name: String
        public let profilePrefix: String
        public init(identifier: String, name: String, profilePrefix: String) {
            self.identifier = identifier; self.name = name; self.profilePrefix = profilePrefix
        }
    }
    private let defaults: UserDefaults
    private let keys: Keys
    public init(defaults: UserDefaults, keys: Keys) { self.defaults = defaults; self.keys = keys }
    public var rawIdentifier: String? { defaults.string(forKey: keys.identifier) }
    public var identifier: UUID? { rawIdentifier.flatMap(UUID.init(uuidString:)) }
    public var name: String? { defaults.string(forKey: keys.name) }
    public func profile(for id: UUID) -> String? { defaults.string(forKey: keys.profilePrefix + id.uuidString) }
    public func setProfile(_ profile: String, for id: UUID) { defaults.set(profile, forKey: keys.profilePrefix + id.uuidString) }
    public func removeProfile(for id: UUID) { defaults.removeObject(forKey: keys.profilePrefix + id.uuidString) }
    /// Preserve the original spelling of a migrated UUID and existing profile if omitted.
    public func save(rawIdentifier: String, name: String, profile: String? = nil) {
        guard let id = UUID(uuidString: rawIdentifier) else { return }
        defaults.set(rawIdentifier, forKey: keys.identifier)
        defaults.set(name, forKey: keys.name)
        if let profile { setProfile(profile, for: id) }
    }
    public func save(id: UUID, name: String, profile: String? = nil) {
        save(rawIdentifier: id.uuidString, name: name, profile: profile)
    }
    /// Deselecting a device does not erase remembered profiles or credentials.
    public func clearSelection() {
        defaults.removeObject(forKey: keys.identifier)
        defaults.removeObject(forKey: keys.name)
    }
}

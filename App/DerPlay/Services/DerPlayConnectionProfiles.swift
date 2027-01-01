import Foundation

/// Only explicit user connection preferences are copied. Never archive the
/// defaults domain, device reports, credentials, diagnostic logs or pairings.
struct DerPlayConnectionSnapshot: Codable, Equatable {
    struct Network: Codable, Equatable {
        let ssid: String
        let channel: UInt8
        let isOpen: Bool
    }
    var values: [String: Data]
    var network: Network?
    // Legacy schema field, decoded for compatibility only; never applied.
    var screenIcons: [String: Int]
    var ninebotSelections: [String: String]

    static let keys: Set<String> = Set("""
    connectionMode derplay.profile.bluetoothSetup receiverName headUnitOutputV2 headUnitOutput carLifeEnabled importedVehiclePresetID videoOutputEnabled videoOutputPort secureVideoOutputPort browserInstrumentMap portraitDisplay displayResolutionTier displayAspectRatio displaySizeMode displayMaxFPS videoCodec widthPhysicalMM browserPerformance autoRestart showTouches carButton carScreenDefault derplay.carLife.canvasDirection derplay.genericEasyConn.maxFPS derplay.automotiveEasyConn.canvas derplay.automotiveEasyConn.maxFPS derplay.automotiveEasyConn.boundNetworkAutoStart experimentalInstrumentAutoStart derplay.localCarPlay.receiveAudio unifiedCarPlayAudioChannelEnabled derplay.dockPosition carLinkHeadUnitAddress carLifeAddress zeehoAddress zeehoSEPlusAddress qjZeehoAddress cfmotoAddress eylinkAddress ninebotAddress ninebot43Address tailingAddress tailingSevenAddress zeehoSEPlusFrameRate zeehoSEPlusCanvas zeehoSEPlusVideoMode zeehoSEPlusAutomaticAddress zeeho62AutomaticAddress zeehoAE4iFrameRate zeehoAE4iBitrate zeehoAE4iEncodeProfile httpsMode httpsDuckDomain customVehicleButtonPNG ninebot43VehiclePairingExperiment ninebot43VehiclePairingExperiment.5inch ninebot43VehiclePairingExperiment.7inch projectionActivityBMSOutput projectionActivityBMS.charge projectionActivityBMS.voltage projectionActivityBMS.power antBMSEnabled antBMSPeripheral antBMSName
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    // These namespaces are exclusively user settings, unlike the similarly
    // named learned motoplayCanvas / CarLife raster / EasyConn sent records.
    static func allows(_ key: String) -> Bool {
        if keys.contains(key) || retiredBMSOverlayKeys.contains(key) { return true }
        guard key.count <= 512 else { return false }
        if key.hasPrefix("carPlayPresetAudioChannel.") { return key.count > "carPlayPresetAudioChannel.".count }
        if key.hasPrefix("motorcycleIP-") || key.hasPrefix("motorcycleBLE-") { return !key.lowercased().contains("password") && !key.lowercased().contains("secret") && !key.lowercased().contains("token") }
        if key.hasPrefix("bmsFamily.") { return UUID(uuidString: String(key.dropFirst("bmsFamily.".count))) != nil }
        for prefix in ["carPlayViewArea.", "derplay.dockPosition.", "carPlayInstrumentAudioChannel.", "derplay.genericEasyConn.canvas.", "zxmoto.", "handlebarBluetooth."] where key.hasPrefix(prefix) {
            let suffix = key.dropFirst(prefix.count)
            guard let id = suffix.split(separator: ".").first, let number = Int(id), number >= 0 else { return false }
            let tail = String(suffix.dropFirst(id.count))
            switch prefix {
            case "zxmoto.": return tail == ".address" || tail == ".port"
            case "handlebarBluetooth.": return [".mapping", ".volume", ".restoreVolume", ".singleTapActions"].contains(tail) || tail.hasPrefix(".action.")
            case "carPlayViewArea.": return true
            default: return tail.isEmpty
            }
        }
        return false
    }
    // Accept retired overlay keys in old snapshots, never capture or restore them.
    static let retiredBMSOverlayKeys: Set<String> = Set("bmsOverlayOutput antBMSCardFields antBMSCardSize antBMSPosition antBMSCardBackground antBMSCardStyle antBMSCardLoss antBMSCardAnchorX antBMSCardAnchorY antBMSCardCustomSize antBMSReservedPosition antBMSReservedAnchor antBMSReservedStatus".split(separator: " ").map(String.init))
    static func removeRetiredBMSOverlayPreferences(from defaults: UserDefaults) {
        for key in retiredBMSOverlayKeys { defaults.removeObject(forKey: key) }
    }
    // Legacy generic volume mappings are recognized for migration, never applied.
    static func retiredGenericHandlebar(_ key: String) -> Bool {
        guard key.hasPrefix("handlebarBluetooth."),
              let id = key.dropFirst("handlebarBluetooth.".count).split(separator: ".").first,
              let mode = Int(id) else { return false }
        return [0, 1, 201, 203, 204, 205, 206].contains(mode)
    }
    static func removeRetiredGenericHandlebarPreferences(from defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys where retiredGenericHandlebar(key) {
            defaults.removeObject(forKey: key)
        }
    }
    static func encode(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["value": value], format: .binary, options: 0)
    }
    static func decode(_ data: Data) throws -> Any {
        guard data.count <= 2_000_000,
              let wrapper = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              wrapper.count == 1, let value = wrapper["value"] else { throw DerPlayProfileError.invalid }
        return value
    }
    static func capture(_ defaults: UserDefaults, network: Network?, ninebotSelections: [String: String]) throws -> Self {
        var values: [String: Data] = [:]
        // Filter before encoding. No data from excluded keys is ever serialized.
        let activeBMSFamily = defaults.string(forKey: "antBMSPeripheral").map { "bmsFamily." + $0 }
        for key in defaults.dictionaryRepresentation().keys where allows(key) && key != "widthPhysicalMM" && key != "carScreenDefault" && !retiredGenericHandlebar(key) && !retiredBMSOverlayKeys.contains(key) {
            if key.hasPrefix("bmsFamily."), key != activeBMSFamily { continue }
            if let value = defaults.object(forKey: key) { values[key] = try encode(value) }
        }
        let result = Self(values: values, network: network, screenIcons: [:], ninebotSelections: ninebotSelections)
        _ = try result.decodedValues()
        return result
    }
    func decodedValues() throws -> [String: Any] {
        guard values.count <= 4096, screenIcons.count <= 64,
              Set(ninebotSelections.keys).isSubset(of: ["", ".5inch", ".7inch"]),
              ninebotSelections.values.allSatisfy({ $0.isEmpty || UUID(uuidString: $0) != nil }),
              screenIcons.values.allSatisfy({ (1...1000).contains($0) }) else { throw DerPlayProfileError.invalid }
        if let network, network.ssid.isEmpty || !(1...196).contains(network.channel) { throw DerPlayProfileError.invalid }
        var result: [String: Any] = [:]
        for (key, data) in values {
            guard Self.allows(key) else { throw DerPlayProfileError.invalid }
            if key == "widthPhysicalMM" || key == "carScreenDefault" || Self.retiredGenericHandlebar(key) || Self.retiredBMSOverlayKeys.contains(key) { continue }
            let value = try Self.decode(data)
            if key == "customVehicleButtonPNG" {
                guard value is Data else { throw DerPlayProfileError.invalid }
            } else if let array = value as? [Any] {
                guard key.hasPrefix("carPlayViewArea."),
                      array.count <= 128, array.allSatisfy({ $0 is String || $0 is NSNumber }) else { throw DerPlayProfileError.invalid }
                if key.hasPrefix("carPlayViewArea.") {
                    guard [4, 8, 11, 12, 22].contains(array.count), array.allSatisfy({ $0 is Int }) else { throw DerPlayProfileError.invalid }
                }
            } else {
                guard value is String || value is NSNumber else { throw DerPlayProfileError.invalid }
            }
            switch key {
            case "connectionMode", "displayResolutionTier", "httpsMode":
                guard let n = value as? Int, (0...2).contains(n) else { throw DerPlayProfileError.invalid }
            case "antBMSPeripheral":
                guard let s = value as? String, UUID(uuidString: s) != nil else { throw DerPlayProfileError.invalid }
            case "displaySizeMode":
                guard let n = value as? Int, (0...1).contains(n) else { throw DerPlayProfileError.invalid }
            case "displayMaxFPS":
                guard let n = value as? Int, [0, 30, 60].contains(n) else { throw DerPlayProfileError.invalid }
            case "videoCodec":
                guard let s = value as? String, ["auto", "h264", "h265"].contains(s) else { throw DerPlayProfileError.invalid }
            case "videoOutputPort", "secureVideoOutputPort":
                guard let n = value as? Int, (1...65535).contains(n) else { throw DerPlayProfileError.invalid }
            default: break
            }
            result[key] = value
        }
        return result
    }
    /// Validate the entire snapshot before writing. Absent saved preferences
    /// are removed, not inherited from the previous profile.
    func apply(to defaults: UserDefaults) throws {
        let decoded = try decodedValues()
        for key in defaults.dictionaryRepresentation().keys where Self.allows(key) && decoded[key] == nil && !key.hasPrefix("bmsFamily.") {
            defaults.removeObject(forKey: key)
        }
        if let id = decoded["antBMSPeripheral"] as? String {
            let key = "bmsFamily." + id
            if decoded[key] == nil { defaults.removeObject(forKey: key) }
        }
        for (key, value) in decoded { defaults.set(value, forKey: key) }
    }
    func matches(_ other: Self) -> Bool {
        guard network == other.network, ninebotSelections == other.ninebotSelections,
              let a = try? decodedValues(), let b = try? other.decodedValues() else { return false }
        return NSDictionary(dictionary: a).isEqual(to: b)
    }
}

enum DerPlayProfileError: Error { case invalid, duplicate, missing, unavailable }
struct DerPlayConnectionProfile: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var summary: String
    var snapshot: DerPlayConnectionSnapshot
}

/// A single versioned, atomically replaced local preferences record. Invalid
/// or newer data is never silently overwritten. No profile activation starts a session.
struct DerPlayConnectionProfileStore {
    static let key = "derplay.connectionProfiles.v1"
    struct Library: Codable {
        var version = 1
        var profiles: [DerPlayConnectionProfile] = []
        var activeID: UUID?
        var active: DerPlayConnectionProfile? { profiles.first { $0.id == activeID } }
    }
    var defaults: UserDefaults = .standard
    func load() throws -> Library {
        guard let raw = defaults.object(forKey: Self.key) else { return Library() }
        guard let data = raw as? Data, data.count <= 32_000_000 else { throw DerPlayProfileError.invalid }
        let library = try JSONDecoder().decode(Library.self, from: data)
        guard library.version == 1, library.profiles.count <= 64,
              Set(library.profiles.map(\.id)).count == library.profiles.count,
              library.activeID == nil || library.active != nil else { throw DerPlayProfileError.invalid }
        return library
    }
    func save(_ library: Library) throws {
        // Do not replace an unreadable library or a future schema.
        _ = try load()
        let data = try JSONEncoder().encode(library)
        guard library.version == 1, library.profiles.count <= 64, data.count <= 32_000_000,
              library.activeID == nil || library.active != nil else { throw DerPlayProfileError.invalid }
        defaults.set(data, forKey: Self.key)
    }
    static func name(_ input: String, in library: Library, except: UUID? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 48, name.rangeOfCharacter(from: .controlCharacters) == nil else { throw DerPlayProfileError.invalid }
        guard !library.profiles.contains(where: { $0.id != except && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw DerPlayProfileError.duplicate }
        return name
    }
    func add(name: String, summary: String, snapshot: DerPlayConnectionSnapshot, activate: Bool = true) throws {
        var library = try load()
        let name = try Self.name(name, in: library)
        _ = try snapshot.decodedValues()
        let profile = DerPlayConnectionProfile(id: UUID(), name: name, summary: summary, snapshot: snapshot)
        library.profiles.append(profile)
        if activate { library.activeID = profile.id }
        try save(library)
    }
    func rename(_ id: UUID, name: String) throws {
        var library = try load()
        guard let index = library.profiles.firstIndex(where: { $0.id == id }) else { throw DerPlayProfileError.missing }
        library.profiles[index].name = try Self.name(name, in: library, except: id)
        try save(library)
    }
    func update(_ id: UUID, summary: String, snapshot: DerPlayConnectionSnapshot) throws {
        var library = try load()
        guard let index = library.profiles.firstIndex(where: { $0.id == id }) else { throw DerPlayProfileError.missing }
        _ = try snapshot.decodedValues()
        library.profiles[index].snapshot = snapshot
        library.profiles[index].summary = summary
        library.activeID = id
        try save(library)
    }
    func remove(_ id: UUID) throws {
        var library = try load()
        library.profiles.removeAll { $0.id == id }
        if library.activeID == id { library.activeID = nil }
        try save(library)
    }
    /// Transaction boundary: a failure before/after the host refresh restores
    /// the old settings and keeps the previously selected profile.
    func activate(_ id: UUID, validate: (DerPlayConnectionSnapshot) throws -> Void,
                  capture: () throws -> DerPlayConnectionSnapshot,
                  apply: (DerPlayConnectionSnapshot) throws -> Void) throws {
        var library = try load()
        guard let profile = library.profiles.first(where: { $0.id == id }) else { throw DerPlayProfileError.missing }
        _ = try profile.snapshot.decodedValues()
        try validate(profile.snapshot)
        let previous = try capture()
        do {
            try apply(profile.snapshot)
            library.activeID = id
            try save(library)
        } catch {
            do { try apply(previous) } catch { throw DerPlayProfileError.unavailable }
            throw error
        }
    }
}

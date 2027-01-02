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
    // Optional, editor-only metadata: old v1 records decode without it. Only
    // the selected mode's flattened values are ever applied to UserDefaults.
    var modePreferences: [String: [String: Data]]? = nil

    // Existing flat keys reused by multiple modes. Missing keys deliberately
    // use the original production fallback, never a different mode's value.
    static let modePreferenceKeys: Set<String> = Set("""
    displayResolutionTier displayAspectRatio displaySizeMode displayMaxFPS videoCodec portraitDisplay browserInstrumentMap browserPerformance autoRestart showTouches unifiedCarPlayAudioChannelEnabled derplay.dockPosition derplay.dockPosition.0 derplay.carLife.canvasDirection derplay.genericEasyConn.maxFPS derplay.automotiveEasyConn.canvas derplay.automotiveEasyConn.maxFPS derplay.automotiveEasyConn.boundNetworkAutoStart experimentalInstrumentAutoStart zeehoAddress zeehoSEPlusAddress qjZeehoAddress cfmotoAddress ninebotAddress ninebot43Address tailingAddress tailingSevenAddress eylinkAddress carLifeAddress carLinkHeadUnitAddress zeehoSEPlusFrameRate zeehoSEPlusCanvas zeehoSEPlusVideoMode zeehoSEPlusAutomaticAddress zeeho62AutomaticAddress zeehoAE4iFrameRate zeehoAE4iBitrate zeehoAE4iEncodeProfile videoOutputPort secureVideoOutputPort httpsMode httpsDuckDomain
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static func modeScope(rawMode: Int?, browser: Bool, presetID: String?) -> String {
        if let presetID { return "preset:" + presetID }
        guard let rawMode, rawMode != 0 else { return browser ? "browser" : "local" }
        return "mode:" + String(rawMode)
    }

    private static func validModeScope(_ scope: String) -> Bool {
        if scope == "local" || scope == "browser" { return true }
        if scope.hasPrefix("mode:"), let raw = Int(scope.dropFirst(5)) { return raw >= 0 && raw <= 65535 }
        return scope.hasPrefix("preset:") && scope.count > 7 && scope.count <= 256 && scope.rangeOfCharacter(from: .controlCharacters) == nil
    }

    mutating func selectMode(from previous: String, to next: String, rawMode: Int, browser: Bool, presetID: String?) throws {
        guard Self.validModeScope(previous), Self.validModeScope(next) else { throw DerPlayProfileError.invalid }
        if previous != next {
            var bank = modePreferences ?? [:]
            bank[previous] = values.filter { Self.modePreferenceKeys.contains($0.key) }
            let nextValues = bank.removeValue(forKey: next) ?? [:]
            for key in Self.modePreferenceKeys { values.removeValue(forKey: key) }
            for (key, value) in nextValues { values[key] = value }
            modePreferences = bank.isEmpty ? nil : bank
        }
        try setDraftPreference("headUnitOutputV2", rawMode)
        try setDraftPreference("importedVehiclePresetID", presetID)
        if rawMode == 0 && presetID == nil { try setDraftPreference("videoOutputEnabled", browser) }
        try setDraftPreference("derplay.localCarPlay.receiveAudio", false)
        _ = try decodedValues()
    }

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
        if let bank = modePreferences {
            guard bank.count <= 128, bank.values.reduce(0, { $0 + $1.values.reduce(0, { $0 + $1.count }) }) <= 2_000_000 else { throw DerPlayProfileError.invalid }
            for (scope, preferences) in bank {
                guard Self.validModeScope(scope), Set(preferences.keys).isSubset(of: Self.modePreferenceKeys) else { throw DerPlayProfileError.invalid }
                _ = try Self(values: preferences, network: nil, screenIcons: [:], ninebotSelections: [:]).decodedValues()
            }
        }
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
            case "derplay.genericEasyConn.maxFPS", "derplay.automotiveEasyConn.maxFPS":
                guard let n = value as? Int, [0, 30, 60].contains(n) else { throw DerPlayProfileError.invalid }
            case "derplay.carLife.canvasDirection":
                guard let n = value as? Int, (0...2).contains(n) else { throw DerPlayProfileError.invalid }
            case "zeehoAE4iFrameRate", "zeehoSEPlusFrameRate":
                guard let n = value as? Int, [25, 30, 45, 50, 60].contains(n) else { throw DerPlayProfileError.invalid }
            case "zeehoAE4iBitrate":
                guard let n = value as? Int, [0, 12, 15, 18, 24, 30].contains(n) else { throw DerPlayProfileError.invalid }
            case "zeehoAE4iEncodeProfile", "zeehoSEPlusCanvas", "zeehoSEPlusVideoMode":
                guard let n = value as? Int, (0...1).contains(n) else { throw DerPlayProfileError.invalid }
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
    // A descriptor is supplied by the existing output policy; this model never
    // infers which protocol or raster a vehicle supports.
    struct LegacyRasterPreference {
        let key: String
        let automaticValue: Int
    }
    mutating func retireLegacyRaster(_ preference: LegacyRasterPreference?) throws {
        guard let preference else { return }
        guard preference.key == "derplay.automotiveEasyConn.canvas" || preference.key.hasPrefix("derplay.genericEasyConn.canvas.") else { throw DerPlayProfileError.invalid }
        try setDraftPreference(preference.key, preference.automaticValue)
    }

    /// Preserve missing legacy confirm/back action entries when a dedicated
    /// mapping is explicitly changed. Never write a retired generic mapping.
    mutating func migrateLegacyHandlebarActions(prefix: String, actions: [String: String]) throws {
        guard prefix.hasPrefix("handlebarBluetooth."), prefix.hasSuffix("."),
              Self.allows(prefix + "mapping"), !Self.retiredGenericHandlebar(prefix + "mapping") else { throw DerPlayProfileError.invalid }
        for (gesture, value) in actions {
            let key = prefix + "action." + gesture
            if values[key] == nil { try setDraftPreference(key, value) }
        }
    }

    mutating func setDraftPreference(_ key: String, _ value: Any?) throws {
        guard Self.allows(key), !Self.retiredGenericHandlebar(key), !Self.retiredBMSOverlayKeys.contains(key) else { throw DerPlayProfileError.invalid }
        if let value { values[key] = try Self.encode(value) }
        else { values.removeValue(forKey: key) }
    }

    /// New connection starts with explicit display defaults while preserving shared
    /// network, vehicle references and other device-specific preferences.
    func newConnectionDefaults(localOutput: Int, standardTier: Int) throws -> Self {
        var draft = self
        draft.modePreferences = nil
        for key in Self.modePreferenceKeys { draft.values.removeValue(forKey: key) }
        for key in Array(draft.values.keys) where key == "derplay.dockPosition" || key.hasPrefix("derplay.dockPosition.") || key.hasPrefix("carPlayViewArea.") {
            draft.values.removeValue(forKey: key)
        }
        for key in ["importedVehiclePresetID", "headUnitOutput", "carLifeEnabled", "displayAspectRatio", "derplay.carLife.canvasDirection", "portraitDisplay", "derplay.automotiveEasyConn.canvas", "derplay.genericEasyConn.maxFPS", "derplay.automotiveEasyConn.maxFPS"] {
            draft.values.removeValue(forKey: key)
        }
        for key in Array(draft.values.keys) where key.hasPrefix("derplay.genericEasyConn.canvas.") { draft.values.removeValue(forKey: key) }
        let defaults: [String: Any] = ["headUnitOutputV2": localOutput, "videoOutputEnabled": false,
            "displayResolutionTier": standardTier, "videoCodec": "auto", "displayMaxFPS": 0, "displaySizeMode": 0,
            "derplay.localCarPlay.receiveAudio": false]
        for (key, value) in defaults { draft.values[key] = try Self.encode(value) }
        _ = try draft.decodedValues()
        return draft
    }

    // Editor equality also includes the inactive-mode bank; runtime matching
    // intentionally ignores editor-only metadata.
    func editorMatches(_ other: Self) -> Bool {
        matches(other) && (modePreferences ?? [:]) == (other.modePreferences ?? [:])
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
              Set(library.profiles.map(\.id)).count == library.profiles.count,
              library.activeID == nil || library.active != nil else { throw DerPlayProfileError.invalid }
        defaults.set(data, forKey: Self.key)
    }
    static func name(_ input: String, in library: Library, except: UUID? = nil) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 48, name.rangeOfCharacter(from: .controlCharacters) == nil else { throw DerPlayProfileError.invalid }
        guard !library.profiles.contains(where: { $0.id != except && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw DerPlayProfileError.duplicate }
        return name
    }
    @discardableResult
    func add(name: String, summary: String, snapshot: DerPlayConnectionSnapshot) throws -> UUID {
        var library = try load()
        let name = try Self.name(name, in: library)
        _ = try snapshot.decodedValues()
        let profile = DerPlayConnectionProfile(id: UUID(), name: name, summary: summary, snapshot: snapshot)
        library.profiles.append(profile)
        try save(library)
        return profile.id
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
        try save(library)
    }
    func remove(_ id: UUID) throws {
        var library = try load()
        library.profiles.removeAll { $0.id == id }
        if library.activeID == id { library.activeID = nil }
        try save(library)
    }

}

/// A value-only editing session. No defaults, runtime controls, credentials or
/// application callbacks are reachable from this object. Targets are copies,
/// not references to a mutable library record or editor.
struct DerPlayConnectionDraft {
    let token = UUID()
    private(set) var profileID: UUID?
    private(set) var snapshot: DerPlayConnectionSnapshot
    private(set) var baseline: DerPlayConnectionSnapshot
    var isDirty: Bool { !snapshot.editorMatches(baseline) }
    init(profileID: UUID?, snapshot: DerPlayConnectionSnapshot) {
        self.profileID = profileID
        self.snapshot = snapshot
        self.baseline = snapshot
    }
    mutating func edit(_ change: (inout DerPlayConnectionSnapshot) throws -> Void) throws {
        var candidate = snapshot
        try change(&candidate)
        _ = try candidate.decodedValues()
        snapshot = candidate
    }
    mutating func saved(as id: UUID) { profileID = id; baseline = snapshot }
    func reopened() -> Self {
        var result = Self(profileID: profileID, snapshot: snapshot)
        result.baseline = baseline
        return result
    }
    var target: DerPlayConnectionTarget { .init(profileID: profileID, snapshot: snapshot) }
}

/// Memory-only drafts, keyed by entry rather than the last visible page.
/// Reopening rotates the token, rejecting callbacks from dismissed controls.
struct DerPlayConnectionDraftCache {
    enum Entry: Hashable { case current(UUID?), new, saved(UUID), failedRefresh }
    private var drafts: [Entry: DerPlayConnectionDraft] = [:]
    mutating func retain(_ draft: DerPlayConnectionDraft, at entry: Entry) {
        if draft.isDirty { drafts[entry] = draft } else { drafts.removeValue(forKey: entry) }
        // Bounded by the profile-library limit, plus current/new transient slots.
        if drafts.count > 130, let victim = drafts.keys.first(where: { $0 != entry }) { drafts.removeValue(forKey: victim) }
    }
    mutating func resume(_ entry: Entry) -> DerPlayConnectionDraft? { drafts.removeValue(forKey: entry)?.reopened() }
    mutating func discard(_ entry: Entry) { drafts.removeValue(forKey: entry) }
    mutating func removeProfile(_ id: UUID) {
        drafts.removeValue(forKey: .saved(id)); drafts.removeValue(forKey: .current(id))
    }
}

struct DerPlayConnectionTarget: Equatable {
    let profileID: UUID?
    let snapshot: DerPlayConnectionSnapshot
}

extension DerPlayConnectionProfileStore {
    /// Save the draft without selecting it or changing the running preferences.
    func saveDraft(_ draft: DerPlayConnectionDraft, name: String? = nil, summary: String) throws -> UUID {
        if let name { return try add(name: name, summary: summary, snapshot: draft.snapshot) }
        guard let id = draft.profileID else { throw DerPlayProfileError.invalid }
        try update(id, summary: summary, snapshot: draft.snapshot)
        return id
    }

    /// Apply the exact staged value, even if its source record was edited or
    /// deleted in the meantime. Only label a target with an ID that still exists.
    /// Called exclusively after the host has stopped the old session.
    func applyTarget(_ target: DerPlayConnectionTarget, validate: (DerPlayConnectionSnapshot) throws -> Void,
                     capture: () throws -> DerPlayConnectionSnapshot, apply: (DerPlayConnectionSnapshot) throws -> Void) throws {
        var library = try load()
        _ = try target.snapshot.decodedValues()
        try validate(target.snapshot)
        let previous = try capture()
        do {
            try apply(target.snapshot)
            library.activeID = library.profiles.first { $0.id == target.profileID && $0.snapshot.editorMatches(target.snapshot) }?.id
            try save(library)
        } catch {
            do { try apply(previous) } catch { throw DerPlayProfileError.unavailable }
            throw error
        }
    }
}

/// One manual whole-connection refresh owns at most one rollback attempt.
/// All fields are values; no credentials, live sessions, timers or callbacks.
struct DerPlayConnectionRefreshRecovery {
    enum Phase: Equatable { case settling, targetStarting, restoring, originalStarting, finished }
    enum Failure: Equatable { case restoreOriginal, finishFailed, ignored }
    let id = UUID()
    let original: DerPlayConnectionTarget
    let target: DerPlayConnectionTarget
    private(set) var phase: Phase = .settling
    private var foregroundStartupSeconds = 0
    static let startupBudgetSeconds = 120

    init(original: DerPlayConnectionTarget, target: DerPlayConnectionTarget) {
        self.original = original; self.target = target
    }

    mutating func beginTarget() -> Bool {
        guard phase == .settling else { return false }
        phase = .targetStarting; foregroundStartupSeconds = 0; return true
    }
    mutating func fail() -> Failure {
        switch phase {
        case .settling, .targetStarting:
            phase = .restoring; return .restoreOriginal
        case .originalStarting:
            phase = .finished; return .finishFailed
        case .restoring, .finished: return .ignored
        }
    }
    mutating func beginOriginal() -> Bool {
        guard phase == .restoring else { return false }
        phase = .originalStarting; foregroundStartupSeconds = 0; return true
    }
    /// Only the current receiver's source video evidence completes an attempt.
    mutating func sourceReady() -> Phase? {
        guard phase == .targetStarting || phase == .originalStarting else { return nil }
        let previous = phase; phase = .finished; return previous
    }
    mutating func tick(foregroundAndSafe: Bool) -> Bool {
        guard phase == .targetStarting || phase == .originalStarting, foregroundAndSafe else { return false }
        foregroundStartupSeconds += 1
        return foregroundStartupSeconds >= Self.startupBudgetSeconds
    }
}

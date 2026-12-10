import Foundation
import CoreFoundation

/// Opt-in automotive policy. Does not redefine PXC packets or change motorcycle defaults.
/// Wire evidence: DashCast.Ford App/EasyConnWire.swift (GPL-3.0-or-later),
/// Headlink Messages.kt (Apache-2.0). See docs/automotive-easyconn-r43.md.
struct AutomotiveEasyConnAdapter: Equatable {
    // Reference DashCastAutomation: expose live session state only; never persist
    // a previous connection as current. "transmitting" means a TCP video write,
    // not that the car actually displayed the picture.
    enum ProjectionState: String, CaseIterable { case disconnected, connecting, negotiated, transmitting }
    enum SourceState: String, CaseIterable { case stopped, starting, videoReceived }
    let maxFPS: Int
    let touchEnabled: Bool
    let handshake: Handshake
    let buttonsEnabled: Bool
    let canvas: Canvas
    let relayRequested: Bool
    let sourceFPS: Int?
    let sourceWidth: Int?
    let sourceHeight: Int?
    static let relayKey = "derplay.automotiveEasyConn.relay"
    static let headlinkButtonsKey = "derplay.automotiveEasyConn.headlinkButtons"
    init(maxFPS: Int = 30, touchEnabled: Bool = true, handshake: Handshake = .standard, buttonsEnabled: Bool = false, canvas: Canvas = .hd, relayRequested: Bool = false, sourceFPS: Int? = nil, sourceWidth: Int? = nil, sourceHeight: Int? = nil) {
        self.maxFPS = maxFPS == 60 ? 60 : 30
        self.touchEnabled = touchEnabled
        self.handshake = handshake
        self.buttonsEnabled = buttonsEnabled
        self.canvas = canvas
        self.relayRequested = relayRequested
        self.sourceFPS = sourceFPS
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
    }
    enum ConnectionError: LocalizedError {
        case authenticationRequired
        var errorDescription: String? {
            "车机要求身份认证；Ford 普通明文模式不支持，请手动选择正确的协议配置"
        }
    }
    static let buttonsKey = "derplay.automotiveEasyConn.fordButtons"
    static let handshakeKey = "derplay.automotiveEasyConn.handshake"
    enum Handshake: Int, CaseIterable {
        case standard, fordPlain
        var title: String { self == .standard ? "标准 PXC" : "Ford 普通明文（实验）" }
    }
    // The Ford reference uses an unauthenticated ordinary projection protocol.
    // Selected explicitly or by the approved initial automotive preset; never fall back from a challenged/secure session.
    /// DashCast.Ford InstrumentDiscovery.matches: ordinary service names, including
    /// Bonjour collision suffixes. No requirement for a motorcycle package TXT.
    static func isFordServiceName(_ name: String) -> Bool {
        if name.uppercased().hasPrefix("EC_MIRROR_"), name.count > "EC_MIRROR_".count { return true }
        return name.range(of: "^EasyConn(?: \\([0-9]+\\))?$", options: [.regularExpression, .caseInsensitive]) != nil
    }
    // DashCast.Ford EasyConnWire.observeBusiness/needsBusinessReply: explicitly
    // reject unsupported ordinary requests; never execute extension payloads.
    static func fordAuxiliaryBusinessReply(command: UInt32, payload: Data) -> (command: UInt32, invalid: Bool)? {
        if command == 0x10760 {
            guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                  let n = object["status"] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue.rounded() == n.doubleValue,
                  (0...3).contains(n.doubleValue) else { return (0x80000020, true) }
            return (0x10761, false)
        }
        if command == 0x10600, payload.count < 16 { return (0x80000020, true) }
        guard command & 0x80000001 == 0, command & 0xff000000 != 0x60000000,
              ![UInt32(262160), 196656, 196640, 196672, 66224, 17170464, 17170480, 1610612816, 17367072].contains(command) else { return nil }
        return (0x80000010, false)
    }
    /// Offline Ford invitation format. Only use this parser for the automotive
    /// path; do not fetch any URL or send Wi-Fi credentials in logs.
    struct FordInvitation {
        let ssid: String
        let password: String
        let address: String?
        let channel: UInt8?
        static func privateIPv4(_ value: String) -> Bool {
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  parts.compactMap({ UInt8($0) }).count == 4 else { return false }
            let b = parts.compactMap { UInt8($0) }
            return (b[0] == 10 || b[0] == 172 && (16...31).contains(b[1]) || b[0] == 192 && b[1] == 168) && b[3] != 0 && b[3] != 255
        }
        static func isReferenceURL(_ raw: String) -> Bool {
            guard let u = URLComponents(string: raw) else { return false }
            let host = u.host?.lowercased() ?? "", scheme = u.scheme?.lowercased() ?? ""
            return ["carbitlink", "easyconn"].contains(scheme) || ["http", "https"].contains(scheme) &&
                (host == "carbit.com.cn" || host.hasSuffix(".carbit.com.cn") || host == "carbit.cn" || host.hasSuffix(".carbit.cn") || scheme == "http" && u.path == "/connect" && privateIPv4(host))
        }
        init?(_ raw: String) {
            let bytes = Array(raw.utf8)
            guard bytes.count <= 4096, Self.isReferenceURL(raw), let u = URLComponents(string: raw),
                  u.user == nil, u.password == nil, u.port == nil, u.fragment == nil,
                  let query = u.percentEncodedQuery else { return nil }
            let hex = { (v: UInt8) in (48...57).contains(v) || (65...70).contains(v) || (97...102).contains(v) }
            for i in bytes.indices where bytes[i] == 37 { guard i+2 < bytes.count, hex(bytes[i+1]), hex(bytes[i+2]) else { return nil } }
            var fields: [String: String] = [:]
            for item in query.split(separator: "&", omittingEmptySubsequences: false) {
                let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, let key = String(pair[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                      let value = String(pair[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                      fields[key] == nil else { return nil }
                fields[key] = value
            }
            let action = fields["action"] ?? "", legacy = u.scheme?.lowercased() == "http" && u.path == "/connect" && Self.privateIPv4(u.host ?? "")
            guard action == "wifi" || !legacy && (action.isEmpty || action == "connect" || (Int(action).map { $0 > 0 && $0 & 8 != 0 } ?? false)),
                  let ssid = fields["ssid"], !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ssid.utf8.count <= 32,
                  !ssid.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  let password = fields["pwd"], password.isEmpty || ((8...63).contains(password.utf8.count) && password.utf8.allSatisfy { (32...126).contains($0) }) else { return nil }
            let ip = fields["ip"] ?? ""
            guard ip.isEmpty || Self.privateIPv4(ip) && (!legacy || u.host == ip), fields["channel"] == nil || fields["wifiChannel"] == nil else { return nil }
            if let v = fields["channel"] ?? fields["wifiChannel"] {
                guard !v.isEmpty, v.utf8.allSatisfy({ (48...57).contains($0) }), let ch = UInt8(v), (1...196).contains(ch) else { return nil }
                channel = ch
            } else { channel = nil }
            self.ssid = ssid; self.password = password; address = ip.isEmpty ? nil : ip
        }
    }
    static func fordClientInfo(package: String) -> [String: Any] {
        ["phoneType": "iPhone", "phoneName": "DerPlay", "packageName": package,
         "supportFunction": 0, "token": 0]
    }
    static func isFordOrdinaryCapture(_ payload: Data) -> Bool {
        guard payload.count == 32 else { return false }
        let b = Array(payload)
        func u32(_ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | (UInt32(b[i + $1]) << ($1 * 8)) } }
        return u32(8) == 2 && u32(4) <= 60 && u32(20) <= 100_000_000
            && b[24] & 0xF0 == 0 && b[26] <= 4 && b[27] == 0 && b[28] == 0
    }
    static let touchKey = "derplay.automotiveEasyConn.touchDialect"
    // Keep the v1 preference key and recorded integer format: 0=off, 1/2=on.
    // A missing preference enables touch; no protocol choice survives at runtime.
    static func touchEnabled(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: touchKey) != nil else { return true }
        return (1...2).contains(defaults.integer(forKey: touchKey))
    }
    static func setTouchEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled ? 1 : 0, forKey: touchKey)
    }
    // Existing per-dialect opt-ins are interpreted as one vehicle-key preference.
    static func vehicleButtonsEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: buttonsKey) || defaults.bool(forKey: headlinkButtonsKey)
    }
    static func setVehicleButtonsEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: buttonsKey)
        defaults.set(enabled, forKey: headlinkButtonsKey)
    }
    // These are wire channels, not user modes. A packet's enclosing command
    // identifies its layout; never guess a phase from a payload alone.
    enum TouchChannel { case business, media }
    struct TouchEvent: Equatable {
        enum Phase { case down, move, up }
        let phase: Phase
        let x: Int
        let y: Int
        var slot: Int = 0
    }
    // DashCast.Ford 0x40010 (business) and the common EasyConn 0x0020
    // (media: Headlink, CarAALink, AA-Bridge, OpenCfMoto). The latter shares
    // the first 8 bytes even when the trailing fields carry a timestamp.
    func parseTouch(_ payload: Data, channel: TouchChannel) -> TouchEvent? {
        guard touchEnabled else { return nil }
        switch channel {
        case .business: guard payload.count == 10 else { return nil }
        case .media: guard payload.count >= 8 else { return nil }
        }
        let b = Array(payload.prefix(10))
        func u16(_ i: Int) -> Int { Int(b[i]) | (Int(b[i + 1]) << 8) }
        let slot = u16(6)
        let phase: TouchEvent.Phase
        switch channel {
        case .business:
            guard slot == 0, u16(8) == 0 else { return nil }
            switch u16(0) & 0xff {
            case 0: phase = .down
            case 2: phase = .move
            case 1, 3: phase = .up
            default: return nil
            }
        case .media:
            // For touch types only, bytes after pointerId are not required to
            // be zero (OpenCfMoto timestamps overlap the Headlink key field).
            switch u16(0) {
            case 2: phase = .down
            case 3: phase = .move
            case 1: phase = .up
            default: return nil
            }
        }
        return TouchEvent(phase: phase, x: u16(2), y: u16(4), slot: slot)
    }
    // Media command 0x0020, type 4: HOME/BACK only. Independent of touch.
    func mediaKeyAction(_ payload: Data) -> String? {
        guard buttonsEnabled, payload.count >= 10 else { return nil }
        let b = Array(payload.prefix(10))
        func u16(_ i: Int) -> Int { Int(b[i]) | (Int(b[i + 1]) << 8) }
        guard u16(0) == 4, u16(6) == 0 else { return nil }
        switch u16(8) { case 1042: return "home"; case 1044: return "back"; default: return nil }
    }

    /// Same per-finger state semantics as Headlink TouchTracker, with black-bar rejection.
    /// A rejected finger cannot re-enter until a new DOWN; repeat DOWN does not move it.
    struct TouchTracker {
        private var held: [Int: (Double, Double)] = [:]
        private var rejected = Set<Int>()
        mutating func update(_ event: TouchEvent, point: (Double, Double)?) -> [(Int, Double, Double)]? {
            let slot = event.slot
            guard (0...Int(UInt16.max)).contains(slot) else { return nil }
            switch event.phase {
            case .down:
                guard held.count + rejected.count < 2, held[slot] == nil, !rejected.contains(slot) else { return nil }
                guard let point else { rejected.insert(slot); return nil }
                held[slot] = point
            case .move:
                guard held[slot] != nil else { return nil }
                if let point { held[slot] = point }
                else { held.removeValue(forKey: slot); rejected.insert(slot) }
            case .up:
                rejected.remove(slot)
                guard held.removeValue(forKey: slot) != nil else { return nil }
            }
            return held.keys.sorted().compactMap { key in held[key].map { (key, $0.0, $0.1) } }
        }
        mutating func reset() -> Bool {
            let hadTouches = !held.isEmpty
            held.removeAll(); rejected.removeAll()
            return hadTouches
        }
    }

    // Inverse of CfmotoOutput's centered aspect fit. Black bars are not input targets.
    static func normalizedTouch(x: Int, y: Int, outputWidth: Int, outputHeight: Int,
                                sourceWidth: Int, sourceHeight: Int) -> (Double, Double)? {
        guard min(outputWidth, outputHeight, sourceWidth, sourceHeight) > 0 else { return nil }
        let scale = min(Double(outputWidth) / Double(sourceWidth), Double(outputHeight) / Double(sourceHeight))
        let left = (Double(outputWidth) - Double(sourceWidth) * scale) / 2
        let top = (Double(outputHeight) - Double(sourceHeight) * scale) / 2
        let sx = (Double(x) - left) / scale, sy = (Double(y) - top) / scale
        guard sx >= 0, sy >= 0, sx < Double(sourceWidth), sy < Double(sourceHeight) else { return nil }
        return (min(1, sx / Double(max(1, sourceWidth - 1))), min(1, sy / Double(max(1, sourceHeight - 1))))
    }
    // Only the documented ordinary 32-byte layout carries this field.
    static func peerBitrate(_ payload: Data) -> Int? {
        guard payload.count == 32 else { return nil }
        let b = Array(payload)
        let value = (0..<4).reduce(0) { $0 | (Int(b[20 + $1]) << ($1 * 8)) }
        return (1...100_000_000).contains(value) ? value : nil
    }

    /// Reference: Ford EasyConnWire.observeBusiness, 0x10350. Only expose numeric
    /// fields; never include raw JSON, identifiers or other values in logs.
    static func buttonDiagnostic(_ payload: Data) -> (code: Int32, type: Int32)? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        func integer(_ key: String) -> Int32? {
            guard let n = object[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  n.doubleValue.isFinite, n.doubleValue.rounded() == n.doubleValue,
                  n.doubleValue >= Double(Int32.min), n.doubleValue <= Double(Int32.max) else { return nil }
            return n.int32Value
        }
        guard let code = integer("code"), let type = integer("type") else { return nil }
        return (code, type)
    }

    // Ford EasyConnWire: type=2 is a single click. Only map semantically identical
    // existing CarPlayControl raw values or existing MediaKey play/pause; no invented volume,
    // directional focus, double-click or long-press behavior.
    func buttonAction(code: Int32, type: Int32) -> String? {
        guard handshake == .fordPlain, buttonsEnabled, type == 2 else { return nil }
        switch code {
        case 4160: return "play"
        case 4163: return "pause"
        case 4161: return "next"
        case 4162: return "previous"
        case 4167: return "playPause"
        case 4224: return "back"
        case 4359: return "select"
        case 4353: return "knobPrevious"
        case 4354: return "knobNext"
        case 4144: return "siri"
        default: return nil
        }
    }

    /// Called under the output session lock. A lost inter-frame reference invalidates
    /// queued decode work; recover only at a new keyframe. Re-request it at a bounded
    /// cadence if the first requested keyframe was itself dropped under load.
    struct InputGate {
        struct Admission {
            let accept: Bool
            let requestKeyframe: Bool
            let resetDecoder: Bool
            let generation: Int
        }
        private(set) var generation = 0
        private(set) var waiting = false
        private var lastRequest = -Double.infinity

        mutating func admit(queued: Int, keyframe: Bool, now: TimeInterval) -> Admission {
            if queued >= 6 {
                if !waiting { generation += 1; waiting = true; lastRequest = -.infinity }
            } else if !waiting || keyframe {
                let reset = waiting
                waiting = false
                return Admission(accept: true, requestKeyframe: false, resetDecoder: reset, generation: generation)
            }
            let request = now - lastRequest >= 0.5
            if request { lastRequest = now }
            return Admission(accept: false, requestKeyframe: request, resetDecoder: false, generation: generation)
        }
    }

    /// Conservative closed loop for the automotive encoder only. Observe real socket
    /// write time over full windows; two congested windows decrease, five clean windows
    /// recover. Do not claim receiver-rendered throughput. Never exceed peer/local target.
    struct CongestionPolicy {
        private var start: TimeInterval?
        private var writes = 0
        private var slowWrites = 0
        private var slowWindows = 0
        private var cleanWindows = 0
        mutating func observe(now: TimeInterval, writeSeconds: TimeInterval, fps: Int,
                              current: Int, ceiling: Int) -> Int? {
            guard now.isFinite, writeSeconds.isFinite, writeSeconds >= 0, fps > 0,
                  ceiling >= 1_000_000, current >= 1_000_000, current <= ceiling else { return nil }
            if start == nil { start = now }
            writes += 1
            if writeSeconds > 1 / Double(fps) { slowWrites += 1 }
            guard let start, now - start >= 2 else { return nil }
            defer { self.start = now; writes = 0; slowWrites = 0 }
            guard writes >= 5 else { slowWindows = 0; cleanWindows = 0; return nil }
            if slowWrites * 4 >= writes { slowWindows += 1; cleanWindows = 0 }
            else if slowWrites == 0 { cleanWindows += 1; slowWindows = 0 }
            else { slowWindows = 0; cleanWindows = 0 }
            if slowWindows >= 2 {
                slowWindows = 0
                let target = max(1_000_000, current * 3 / 4)
                return target == current ? nil : target
            }
            if cleanWindows >= 5 {
                cleanWindows = 0
                let target = min(ceiling, current + max(250_000, current / 8))
                return target == current ? nil : target
            }
            return nil
        }
    }

    /// A successful socket write is evidence of transmission, not of decoded/displayed video.
    /// The same private IP may belong to many cars; only explicitly bound Wi-Fi records may be auto-applied.
    struct SentProfile: Codable, Equatable {
        let address: String
        let package: String?
        let handshake: Int
        let canvas: Int
        let maxFPS: Int
        let touchDialect: Int
        let buttonsEnabled: Bool
        let width: Int
        let height: Int
        let fps: Int
        let sentAt: Date
        var relayRequested: Bool? = nil
        var headlinkButtonsEnabled: Bool? = nil
        var testPattern: Bool? = nil
        var invitationPort: UInt16? = nil // optional for existing v1 records
        var isValid: Bool {
            let fields = address.split(separator: ".", omittingEmptySubsequences: false)
            guard fields.count == 4, fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } && UInt8($0) != nil }),
                  let first = UInt8(fields[0]), first != 0, first != 127, first < 224,
                  Handshake(rawValue: handshake) != nil, Canvas(rawValue: canvas) != nil,
                  (0...2).contains(touchDialect), [30, 60].contains(maxFPS),
                  AutomotiveEasyConnAdapter.allowsOutput(width: width, height: height), (1...60).contains(fps), invitationPort != 0 else { return false }
            return true
        }
        var detail: String { "\(width)×\(height) @ \(fps) FPS · \(Handshake(rawValue: handshake)?.title ?? "未知")" + (invitationPort.map { " · TCP \($0)" } ?? "") + (testPattern == true ? " · 测试图案发送" : "") }
        /// Call only after explicit confirmation or an explicitly enabled saved network binding; never on unknown discovery or authentication failure.
        @discardableResult
        func restorePreferences(defaults: UserDefaults = .standard) -> Bool {
            guard isValid else { return false }
            defaults.set(handshake, forKey: AutomotiveEasyConnAdapter.handshakeKey)
            defaults.set(canvas, forKey: AutomotiveEasyConnAdapter.canvasKey)
            if Canvas(rawValue: canvas) == .autoMatch {
                AutomotiveEasyConnAdapter.saveAutoCanvas(width: width, height: height, defaults: defaults)
            }
            defaults.set(maxFPS, forKey: AutomotiveEasyConnAdapter.fpsKey)
            defaults.set(touchDialect, forKey: AutomotiveEasyConnAdapter.touchKey)
            defaults.set(buttonsEnabled, forKey: AutomotiveEasyConnAdapter.buttonsKey)
            defaults.set(relayRequested ?? false, forKey: AutomotiveEasyConnAdapter.relayKey)
            defaults.set(headlinkButtonsEnabled ?? false, forKey: AutomotiveEasyConnAdapter.headlinkButtonsKey)
            if Handshake(rawValue: handshake) == .fordPlain, let invitationPort {
                defaults.set(address, forKey: AutomotiveEasyConnAdapter.savedInvitationAddressKey)
                defaults.set(Int(invitationPort), forKey: AutomotiveEasyConnAdapter.savedInvitationPortKey)
            } else { AutomotiveEasyConnAdapter.clearSavedInvitation(defaults: defaults) }
            return true
        }
        fileprivate var legacySettingsKey: String {
            [address, package ?? "", String(handshake), String(canvas), String(maxFPS), String(touchDialect), String(buttonsEnabled), String(relayRequested ?? false), String(headlinkButtonsEnabled ?? false)].joined(separator: "|") + (testPattern == true ? "|testPattern" : "")
        }
        fileprivate var settingsKey: String {
            legacySettingsKey + "|\(width)x\(height)|\(invitationPort ?? 10930)"
        }
    }
    private static let savedInvitationAddressKey = "derplay.automotiveEasyConn.savedInvitationAddress"
    private static let savedInvitationPortKey = "derplay.automotiveEasyConn.savedInvitationPort"
    static func savedInvitationPort(for address: String, defaults: UserDefaults = .standard) -> UInt16? {
        guard !address.isEmpty, defaults.string(forKey: savedInvitationAddressKey) == address,
              let port = UInt16(exactly: defaults.integer(forKey: savedInvitationPortKey)), port > 0 else { return nil }
        return port
    }
    static func clearSavedInvitation(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: savedInvitationAddressKey)
        defaults.removeObject(forKey: savedInvitationPortKey)
    }
    /// An explicit Wi-Fi binding is a local network hint, not an authenticated car ID.
    /// No automatic discovery or authentication downgrade is inferred from IP/package.
    struct NetworkKey: Codable, Equatable {
        let ssid: String
        let bssid: String
        init?(ssid: String, bssid: String) {
            let parts = bssid.lowercased().split(separator: ":", omittingEmptySubsequences: false)
            guard !ssid.isEmpty, ssid.utf8.count <= 32, parts.count == 6,
                  parts.allSatisfy({ $0.count == 2 && UInt8($0, radix: 16) != nil }),
                  let first = UInt8(parts[0], radix: 16), first & 1 == 0,
                  bssid.lowercased() != "00:00:00:00:00:00", bssid.lowercased() != "02:00:00:00:00:00" else { return nil }
            self.ssid = ssid; self.bssid = parts.joined(separator: ":")
        }
        var isValid: Bool { Self(ssid: ssid, bssid: bssid) == self }
    }
    static let autoStartKey = "derplay.automotiveEasyConn.boundNetworkAutoStart"
    enum SentProfiles {
        private static let key = "derplay.automotiveEasyConn.sentProfiles.v1"
        private static let lock = NSLock()
        private static let bindingsKey = "derplay.automotiveEasyConn.networkBindings.v1"
        // v1 contained only recordKey. Keep the actual bound profile as an
        // independent snapshot so a recent transmission or history eviction does
        // not change an unrelated explicitly bound vehicle.
        private struct Binding: Codable {
            let network: NetworkKey
            let recordKey: String
            let profile: SentProfile?
        }
        private static func readBindings(_ defaults: UserDefaults) -> [Binding] {
            guard let data = defaults.data(forKey: bindingsKey), data.count <= 65_536,
                  let bindings = try? JSONDecoder().decode([Binding].self, from: data) else { return [] }
            let history = read(defaults)
            return Array(bindings.compactMap { binding -> Binding? in
                guard binding.network.isValid else { return nil }
                if let profile = binding.profile, profile.isValid, profile.settingsKey == binding.recordKey { return binding }
                if binding.profile != nil { return nil } // reject inconsistent new records
                let matches = history.filter { $0.settingsKey == binding.recordKey || $0.legacySettingsKey == binding.recordKey }
                guard matches.count == 1, let profile = matches.first else { return nil }
                return Binding(network: binding.network, recordKey: profile.settingsKey, profile: profile)
            }.prefix(24))
        }
        private static func allRecords(_ defaults: UserDefaults) -> [SentProfile] {
            var records = read(defaults)
            for binding in readBindings(defaults) {
                if let profile = binding.profile, !records.contains(where: { $0.settingsKey == profile.settingsKey }) {
                    records.append(profile)
                }
            }
            return records.sorted { $0.sentAt > $1.sentAt }
        }
        private static func writeBindings(_ bindings: [Binding], _ defaults: UserDefaults) {
            if let data = try? JSONEncoder().encode(Array(bindings.prefix(24))) { defaults.set(data, forKey: bindingsKey) }
        }
        @discardableResult
        static func bind(_ network: NetworkKey, to value: SentProfile, defaults: UserDefaults = .standard) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard network.isValid, value.isValid, allRecords(defaults).contains(where: { $0.settingsKey == value.settingsKey }) else { return false }
            writeBindings([Binding(network: network, recordKey: value.settingsKey, profile: value)] + readBindings(defaults).filter { $0.network != network }, defaults)
            return true
        }
        static func match(_ network: NetworkKey, defaults: UserDefaults = .standard) -> SentProfile? {
            lock.lock(); defer { lock.unlock() }
            guard network.isValid, let binding = readBindings(defaults).first(where: { $0.network == network }) else { return nil }
            return binding.profile
        }
        static func bindingCount(_ value: SentProfile, defaults: UserDefaults = .standard) -> Int {
            lock.lock(); defer { lock.unlock() }
            return readBindings(defaults).filter { $0.recordKey == value.settingsKey }.count
        }
        static func unbind(_ value: SentProfile, defaults: UserDefaults = .standard) {
            lock.lock(); defer { lock.unlock() }
            writeBindings(readBindings(defaults).filter { $0.recordKey != value.settingsKey }, defaults)
        }
        static func load(defaults: UserDefaults = .standard) -> [SentProfile] {
            lock.lock(); defer { lock.unlock() }
            return allRecords(defaults)
        }
        private static func read(_ defaults: UserDefaults) -> [SentProfile] {
            guard let data = defaults.data(forKey: key), data.count <= 65_536,
                  let records = try? JSONDecoder().decode([SentProfile].self, from: data) else { return [] }
            return Array(records.filter(\.isValid).sorted { $0.sentAt > $1.sentAt }.prefix(12))
        }
        static func record(_ value: SentProfile, defaults: UserDefaults = .standard) {
            guard value.isValid else { return }
            lock.lock(); defer { lock.unlock() }
            let bindings = readBindings(defaults).map { binding in
                binding.recordKey == value.settingsKey ? Binding(network: binding.network, recordKey: value.settingsKey, profile: value) : binding
            }
            let records = [value] + read(defaults).filter { $0.settingsKey != value.settingsKey }
            if let data = try? JSONEncoder().encode(Array(records.prefix(12))) { defaults.set(data, forKey: key); writeBindings(bindings, defaults) }
        }
        static func remove(_ value: SentProfile, defaults: UserDefaults = .standard) {
            lock.lock(); defer { lock.unlock() }
            let bindings = readBindings(defaults).filter { $0.recordKey != value.settingsKey }
            if let data = try? JSONEncoder().encode(read(defaults).filter { $0.settingsKey != value.settingsKey }) { defaults.set(data, forKey: key); writeBindings(bindings, defaults) }
        }
    }
    func recordTransmission(address: String, package: String?, invitationPort: UInt16? = nil, width: Int, height: Int, fps: Int, testPattern: Bool = false) {
        SentProfiles.record(.init(address: address, package: package.map { String($0.prefix(128)) }, handshake: handshake.rawValue,
            canvas: canvas.rawValue, maxFPS: maxFPS, touchDialect: touchEnabled ? 1 : 0, buttonsEnabled: buttonsEnabled,
            width: width, height: height, fps: fps, sentAt: Date(), relayRequested: relayRequested, headlinkButtonsEnabled: buttonsEnabled, testPattern: testPattern ? true : nil, invitationPort: invitationPort))
        if canvas == .autoMatch { Self.saveAutoCanvas(width: width, height: height) }
    }

    static let title = "汽车亿连 PXC"
    static let detail = "无线 PXC 实验 · H.264 · 超宽屏协商 · 最高 30/60 FPS"
    static let instructions = "停车测试：打开汽车车机的无线亿连，退出官方手机投屏，手动加入车机 Wi-Fi，或手动开启 iPhone 个人热点并让车机加入。搜索车机或填写 IP，再启动 CarPlay。可选择“使用 Ford 参考配置”，按 Ford 实测流程设置普通连接、自动匹配画布（首次默认 2016×756）、触控及兼容转码；也可保留原标准 PXC。先独立发送测试图案验证通道，无需启动 CarPlay；然后停止测试图案并启动 CarPlay。实际发送尺寸按车机协商。声音走手机或车机蓝牙。连接协议可手动选择标准 PXC 或 Ford 普通明文（仅兼容无认证的车机，不自动降级）。中控触控默认开启，自动接收车机单指或多指报文（CarPlay 当前最多两个有效触点）；扫码后可请求系统加入 Wi-Fi（需签名能力）；可在发送记录中绑定当前车机 Wi-Fi，选择仅已绑定网络的前台自动启动；USB 与车机主动唤醒尚未接通。车机按键可统一开启，已知按键直接转发现有控制；直传仅在源尺寸、帧率、Baseline 编码兼容时尝试，失败回兼容转码。失败请导出日志。"
    static let canvasKey = "derplay.automotiveEasyConn.canvas"
    static let fpsKey = "derplay.automotiveEasyConn.maxFPS"
    private static let negotiatedWidthKey = "derplay.automotiveEasyConn.negotiatedWidth"
    private static let negotiatedHeightKey = "derplay.automotiveEasyConn.negotiatedHeight"

    // Ford's auto-match behavior, respecting the existing CarPlay source validator.
    // Only actual negotiated dimensions (or an explicitly restored record) are stored.
    static func fittedSourceCanvas(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard allowsOutput(width: width, height: height) else { return nil }
        let scale = min(1.0, 3840.0 / Double(max(width, height)), sqrt(Double(3840 * 2160) / Double(width * height)))
        let w = Int(Double(width) * scale) & ~1
        let h = Int(Double(height) * scale) & ~1
        guard min(w, h) >= 320 else { return nil }
        return (w, h)
    }
    static func saveAutoCanvas(width: Int, height: Int, defaults: UserDefaults = .standard) {
        guard fittedSourceCanvas(width: width, height: height) != nil else { resetAutoCanvas(defaults: defaults); return }
        defaults.set(width, forKey: negotiatedWidthKey); defaults.set(height, forKey: negotiatedHeightKey)
    }
    static func resetAutoCanvas(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: negotiatedWidthKey); defaults.removeObject(forKey: negotiatedHeightKey)
    }
    static func resolvedCanvas(_ canvas: Canvas, defaults: UserDefaults = .standard) -> (width: Int, height: Int) {
        guard canvas == .autoMatch else { return canvas.dimensions }
        return fittedSourceCanvas(width: defaults.integer(forKey: negotiatedWidthKey), height: defaults.integer(forKey: negotiatedHeightKey)) ?? canvas.dimensions
    }
    /// The single automotive entry explicitly defaults to the Ford reference on first use.
    /// Never replace a stored protocol or any individually configured preference.
    static func applyFordDefaultsIfUnconfigured(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: handshakeKey) == nil else { return }
        // If an earlier build already configured automotive parameters, preserve its
        // original implicit standard-PXC protocol instead of silently changing it.
        let existing = [canvasKey, fpsKey, touchKey, buttonsKey, headlinkButtonsKey, relayKey]
        guard existing.allSatisfy({ defaults.object(forKey: $0) == nil }) else {
            defaults.set(Handshake.standard.rawValue, forKey: handshakeKey)
            return
        }
        applyFordReferencePreset(defaults: defaults)
    }
    /// Explicit reference preset: never automatically switch from authenticated PXC.
    static func applyFordReferencePreset(defaults: UserDefaults = .standard) {
        clearSavedInvitation(defaults: defaults)
        defaults.set(Handshake.fordPlain.rawValue, forKey: handshakeKey)
        defaults.set(Canvas.autoMatch.rawValue, forKey: canvasKey)
        resetAutoCanvas(defaults: defaults)
        defaults.set(30, forKey: fpsKey)
        setTouchEnabled(true, defaults: defaults)
        setVehicleButtonsEnabled(false, defaults: defaults)
        defaults.set(false, forKey: relayKey)
    }

    enum Canvas: Int, CaseIterable {
        case hd = 0, halfWide, wide, fullHD, compact, tall, wide1600, ultraWideSource, autoMatch, wvga, instrumentWide
        var dimensions: (width: Int, height: Int) {
            switch self {
            case .hd: return (1280, 720)
            case .halfWide: return (2016, 756)
            case .wide: return (1920, 720)
            case .fullHD: return (1920, 1080)
            case .compact: return (1024, 600)
            case .tall: return (720, 1280)
            case .wide1600: return (1600, 720)
            // Existing CarPlay source validator limits each edge to 3840; output may be wider.
            case .ultraWideSource: return (3584, 672)
            case .autoMatch: return (2016, 756)
            case .wvga: return (800, 480)
            case .instrumentWide: return (800, 384)
            }
        }
        var title: String { self == .autoMatch ? "自动匹配车机（默认 2016×756）" : "\(dimensions.width)×\(dimensions.height)" }
    }

    /// Separate single-edge and total-pixel budget. Validate aligned dimensions as well.
    /// Preserve the old PXC minimum and even-width / even-height convention.
    static func allowsOutput(width: Int, height: Int) -> Bool {
        guard (240...4096).contains(width), (240...4096).contains(height) else { return false }
        return (width & ~1) * (height + height % 2) <= 3840 * 2160
    }

    func mediaPolicy(width: Int, height: Int, peerFPS: Int, peerBitrate: Int? = nil) -> (fps: Int, bitrate: Int) {
        let fps = min(maxFPS, max(1, peerFPS))
        guard Self.allowsOutput(width: width, height: height) else { return (fps, 1_000_000) }
        if let peerBitrate, (1...100_000_000).contains(peerBitrate) {
            return (fps, max(1_000_000, min(10_000_000, peerBitrate)))
        }
        // Local bitrate target: 4 Mbps on small screens, ~8 Mbps for 2016×756 @30,
        // capped at 10 Mbps; no assumption about undocumented wire bitrate fields.
        let pixels = Double(width * height)
        let base = min(10_000_000.0, max(4_000_000.0, pixels * 8_000_000 / (2016 * 756)))
        return (fps, Int(min(10_000_000.0, max(1_000_000.0, base * Double(fps) / 30))))
    }
}

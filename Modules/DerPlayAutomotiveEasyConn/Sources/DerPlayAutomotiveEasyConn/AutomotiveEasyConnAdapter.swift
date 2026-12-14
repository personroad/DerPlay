import Foundation
import CoreFoundation

/// Compatibility preferences and retired wire helpers for older EasyConn installations.
/// The active generic PXC session, discovery, media and touch path is OpenCfMotoPxcBridge.
/// Historical wire evidence is retained in docs/automotive-easyconn-r43.md.
public struct AutomotiveEasyConnAdapter: Equatable {
    // Reference DashCastAutomation: expose live session state only; never persist
    // a previous connection as current. "transmitting" means a TCP video write,
    // not that the car actually displayed the picture.
    public enum ProjectionState: String, CaseIterable { case disconnected, connecting, negotiated, transmitting }
    public enum SourceState: String, CaseIterable { case stopped, starting, videoReceived }
    public let maxFPS: Int
    public let handshake: Handshake
    public let canvas: Canvas
    public let relayRequested: Bool
    public let sourceFPS: Int?
    public let sourceWidth: Int?
    public let sourceHeight: Int?
    public static let relayKey = "derplay.automotiveEasyConn.relay"
    public static let headlinkButtonsKey = "derplay.automotiveEasyConn.headlinkButtons"
    public init(maxFPS: Int = 30, handshake: Handshake = .standard, canvas: Canvas = .hd, relayRequested: Bool = false, sourceFPS: Int? = nil, sourceWidth: Int? = nil, sourceHeight: Int? = nil) {
        self.maxFPS = maxFPS == 60 ? 60 : 30
        self.handshake = handshake
        self.canvas = canvas
        self.relayRequested = relayRequested
        self.sourceFPS = sourceFPS
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
    }
    public enum ConnectionError: LocalizedError {
        case authenticationRequired
        public var errorDescription: String? {
            "车机要求身份认证；旧版兼容握手不支持认证挑战。"
        }
    }
    public static let buttonsKey = "derplay.automotiveEasyConn.fordButtons"
    public static let handshakeKey = "derplay.automotiveEasyConn.handshake"
    /// Retained only to read older saved records; the active UI exposes one OpenCfMoto PXC path.
    public enum Handshake: Int, CaseIterable {
        case standard, fordPlain
        public var title: String { self == .standard ? "标准 PXC" : "旧版普通握手（兼容）" }
    }
    // The Ford reference uses an unauthenticated ordinary projection protocol.
    // Selected explicitly or by the approved initial automotive preset; never fall back from a challenged/secure session.
    /// DashCast.Ford InstrumentDiscovery.matches: ordinary service names, including
    /// Bonjour collision suffixes. No requirement for a motorcycle package TXT.
    public static func isFordServiceName(_ name: String) -> Bool {
        if name.uppercased().hasPrefix("EC_MIRROR_"), name.count > "EC_MIRROR_".count { return true }
        return name.range(of: "^EasyConn(?: \\([0-9]+\\))?$", options: [.regularExpression, .caseInsensitive]) != nil
    }
    // DashCast.Ford EasyConnWire.observeBusiness/needsBusinessReply: explicitly
    // reject unsupported ordinary requests; never execute extension payloads.
    public static func fordAuxiliaryBusinessReply(command: UInt32, payload: Data) -> (command: UInt32, invalid: Bool)? {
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
    public static func fordClientInfo(package: String) -> [String: Any] {
        ["phoneType": "iPhone", "phoneName": "DerPlay", "packageName": package,
         "supportFunction": 0, "token": 0]
    }
    public static func isFordOrdinaryCapture(_ payload: Data) -> Bool {
        guard payload.count == 32 else { return false }
        let b = Array(payload)
        func u32(_ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | (UInt32(b[i + $1]) << ($1 * 8)) } }
        return u32(8) == 2 && u32(4) <= 60 && u32(20) <= 100_000_000
            && b[24] & 0xF0 == 0 && b[26] <= 4 && b[27] == 0 && b[28] == 0
    }
    public static let touchKey = "derplay.automotiveEasyConn.touchDialect"
    // Retired preference keys: only used to detect a pre-existing configuration
    // and remove it. Input is a protocol capability, not a user opt-in.
    public static func clearRetiredInputPreferences(defaults: UserDefaults = .standard) {
        for key in [touchKey, buttonsKey, headlinkButtonsKey] { defaults.removeObject(forKey: key) }
    }
    // These are wire channels, not user modes. A packet's enclosing command
    // identifies its layout; never guess a phase from a payload alone.
    public enum TouchChannel { case business, media }
    public struct TouchEvent: Equatable {
        public enum Phase { case down, move, up }
        public let phase: Phase
        public let x: Int
        public let y: Int
        public var slot: Int = 0
    }
    // DashCast.Ford 0x40010 (business) and the common EasyConn 0x0020
    // (media: Headlink, CarAALink, AA-Bridge, OpenCfMoto). The latter shares
    // the first 8 bytes even when the trailing fields carry a timestamp.
    public func parseTouch(_ payload: Data, channel: TouchChannel) -> TouchEvent? {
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
            guard u16(8) == 0 else { return nil }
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
    public func mediaKeyAction(_ payload: Data) -> String? {
        guard payload.count >= 10 else { return nil }
        let b = Array(payload.prefix(10))
        func u16(_ i: Int) -> Int { Int(b[i]) | (Int(b[i + 1]) << 8) }
        guard u16(0) == 4, u16(6) == 0 else { return nil }
        switch u16(8) { case 1042: return "home"; case 1044: return "back"; default: return nil }
    }

    /// Same per-finger state semantics as Headlink TouchTracker, with black-bar rejection.
    /// A rejected finger cannot re-enter until a new DOWN; repeat DOWN does not move it.
    public struct TouchTracker {
        public init() {}
        private var held: [Int: (Double, Double)] = [:]
        private var rejected = Set<Int>()
        public mutating func update(_ event: TouchEvent, point: (Double, Double)?) -> [(Int, Double, Double)]? {
            let slot = event.slot
            guard (0...Int(UInt16.max)).contains(slot) else { return nil }
            switch event.phase {
            case .down:
                guard held[slot] == nil, !rejected.contains(slot) else { return nil }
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
        public mutating func reset() -> Bool {
            let hadTouches = !held.isEmpty
            held.removeAll(); rejected.removeAll()
            return hadTouches
        }
    }

    // Inverse of CfmotoOutput's centered aspect fit. Black bars are not input targets.
    public static func normalizedTouch(x: Int, y: Int, outputWidth: Int, outputHeight: Int,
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
    public static func peerBitrate(_ payload: Data) -> Int? {
        guard payload.count == 32 else { return nil }
        let b = Array(payload)
        let value = (0..<4).reduce(0) { $0 | (Int(b[20 + $1]) << ($1 * 8)) }
        return (1...100_000_000).contains(value) ? value : nil
    }

    /// Reference: Ford EasyConnWire.observeBusiness, 0x10350. Only expose numeric
    /// fields; never include raw JSON, identifiers or other values in logs.
    public static func buttonDiagnostic(_ payload: Data) -> (code: Int32, type: Int32)? {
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
    public func buttonAction(code: Int32, type: Int32) -> String? {
        guard handshake == .fordPlain, type == 2 else { return nil }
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
    public struct InputGate {
        public init() {}
        public struct Admission {
            public let accept: Bool
            public let requestKeyframe: Bool
            public let resetDecoder: Bool
            public let generation: Int
        }
        public private(set) var generation = 0
        public private(set) var waiting = false
        private var lastRequest = -Double.infinity

        public mutating func admit(queued: Int, keyframe: Bool, now: TimeInterval) -> Admission {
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
    public struct CongestionPolicy {
        public init() {}
        private var start: TimeInterval?
        private var writes = 0
        private var slowWrites = 0
        private var slowWindows = 0
        private var cleanWindows = 0
        public mutating func observe(now: TimeInterval, writeSeconds: TimeInterval, fps: Int,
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
    public struct SentProfile: Codable, Equatable {
        public let address: String
        public let package: String?
        public let handshake: Int
        public let canvas: Int
        public let maxFPS: Int
        // Kept solely for decoding and identifying legacy v1 vehicle records.
        public let touchDialect: Int
        public let buttonsEnabled: Bool
        public let width: Int
        public let height: Int
        public let fps: Int
        public let sentAt: Date
        public var relayRequested: Bool? = nil
        public var headlinkButtonsEnabled: Bool? = nil
        public var testPattern: Bool? = nil
        public var invitationPort: UInt16? = nil // optional for existing v1 records
        public var isValid: Bool {
            let fields = address.split(separator: ".", omittingEmptySubsequences: false)
            guard fields.count == 4, fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } && UInt8($0) != nil }),
                  let first = UInt8(fields[0]), first != 0, first != 127, first < 224,
                  Handshake(rawValue: handshake) != nil, Canvas(rawValue: canvas) != nil,
                  (0...2).contains(touchDialect), [30, 60].contains(maxFPS),
                  AutomotiveEasyConnAdapter.allowsOutput(width: width, height: height), (1...60).contains(fps), invitationPort != 0 else { return false }
            return true
        }
        public var detail: String { "\(width)×\(height) @ \(fps) FPS · \(Handshake(rawValue: handshake)?.title ?? "未知")" + (invitationPort.map { " · TCP \($0)" } ?? "") + (testPattern == true ? " · 测试图案发送" : "") }
        /// Call only after explicit confirmation or an explicitly enabled saved network binding; never on unknown discovery or authentication failure.
        @discardableResult
        public func restorePreferences(defaults: UserDefaults = .standard) -> Bool {
            guard isValid else { return false }
            defaults.set(handshake, forKey: AutomotiveEasyConnAdapter.handshakeKey)
            defaults.set(canvas, forKey: AutomotiveEasyConnAdapter.canvasKey)
            if Canvas(rawValue: canvas) == .autoMatch {
                AutomotiveEasyConnAdapter.saveAutoCanvas(width: width, height: height, defaults: defaults)
            }
            defaults.set(maxFPS, forKey: AutomotiveEasyConnAdapter.fpsKey)
            AutomotiveEasyConnAdapter.clearRetiredInputPreferences(defaults: defaults)
            defaults.set(relayRequested ?? false, forKey: AutomotiveEasyConnAdapter.relayKey)
            if Handshake(rawValue: handshake) == .fordPlain, let invitationPort {
                defaults.set(address, forKey: AutomotiveEasyConnAdapter.savedInvitationAddressKey)
                defaults.set(Int(invitationPort), forKey: AutomotiveEasyConnAdapter.savedInvitationPortKey)
            } else { AutomotiveEasyConnAdapter.clearSavedInvitation(defaults: defaults) }
            return true
        }
        fileprivate var legacySettingsKey: String {
            [address, package ?? "", String(handshake), String(canvas), String(maxFPS), String(touchDialect), String(buttonsEnabled), String(relayRequested ?? false), String(headlinkButtonsEnabled ?? false)].joined(separator: "|") + (testPattern == true ? "|testPattern" : "")
        }
        fileprivate var previousSettingsKey: String {
            legacySettingsKey + "|\(width)x\(height)|\(invitationPort ?? 10930)"
        }
        fileprivate var settingsKey: String {
            [address, package ?? "", String(handshake), String(canvas), String(maxFPS), String(relayRequested ?? false), testPattern == true ? "testPattern" : "live", "\(width)x\(height)", String(invitationPort ?? 10930)].joined(separator: "|")
        }
    }
    private static let savedInvitationAddressKey = "derplay.automotiveEasyConn.savedInvitationAddress"
    private static let savedInvitationPortKey = "derplay.automotiveEasyConn.savedInvitationPort"
    public static func savedInvitationPort(for address: String, defaults: UserDefaults = .standard) -> UInt16? {
        guard !address.isEmpty, defaults.string(forKey: savedInvitationAddressKey) == address,
              let port = UInt16(exactly: defaults.integer(forKey: savedInvitationPortKey)), port > 0 else { return nil }
        return port
    }
    public static func clearSavedInvitation(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: savedInvitationAddressKey)
        defaults.removeObject(forKey: savedInvitationPortKey)
    }
    /// An explicit Wi-Fi binding is a local network hint, not an authenticated car ID.
    /// No automatic discovery or authentication downgrade is inferred from IP/package.
    public struct NetworkKey: Codable, Equatable {
        public let ssid: String
        public let bssid: String
        public init?(ssid: String, bssid: String) {
            let parts = bssid.lowercased().split(separator: ":", omittingEmptySubsequences: false)
            guard !ssid.isEmpty, ssid.utf8.count <= 32, parts.count == 6,
                  parts.allSatisfy({ $0.count == 2 && UInt8($0, radix: 16) != nil }),
                  let first = UInt8(parts[0], radix: 16), first & 1 == 0,
                  bssid.lowercased() != "00:00:00:00:00:00", bssid.lowercased() != "02:00:00:00:00:00" else { return nil }
            self.ssid = ssid; self.bssid = parts.joined(separator: ":")
        }
        public var isValid: Bool { Self(ssid: ssid, bssid: bssid) == self }
    }
    public static let autoStartKey = "derplay.automotiveEasyConn.boundNetworkAutoStart"
    public enum SentProfiles {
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
                if let profile = binding.profile, profile.isValid,
                   [profile.settingsKey, profile.previousSettingsKey, profile.legacySettingsKey].contains(binding.recordKey) {
                    return Binding(network: binding.network, recordKey: profile.settingsKey, profile: profile)
                }
                if binding.profile != nil { return nil } // reject inconsistent new records
                let exact = history.filter { $0.previousSettingsKey == binding.recordKey || $0.legacySettingsKey == binding.recordKey }
                let matches = exact.isEmpty ? history.filter { $0.settingsKey == binding.recordKey } : exact
                guard matches.count == 1, let profile = matches.first else { return nil }
                return Binding(network: binding.network, recordKey: profile.settingsKey, profile: profile)
            }.prefix(24))
        }
        private static func allRecords(_ defaults: UserDefaults) -> [SentProfile] {
            var seen = Set<String>()
            var records = read(defaults).filter { seen.insert($0.settingsKey).inserted }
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
        public static func bind(_ network: NetworkKey, to value: SentProfile, defaults: UserDefaults = .standard) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard network.isValid, value.isValid, allRecords(defaults).contains(where: { $0.settingsKey == value.settingsKey }) else { return false }
            writeBindings([Binding(network: network, recordKey: value.settingsKey, profile: value)] + readBindings(defaults).filter { $0.network != network }, defaults)
            return true
        }
        public static func match(_ network: NetworkKey, defaults: UserDefaults = .standard) -> SentProfile? {
            lock.lock(); defer { lock.unlock() }
            guard network.isValid, let binding = readBindings(defaults).first(where: { $0.network == network }) else { return nil }
            return binding.profile
        }
        public static func bindingCount(_ value: SentProfile, defaults: UserDefaults = .standard) -> Int {
            lock.lock(); defer { lock.unlock() }
            return readBindings(defaults).filter { $0.recordKey == value.settingsKey }.count
        }
        public static func unbind(_ value: SentProfile, defaults: UserDefaults = .standard) {
            lock.lock(); defer { lock.unlock() }
            writeBindings(readBindings(defaults).filter { $0.recordKey != value.settingsKey }, defaults)
        }
        public static func load(defaults: UserDefaults = .standard) -> [SentProfile] {
            lock.lock(); defer { lock.unlock() }
            return allRecords(defaults)
        }
        private static func read(_ defaults: UserDefaults) -> [SentProfile] {
            guard let data = defaults.data(forKey: key), data.count <= 65_536,
                  let records = try? JSONDecoder().decode([SentProfile].self, from: data) else { return [] }
            return Array(records.filter(\.isValid).sorted { $0.sentAt > $1.sentAt }.prefix(12))
        }
        public static func record(_ value: SentProfile, defaults: UserDefaults = .standard) {
            guard value.isValid else { return }
            lock.lock(); defer { lock.unlock() }
            let bindings = readBindings(defaults).map { binding in
                binding.recordKey == value.settingsKey ? Binding(network: binding.network, recordKey: value.settingsKey, profile: value) : binding
            }
            let records = [value] + read(defaults).filter { $0.settingsKey != value.settingsKey }
            if let data = try? JSONEncoder().encode(Array(records.prefix(12))) { defaults.set(data, forKey: key); writeBindings(bindings, defaults) }
        }
        public static func remove(_ value: SentProfile, defaults: UserDefaults = .standard) {
            lock.lock(); defer { lock.unlock() }
            let bindings = readBindings(defaults).filter { $0.recordKey != value.settingsKey }
            if let data = try? JSONEncoder().encode(read(defaults).filter { $0.settingsKey != value.settingsKey }) { defaults.set(data, forKey: key); writeBindings(bindings, defaults) }
        }
    }
    public func recordTransmission(address: String, package: String?, invitationPort: UInt16? = nil, width: Int, height: Int, fps: Int, testPattern: Bool = false) {
        SentProfiles.record(.init(address: address, package: package.map { String($0.prefix(128)) }, handshake: handshake.rawValue,
            canvas: canvas.rawValue, maxFPS: maxFPS, touchDialect: 1, buttonsEnabled: true,
            width: width, height: height, fps: fps, sentAt: Date(), relayRequested: relayRequested, headlinkButtonsEnabled: true, testPattern: testPattern ? true : nil, invitationPort: invitationPort))
        if canvas == .autoMatch { Self.saveAutoCanvas(width: width, height: height) }
    }

    public static let title = "亿连"
    public static let detail = "EasyConn / PXC · OpenCfMoto 连接引擎 · H.264 · 自动设备发现"
    public static let instructions = "停车测试：打开车机无线亿连并退出官方手机投屏，加入车机 Wi-Fi，或让车机加入 iPhone 个人热点。仪表 IP 留空时自动发现；也可填写已确认的设备 IP。启动后由 OpenCfMoto 完成 Bonjour 发现、网关探测、同网段备用端口扫描、PXC 握手和设备配置识别。先可独立发送测试图案验证连接，无需启动 CarPlay；也可直接启动 CarPlay。视频优先使用兼容的 H.264 原码流，尺寸、编码或码率不兼容时自动回退转码。声音走 iPhone 或蓝牙；车机触控由 OpenCfMoto 解析后转入 CarPlay HID，实际能力取决于车机上报。未知设备不会自动降级到无认证握手。"
    public static let canvasKey = "derplay.automotiveEasyConn.canvas"
    public static let fpsKey = "derplay.automotiveEasyConn.maxFPS"
    private static let negotiatedWidthKey = "derplay.automotiveEasyConn.negotiatedWidth"
    private static let negotiatedHeightKey = "derplay.automotiveEasyConn.negotiatedHeight"

    // Auto-match the CarPlay source canvas to the previously negotiated EasyConn canvas.
    // Only actual negotiated dimensions (or an explicitly restored record) are stored.
    public static func fittedSourceCanvas(width: Int, height: Int) -> (width: Int, height: Int)? {
        guard allowsOutput(width: width, height: height) else { return nil }
        let scale = min(1.0, 3840.0 / Double(max(width, height)), sqrt(Double(3840 * 2160) / Double(width * height)))
        let w = Int(Double(width) * scale) & ~1
        let h = Int(Double(height) * scale) & ~1
        guard min(w, h) >= 320 else { return nil }
        return (w, h)
    }
    public static func saveAutoCanvas(width: Int, height: Int, defaults: UserDefaults = .standard) {
        guard fittedSourceCanvas(width: width, height: height) != nil else { resetAutoCanvas(defaults: defaults); return }
        defaults.set(width, forKey: negotiatedWidthKey); defaults.set(height, forKey: negotiatedHeightKey)
    }
    public static func resetAutoCanvas(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: negotiatedWidthKey); defaults.removeObject(forKey: negotiatedHeightKey)
    }
    public static func resolvedCanvas(_ canvas: Canvas, defaults: UserDefaults = .standard) -> (width: Int, height: Int) {
        guard canvas == .autoMatch else { return canvas.dimensions }
        return fittedSourceCanvas(width: defaults.integer(forKey: negotiatedWidthKey), height: defaults.integer(forKey: negotiatedHeightKey)) ?? canvas.dimensions
    }
    public enum Canvas: Int, CaseIterable {
        case hd = 0, halfWide, wide, fullHD, compact, tall, wide1600, ultraWideSource, autoMatch, wvga, instrumentWide
        public var dimensions: (width: Int, height: Int) {
            let requested: (Int, Int)
            switch self {
            case .hd: requested = (1280, 720)
            case .halfWide: requested = (2016, 756)
            case .wide: requested = (1920, 720)
            case .fullHD: requested = (1920, 1080)
            case .compact: requested = (1024, 600)
            case .tall: requested = (720, 1280)
            case .wide1600: requested = (1600, 720)
            // Existing CarPlay source validator limits each edge to 3840; output may be wider.
            case .ultraWideSource: requested = (3584, 672)
            case .autoMatch: requested = (2016, 756)
            case .wvga: requested = (800, 480)
            case .instrumentWide: requested = (800, 384)
            }
            // OpenCfMoto PXC rounds REQ_CONFIG_CAPTURE down to 16-pixel boundaries.
            // Request the same CarPlay source raster so compatible Baseline streams can pass through.
            return (requested.0 & ~15, requested.1 & ~15)
        }
        public var title: String { self == .autoMatch ? "自动匹配车机（默认 2016×752，PXC 对齐）" : "\(dimensions.width)×\(dimensions.height)" }
    }

    /// Separate single-edge and total-pixel budget. Validate aligned dimensions as well.
    /// Preserve the old PXC minimum and even-width / even-height convention.
    public static func allowsOutput(width: Int, height: Int) -> Bool {
        guard (240...4096).contains(width), (240...4096).contains(height) else { return false }
        return (width & ~1) * (height + height % 2) <= 3840 * 2160
    }

    public func mediaPolicy(width: Int, height: Int, peerFPS: Int, peerBitrate: Int? = nil) -> (fps: Int, bitrate: Int) {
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

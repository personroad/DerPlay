import Foundation

@main struct AutomotiveProfilesSmoke {
    static func main() {
        typealias A = AutomotiveEasyConnAdapter
        let suite = "derplay.automotive.profile.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func record(_ address: String = "192.168.43.1", handshake: A.Handshake = .standard, date: Double = 100) -> A.SentProfile {
            .init(address: address, package: "example", handshake: handshake.rawValue, canvas: A.Canvas.halfWide.rawValue,
                  maxFPS: 60, touchDialect: 1, buttonsEnabled: true,
                  width: 2016, height: 756, fps: 30, sentAt: Date(timeIntervalSince1970: date))
        }
        print("PASS: single EasyConn entry no longer selects a separate handshake mode")
        precondition(A.SentProfiles.load(defaults: defaults).isEmpty)
        // Retired per-device touch/button switches are cleared without changing the active PXC engine.
        defaults.set(0, forKey: A.touchKey)
        defaults.set(false, forKey: A.buttonsKey)
        defaults.set(false, forKey: A.headlinkButtonsKey)
        A.clearRetiredInputPreferences(defaults: defaults)
        for key in [A.touchKey, A.buttonsKey, A.headlinkButtonsKey] { precondition(defaults.object(forKey: key) == nil) }
        let legacy = A.SentProfile(address: "192.168.43.2", package: nil, handshake: A.Handshake.standard.rawValue,
            canvas: A.Canvas.hd.rawValue, maxFPS: 30, touchDialect: 0, buttonsEnabled: false,
            width: 1280, height: 720, fps: 30, sentAt: Date(), headlinkButtonsEnabled: false)
        A.SentProfiles.record(legacy, defaults: defaults)
        let legacyNetwork = A.NetworkKey(ssid: "Legacy", bssid: "12:34:56:78:9A:04")!
        precondition(A.SentProfiles.bind(legacyNetwork, to: legacy, defaults: defaults))
        precondition(A.SentProfiles.match(legacyNetwork, defaults: defaults) == legacy)
        precondition(legacy.restorePreferences(defaults: defaults))
        for key in [A.touchKey, A.buttonsKey, A.headlinkButtonsKey] { precondition(defaults.object(forKey: key) == nil) }
        let renewed = A.SentProfile(address: legacy.address, package: nil, handshake: A.Handshake.standard.rawValue,
            canvas: A.Canvas.hd.rawValue, maxFPS: 30, touchDialect: 1, buttonsEnabled: true,
            width: 1280, height: 720, fps: 30, sentAt: Date(), headlinkButtonsEnabled: true)
        A.SentProfiles.record(renewed, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [renewed])
        precondition(A.SentProfiles.match(legacyNetwork, defaults: defaults) == renewed)
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.standard.rawValue)
        defaults.removePersistentDomain(forName: suite)
        print("PASS: legacy saved-profile and SSID/BSSID binding migration")
        let first = record(); A.SentProfiles.record(first, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [first])
        // Mere recording never changes active connection settings.
        precondition(defaults.object(forKey: A.handshakeKey) == nil)
        let replacement = record(date: 200); A.SentProfiles.record(replacement, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [replacement])
        let standard = record("192.168.43.3", handshake: .standard, date: 300); A.SentProfiles.record(standard, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [standard, replacement])
        let car1 = A.NetworkKey(ssid: "Same name", bssid: "12:34:56:78:9A:01")!
        let car2 = A.NetworkKey(ssid: "Same name", bssid: "12:34:56:78:9A:02")!
        let unknown = A.NetworkKey(ssid: "Same name", bssid: "12:34:56:78:9A:03")!
        precondition(A.SentProfiles.match(car1, defaults: defaults) == nil)
        precondition(A.NetworkKey(ssid: "Same name", bssid: "02:00:00:00:00:00") == nil)
        precondition(A.NetworkKey(ssid: "Same name", bssid: "ff:ff:ff:ff:ff:ff") == nil)
        precondition(A.SentProfiles.bind(car1, to: replacement, defaults: defaults))
        precondition(A.SentProfiles.bind(car2, to: standard, defaults: defaults))
        precondition(A.SentProfiles.match(car1, defaults: defaults) == replacement)
        precondition(A.SentProfiles.match(car2, defaults: defaults) == standard)
        precondition(A.SentProfiles.match(unknown, defaults: defaults) == nil)
        precondition(A.SentProfiles.bindingCount(replacement, defaults: defaults) == 1)
        let updated = record(date: 350); A.SentProfiles.record(updated, defaults: defaults)
        precondition(A.SentProfiles.match(car1, defaults: defaults) == updated)
        A.SentProfiles.unbind(standard, defaults: defaults)
        precondition(A.SentProfiles.match(car2, defaults: defaults) == nil)
        precondition(replacement.restorePreferences(defaults: defaults))
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.standard.rawValue)
        precondition(defaults.integer(forKey: A.canvasKey) == A.Canvas.halfWide.rawValue)
        precondition(defaults.integer(forKey: A.fpsKey) == 60 && defaults.object(forKey: A.buttonsKey) == nil)
        let invalid = record("127.0.0.1")
        precondition(!invalid.restorePreferences(defaults: defaults)); A.SentProfiles.record(invalid, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults).count == 2)
        A.SentProfiles.remove(replacement, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [standard])
        precondition(A.SentProfiles.match(car1, defaults: defaults) == nil)
        for i in 1...15 { A.SentProfiles.record(record("192.168.43.\(i+10)", date: Double(i+400)), defaults: defaults) }
        let loaded = A.SentProfiles.load(defaults: defaults)
        precondition(loaded.count == 12 && loaded.first?.address == "192.168.43.25")
        defaults.set(Data([255]), forKey: "derplay.automotiveEasyConn.sentProfiles.v1")
        precondition(A.SentProfiles.load(defaults: defaults).isEmpty)
        defaults.removePersistentDomain(forName: suite)
        let a = record()
        let b = A.SentProfile(address: a.address, package: a.package, handshake: a.handshake, canvas: a.canvas,
            maxFPS: a.maxFPS, touchDialect: a.touchDialect, buttonsEnabled: a.buttonsEnabled,
            width: 4032, height: 756, fps: 30, sentAt: Date(timeIntervalSince1970: 200))
        A.SentProfiles.record(a, defaults: defaults)
        precondition(A.SentProfiles.bind(car1, to: a, defaults: defaults))
        A.SentProfiles.record(b, defaults: defaults)
        precondition(A.SentProfiles.bind(car2, to: b, defaults: defaults))
        precondition(A.SentProfiles.match(car1, defaults: defaults) == a)
        precondition(A.SentProfiles.match(car2, defaults: defaults) == b)
        precondition(b.restorePreferences(defaults: defaults))
        for i in 1...15 { A.SentProfiles.record(record("192.168.43.\(i+10)", date: Double(i+400)), defaults: defaults) }
        precondition(A.SentProfiles.match(car1, defaults: defaults) == a && A.SentProfiles.match(car2, defaults: defaults) == b)
        precondition(A.SentProfiles.load(defaults: defaults).contains(a) && A.SentProfiles.load(defaults: defaults).contains(b))
        A.SentProfiles.remove(b, defaults: defaults)
        precondition(A.SentProfiles.match(car2, defaults: defaults) == nil && A.SentProfiles.match(car1, defaults: defaults) == a)
        defaults.removePersistentDomain(forName: suite)
        A.SentProfiles.record(a, defaults: defaults)
        struct OldBinding: Encodable { let network: A.NetworkKey; let recordKey: String }
        let oldKey = [a.address, a.package ?? "", String(a.handshake), String(a.canvas), String(a.maxFPS), String(a.touchDialect), String(a.buttonsEnabled), "false", "false"].joined(separator: "|")
        defaults.set(try! JSONEncoder().encode([OldBinding(network: car1, recordKey: oldKey)]), forKey: "derplay.automotiveEasyConn.networkBindings.v1")
        precondition(A.SentProfiles.match(car1, defaults: defaults) == a)
        struct OldSnapshot: Encodable { let network: A.NetworkKey; let recordKey: String; let profile: A.SentProfile }
        let oldFullKey = oldKey + "|\(a.width)x\(a.height)|10930"
        defaults.set(try! JSONEncoder().encode([OldSnapshot(network: car1, recordKey: oldFullKey, profile: a)]), forKey: "derplay.automotiveEasyConn.networkBindings.v1")
        precondition(A.SentProfiles.match(car1, defaults: defaults) == a)
        for i in 1...15 { A.SentProfiles.record(record("192.168.43.\(i+10)", date: Double(i+400)), defaults: defaults) }
        precondition(A.SentProfiles.match(car1, defaults: defaults) == a)
        print("PASS: same-IP different displays, bound profile survives eviction and legacy binding migration")
        print("PASS: legacy transmission history persists, preserves display preferences, explicit restore, removal, bounded storage, corrupt-data rejection; exact SSID/BSSID bindings, different cars on same subnet, re-record and unbind/remove")
    }
}

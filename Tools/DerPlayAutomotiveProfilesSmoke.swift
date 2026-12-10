import Foundation

@main struct AutomotiveProfilesSmoke {
    static func main() {
        typealias A = AutomotiveEasyConnAdapter
        let suite = "derplay.automotive.profile.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func record(_ address: String = "192.168.43.1", handshake: A.Handshake = .fordPlain, date: Double = 100) -> A.SentProfile {
            .init(address: address, package: "example", handshake: handshake.rawValue, canvas: A.Canvas.halfWide.rawValue,
                  maxFPS: 60, touchDialect: 1, buttonsEnabled: true,
                  width: 2016, height: 756, fps: 30, sentAt: Date(timeIntervalSince1970: date))
        }
        precondition(A.isFordServiceName("EasyConn") && A.isFordServiceName("EasyConn (2)") && A.isFordServiceName("EC_MIRROR_123"))
        precondition(!A.isFordServiceName("unrelated") && !A.isFordServiceName("EC_MIRROR_"))
        let invite = A.FordInvitation("https://carbit.com.cn/connect?action=8&ssid=Car+WiFi&pwd=abc%2B12345&ip=192.168.43.1&channel=6")!
        precondition(invite.ssid == "Car WiFi" && invite.password == "abc+12345" && invite.address == "192.168.43.1" && invite.channel == 6)
        precondition(A.FordInvitation("easyconn://connect?ssid=Ford&pwd=") != nil)
        precondition(A.FordInvitation("https://carbit.cn/connect?ssid=Ford&pwd=abc12345&ssid=other") == nil)
        precondition(A.FordInvitation("http://192.168.1.1/connect?action=wifi&ssid=Ford&pwd=abc12345&ip=192.168.1.2") == nil)
        precondition(A.FordInvitation("https://carbit.cn/connect?ssid=Ford&pwd=abc12345&ip=8.8.8.8") == nil)
        precondition(A.FordInvitation("https://carbit.cn/connect?ssid=Ford&pwd=abc12345&channel=0") == nil)
        precondition(A.FordInvitation("https://carbit.cn/connect?ssid=Ford&pwd=abc123%XX") == nil)
        precondition(A.FordInvitation("https://carbit.cn.evil.invalid/connect?ssid=Ford&pwd=abc12345") == nil)
        // First use defaults to the Ford reference; a previously chosen standard protocol
        // or implicit standard with customized parameters must survive the UI consolidation.
        A.applyFordDefaultsIfUnconfigured(defaults: defaults)
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.fordPlain.rawValue)
        defaults.set(A.Handshake.standard.rawValue, forKey: A.handshakeKey)
        defaults.set(60, forKey: A.fpsKey)
        A.applyFordDefaultsIfUnconfigured(defaults: defaults)
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.standard.rawValue && defaults.integer(forKey: A.fpsKey) == 60)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(A.Canvas.tall.rawValue, forKey: A.canvasKey)
        A.applyFordDefaultsIfUnconfigured(defaults: defaults)
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.standard.rawValue && defaults.integer(forKey: A.canvasKey) == A.Canvas.tall.rawValue)
        defaults.removePersistentDomain(forName: suite)
        print("PASS: single automotive entry Ford first-use defaults and preserved prior preferences")
        A.applyFordReferencePreset(defaults: defaults)
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.fordPlain.rawValue)
        precondition(defaults.integer(forKey: A.canvasKey) == A.Canvas.autoMatch.rawValue)
        precondition(defaults.integer(forKey: A.fpsKey) == 30 && defaults.object(forKey: A.touchKey) == nil)
        precondition(A.resolvedCanvas(.autoMatch, defaults: defaults).width == 2016)
        A.saveAutoCanvas(width: 4032, height: 756, defaults: defaults)
        let fitted = A.resolvedCanvas(.autoMatch, defaults: defaults)
        precondition(fitted.width == 3840 && fitted.height == 720)
        A.saveAutoCanvas(width: 0, height: 0, defaults: defaults)
        precondition(A.resolvedCanvas(.autoMatch, defaults: defaults).width == 2016)
        print("PASS: reference service names, offline QR parsing and rejection, Ford preset, negotiated auto canvas")
        defaults.removePersistentDomain(forName: suite)
        precondition(A.SentProfiles.load(defaults: defaults).isEmpty)
        // Old opt-out must not disable normal input or alter a stored protocol.
        defaults.set(0, forKey: A.touchKey)
        defaults.set(false, forKey: A.buttonsKey)
        defaults.set(false, forKey: A.headlinkButtonsKey)
        A.applyFordDefaultsIfUnconfigured(defaults: defaults)
        precondition(defaults.integer(forKey: A.handshakeKey) == 0)
        for key in [A.touchKey,A.buttonsKey,A.headlinkButtonsKey] { precondition(defaults.object(forKey: key) == nil) }
        let legacy = A.SentProfile(address: "192.168.43.2", package: nil, handshake: 0, canvas: 0, maxFPS: 30, touchDialect: 0, buttonsEnabled: false, width: 1280, height: 720, fps: 30, sentAt: Date(), headlinkButtonsEnabled: false)
        A.SentProfiles.record(legacy, defaults: defaults)
        let legacyNetwork = A.NetworkKey(ssid: "Legacy", bssid: "12:34:56:78:9A:04")!
        precondition(A.SentProfiles.bind(legacyNetwork, to: legacy, defaults: defaults))
        precondition(A.SentProfiles.match(legacyNetwork, defaults: defaults) == legacy)
        precondition(legacy.restorePreferences(defaults: defaults))
        for key in [A.touchKey,A.buttonsKey,A.headlinkButtonsKey] { precondition(defaults.object(forKey: key) == nil) }
        let renewed = A.SentProfile(address: legacy.address, package: nil, handshake: 0, canvas: 0, maxFPS: 30, touchDialect: 1, buttonsEnabled: true, width: 1280, height: 720, fps: 30, sentAt: Date(), headlinkButtonsEnabled: true)
        A.SentProfiles.record(renewed, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [renewed])
        precondition(A.SentProfiles.match(legacyNetwork, defaults: defaults) == renewed)
        precondition(defaults.integer(forKey: A.handshakeKey) == 0)
        defaults.removePersistentDomain(forName: suite)
        print("PASS: legacy input settings and bound profile restore without losing protocol or network identity")
        let first = record(); A.SentProfiles.record(first, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [first])
        // Mere recording never changes active connection settings.
        precondition(defaults.object(forKey: A.handshakeKey) == nil)
        let replacement = record(date: 200); A.SentProfiles.record(replacement, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [replacement])
        let standard = record(handshake: .standard, date: 300); A.SentProfiles.record(standard, defaults: defaults)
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
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.fordPlain.rawValue)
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
            width: 4032, height: 756, fps: 30, sentAt: Date(timeIntervalSince1970: 200), invitationPort: 10932)
        A.SentProfiles.record(a, defaults: defaults)
        precondition(A.SentProfiles.bind(car1, to: a, defaults: defaults))
        A.SentProfiles.record(b, defaults: defaults)
        precondition(A.SentProfiles.bind(car2, to: b, defaults: defaults))
        precondition(A.SentProfiles.match(car1, defaults: defaults) == a)
        precondition(A.SentProfiles.match(car2, defaults: defaults) == b)
        precondition(b.restorePreferences(defaults: defaults))
        precondition(A.savedInvitationPort(for: b.address, defaults: defaults) == 10932)
        precondition(A.savedInvitationPort(for: "192.168.43.2", defaults: defaults) == nil)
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
        print("PASS: same-IP different displays, bound profile survives eviction, explicit nondefault port and legacy binding migration")
        print("PASS: transmission history persists, replaces equivalent records, preserves protocol choices, explicit restore, removal, bounded storage, corrupt-data rejection; exact SSID/BSSID bindings, different cars on same subnet, re-record and unbind/remove")
    }
}

import Foundation

@main struct AutomotiveProfilesSmoke {
    static func main() {
        typealias A = AutomotiveEasyConnAdapter
        let suite = "derplay.automotive.profile.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func record(_ address: String = "192.168.43.1", handshake: A.Handshake = .fordPlain, date: Double = 100) -> A.SentProfile {
            .init(address: address, package: "example", handshake: handshake.rawValue, canvas: A.Canvas.halfWide.rawValue,
                  maxFPS: 60, touchDialect: A.TouchDialect.ford.rawValue, buttonsEnabled: true,
                  width: 2016, height: 756, fps: 30, sentAt: Date(timeIntervalSince1970: date))
        }
        precondition(A.SentProfiles.load(defaults: defaults).isEmpty)
        let first = record(); A.SentProfiles.record(first, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [first])
        // Mere recording never changes active connection settings.
        precondition(defaults.object(forKey: A.handshakeKey) == nil)
        let replacement = record(date: 200); A.SentProfiles.record(replacement, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [replacement])
        let standard = record(handshake: .standard, date: 300); A.SentProfiles.record(standard, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [standard, replacement])
        precondition(replacement.restorePreferences(defaults: defaults))
        precondition(defaults.integer(forKey: A.handshakeKey) == A.Handshake.fordPlain.rawValue)
        precondition(defaults.integer(forKey: A.canvasKey) == A.Canvas.halfWide.rawValue)
        precondition(defaults.integer(forKey: A.fpsKey) == 60 && defaults.bool(forKey: A.buttonsKey))
        let invalid = record("127.0.0.1")
        precondition(!invalid.restorePreferences(defaults: defaults)); A.SentProfiles.record(invalid, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults).count == 2)
        A.SentProfiles.remove(replacement, defaults: defaults)
        precondition(A.SentProfiles.load(defaults: defaults) == [standard])
        for i in 1...15 { A.SentProfiles.record(record("192.168.43.\(i+10)", date: Double(i+400)), defaults: defaults) }
        let loaded = A.SentProfiles.load(defaults: defaults)
        precondition(loaded.count == 12 && loaded.first?.address == "192.168.43.25")
        defaults.set(Data([255]), forKey: "derplay.automotiveEasyConn.sentProfiles.v1")
        precondition(A.SentProfiles.load(defaults: defaults).isEmpty)
        print("PASS: transmission history persists, replaces equivalent records, preserves protocol choices, explicit restore, removal, bounded storage, corrupt-data rejection")
    }
}

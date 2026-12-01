import Foundation

// An available path is not proof of the identity of a receiver.
struct DerPlayNetworkInspectionState {
    enum Route: Equatable { case checking, unavailable, wifi, cellular, wifiAndCellular, wired, other }
    enum IdentityStatus: Equatable { case checking, unavailable, available }
    struct Identity: Equatable { let ssid: String; let bssid: String? }
    private(set) var route: Route = .checking
    private(set) var wifiPathAvailable: Bool?
    private(set) var identity: Identity?
    private(set) var identityStatus: IdentityStatus = .checking
    enum PresetMatch: Equatable { case checking, identityUnavailable, presetsUnavailable, unmatched, nameMatched }
    func presetMatch(names: [String]?) -> PresetMatch {
        guard identityStatus != .checking else { return .checking }
        guard let ssid = identity?.ssid else { return .identityUnavailable }
        guard let names else { return .presetsUnavailable }
        // SSID is a byte sequence; do not fold case or Unicode normalization.
        return names.contains { $0.utf8.elementsEqual(ssid.utf8) } ? .nameMatched : .unmatched
    }
    private var pending: UUID?
    mutating func updateRoute(_ value: Route) { route = value; invalidateIdentity() }
    mutating func updateWiFiPath(_ value: Bool) { wifiPathAvailable = value; invalidateIdentity() }
    mutating func invalidateIdentity() { pending = nil; identity = nil; identityStatus = .checking }
    mutating func beginRead() -> UUID { invalidateIdentity(); let ticket = UUID(); pending = ticket; return ticket }
    func isPending(_ ticket: UUID) -> Bool { pending == ticket }
    @discardableResult mutating func finishRead(_ ticket: UUID, ssid: String?, bssid: String?) -> Bool {
        guard pending == ticket else { return false }
        pending = nil
        if let ssid, !ssid.isEmpty {
            identity = Identity(ssid: ssid, bssid: bssid.flatMap { $0.isEmpty ? nil : $0 })
            identityStatus = .available
        } else { identity = nil; identityStatus = .unavailable }
        return true
    }
}

// DerPlay owns menu ordering; CarWithin owns feature implementation.
// IDs describe semantics, never localized titles or indexes.
struct DerPlaySettingsEntry<Value> {
    let id: String
    let value: Value
    init(_ id: String, _ value: Value) { self.id = id; self.value = value }
}

enum DerPlaySettingsComposer {
    // R40 owner decision: collisions are visible until device testing and explicit
    // owner approval. An ID is provenance, not permission to discard an entry.
    static func additions<Value>(upstream: [DerPlaySettingsEntry<Value>]) -> [Value] {
        upstream.map(\.value)
    }
}

/// Pure navigation policy for the R518 L2/L3 containers. No page construction or business state.
enum DerPlaySettingsRoute {
    enum Destination: Equatable { case connection, wifi, output, vehicle, general, certificate }
    enum Action: Equatable { case none, closeConnectionForCertificate, pushCertificate, showConnection(Destination, embedded: Bool), openConnection(Destination), openGeneral(certificate: Bool) }

    static func resolve(wifi: Bool, output: Bool, vehicle: Bool, connection: Bool, certificate: Bool,
                        supportsVehicle: Bool, hasNavigation: Bool, embedded: Bool, blocked: Bool,
                        certificateVisible: Bool, modalPresented: Bool) -> Action {
        let connectionRequested = connection || wifi || output || vehicle
        let target: Destination = wifi ? .wifi : output ? .output : vehicle && supportsVehicle ? .vehicle : .connection
        if hasNavigation {
            guard !blocked else { return .none }
            if certificate { return embedded ? .closeConnectionForCertificate : certificateVisible ? .none : .pushCertificate }
            return connectionRequested ? .showConnection(target, embedded: embedded) : .none
        }
        guard !modalPresented else { return .none }
        return connectionRequested ? .openConnection(target) : .openGeneral(certificate: certificate)
    }
}

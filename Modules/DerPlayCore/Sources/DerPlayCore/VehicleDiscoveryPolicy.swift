/// Product-side scan scope and result admission. Protocol identification and
/// interpretation of advertised service UUIDs remain with the BMS provider.
public enum VehicleDiscoveryPolicy {
    public static func scansAllServices(foreground: Bool, broadcastOnly: Bool) -> Bool {
        foreground || broadcastOnly
    }
    public static func resolvedName(advertised: String?, known: String?, peripheral: String?) -> String {
        advertised.flatMap { $0.isEmpty ? nil : $0 } ?? known ?? peripheral ?? ""
    }
    public static func admits(name: String, recognizedFamily: Bool, selected: Bool,
                              supportedService: Bool, known: Bool, resultCount: Int) -> Bool {
        (recognizedFamily || selected || supportedService) && !name.uppercased().hasPrefix("CJ01") &&
            (known || selected || resultCount < 100)
    }
}

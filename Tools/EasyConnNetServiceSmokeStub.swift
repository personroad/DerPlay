// The standalone bridge fixtures do not link the app-owned NetService adapter.
#if canImport(Network)
import Foundation

enum EasyConnDiscovery {
    struct Endpoint {
        let address: String
        let port: UInt16
        let package: String
    }

    static func findAll(expected: String?, timeout: TimeInterval) -> [Endpoint] { [] }
}
#endif

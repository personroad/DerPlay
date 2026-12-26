// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlayKoveTransport",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayKoveTransport", targets: ["DerPlayKoveTransport"])],
    dependencies: [.package(path: "../DerPlayKoveProtocol"),
                   .package(path: "../DerPlayIntegrationContracts")],
    targets: [.target(name: "DerPlayKoveTransport", dependencies: ["DerPlayKoveProtocol", "DerPlayIntegrationContracts"])]
)

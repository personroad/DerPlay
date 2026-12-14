// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlayCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayCore", targets: ["DerPlayCore"])],
    dependencies: [.package(path: "../DerPlayIntegrationContracts")],
    targets: [
        .target(name: "DerPlayCore", dependencies: ["DerPlayIntegrationContracts"]),
        .testTarget(name: "DerPlayCoreTests", dependencies: ["DerPlayCore", "DerPlayIntegrationContracts"])
    ]
)

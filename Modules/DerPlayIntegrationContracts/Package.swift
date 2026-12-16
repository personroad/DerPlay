// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DerPlayIntegrationContracts",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "DerPlayIntegrationContracts", type: .dynamic, targets: ["DerPlayIntegrationContracts"])
    ],
    targets: [
        .target(name: "DerPlayIntegrationContracts"),
        .testTarget(
            name: "DerPlayIntegrationContractsTests",
            dependencies: ["DerPlayIntegrationContracts"]
        )
    ]
)

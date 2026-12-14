// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DerPlayReceiverSupport",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "DerPlayReceiverSupport", targets: ["DerPlayReceiverSupport"])
    ],
    targets: [
        .target(name: "DerPlayReceiverSupport"),
        .testTarget(name: "DerPlayReceiverSupportTests", dependencies: ["DerPlayReceiverSupport"])
    ]
)

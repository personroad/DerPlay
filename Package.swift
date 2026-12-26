// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlay",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayProtocolCore", targets: ["DerPlayProtocolCore"])],
    targets: [
        .target(name: "DerPlayProtocolCrypto", linkerSettings: [.linkedFramework("Security", .when(platforms: [.iOS, .macOS]))]),
        .target(name: "DerPlayProtocolCore", dependencies: ["DerPlayProtocolCrypto"]),
        .testTarget(name: "CoreTests", dependencies: ["DerPlayProtocolCore"])
    ]
)

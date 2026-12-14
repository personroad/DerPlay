// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DerPlayVehicleProfiles",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "DerPlayVehicleProfiles", targets: ["DerPlayVehicleProfiles"])
    ],
    dependencies: [
        .package(path: "../DerPlayAutomotiveEasyConn")
    ],
    targets: [
        .target(
            name: "DerPlayVehicleProfiles",
            dependencies: ["DerPlayAutomotiveEasyConn"]
        ),
        .testTarget(
            name: "DerPlayVehicleProfilesTests",
            dependencies: ["DerPlayVehicleProfiles"]
        )
    ]
)

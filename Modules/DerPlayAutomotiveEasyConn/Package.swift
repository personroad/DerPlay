// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DerPlayAutomotiveEasyConn",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "DerPlayAutomotiveEasyConn", targets: ["DerPlayAutomotiveEasyConn"])
    ],
    targets: [
        .target(name: "DerPlayAutomotiveEasyConn"),
        .testTarget(
            name: "DerPlayAutomotiveEasyConnTests",
            dependencies: ["DerPlayAutomotiveEasyConn"]
        )
    ]
)

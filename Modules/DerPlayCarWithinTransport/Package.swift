// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DerPlayCarWithinTransport",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayCarWithinTransport", targets: ["DerPlayCarWithinTransport"])],
    targets: [.target(name: "DerPlayCarWithinTransport")]
)

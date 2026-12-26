// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlayBLETransport",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayBLETransport", targets: ["DerPlayBLETransport"])],
    targets: [.target(name: "DerPlayBLETransport")]
)

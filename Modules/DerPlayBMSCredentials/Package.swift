// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlayBMSCredentials",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayBMSCredentials", targets: ["DerPlayBMSCredentials"])],
    targets: [.target(name: "DerPlayBMSCredentials")]
)

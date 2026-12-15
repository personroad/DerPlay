// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlayNinebotProtocol",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayNinebotProtocol", targets: ["DerPlayNinebotProtocol"])],
    targets: [.target(name: "DerPlayNinebotProtocol"), .testTarget(name: "DerPlayNinebotProtocolTests", dependencies: ["DerPlayNinebotProtocol"])]
)

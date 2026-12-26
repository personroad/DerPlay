// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "DerPlayKoveProtocol",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "DerPlayKoveProtocol", targets: ["DerPlayKoveProtocol"])],
    targets: [.target(name: "DerPlayKoveProtocol"),
              .testTarget(name: "DerPlayKoveProtocolTests", dependencies: ["DerPlayKoveProtocol"])]
)

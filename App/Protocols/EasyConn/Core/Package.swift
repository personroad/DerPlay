// swift-tools-version:5.9
// SPDX-License-Identifier: AGPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "DerPlayEasyConn",
    platforms: [.iOS(.v15), .macOS(.v13)],
    products: [.library(name: "DerPlayEasyConnCore", targets: ["DerPlayEasyConnCore"])],
    targets: [
        // Only the local EasyConn transport subset is compiled.
        .target(name: "DerPlayEasyConnCore"),
        // Keep the upstream test files alongside the vendored sources.
        // Run the suites for the local EasyConn protocol.
        .testTarget(name: "DerPlayEasyConnCoreTests", dependencies: ["DerPlayEasyConnCore"],
            sources: [
                "ClockTimeSyncTests.swift",
                "LinkEndToEndTests.swift",
                "LinkFieldFollowUpTests.swift",
                "LinkHandlerTests.swift",
                "LinkNetworkingTests.swift",
                "LinkPOSIXTransportTests.swift",
                "ProtocolClientInfoTests.swift",
                "Support"
            ], resources: [.copy("Fixtures")]),
    ]
)

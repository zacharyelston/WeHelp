// swift-tools-version:5.9
import PackageDescription

// Proof of concept (epic #281). The library is plain Swift with Foundation
// only, so it builds for iOS, macOS and Linux and can be tested without Xcode.
let package = Package(
    name: "PillSearch",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PillSearch", targets: ["PillSearch"]),
        .executable(name: "pillsearch", targets: ["pillsearch"]),
    ],
    targets: [
        .target(name: "PillSearch"),
        .executableTarget(name: "pillsearch", dependencies: ["PillSearch"]),
        .testTarget(name: "PillSearchTests", dependencies: ["PillSearch"]),
    ]
)

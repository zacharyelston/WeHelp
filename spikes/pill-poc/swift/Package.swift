// swift-tools-version:5.9
import PackageDescription

// Proof of concept (epic #281).
// - PillSearch: plain Swift with Foundation only. Builds for iOS, macOS and
//   Linux, so the search can be tested without Xcode.
// - PillVision: reads imprints with Apple Vision. Empty where Vision is missing.
// - pillsearch: search, parity check against Python, timing.
// - pillread: scores Vision on labelled photos (macOS only).
let package = Package(
    name: "PillSearch",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "PillSearch", targets: ["PillSearch"]),
        .library(name: "PillVision", targets: ["PillVision"]),
        .executable(name: "pillsearch", targets: ["pillsearch"]),
        .executable(name: "pillread", targets: ["pillread"]),
    ],
    targets: [
        .target(name: "PillSearch"),
        .target(name: "PillVision", dependencies: ["PillSearch"]),
        .executableTarget(name: "pillsearch", dependencies: ["PillSearch"]),
        .executableTarget(name: "pillread", dependencies: ["PillSearch", "PillVision"]),
        .testTarget(name: "PillSearchTests", dependencies: ["PillSearch"]),
    ]
)

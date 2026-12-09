// swift-tools-version:5.9
import PackageDescription

// Proof of concept (epic #281).
// - PillSearch: plain Swift with Foundation only. Builds for iOS, macOS and
//   Linux, so the search can be tested without Xcode.
// - PillVision: reads imprints with Apple Vision. Empty where Vision is missing.
// - pillsearch: search, parity check against Python, timing. Its target is
//   PillSearchCLI: a folder named pillsearch clashes with PillSearch on a
//   case-insensitive Mac disk.
// - pillread: scores Vision on labelled photos (macOS only).
// - pillstack: combines frames under moving light into a relief picture,
//   as the app's record button does (macOS only).
// - pixygrab: still pictures from a USB camera over the stage (the EMEET
//   PIXY); run it with tools/pixygrab-app.sh (macOS only).
// - pixyread: reads several pills in one such picture, with Vision and the
//   on-device model, and matches them (macOS only).
let package = Package(
    name: "PillSearch",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PillSearch", targets: ["PillSearch"]),
        .library(name: "PillVision", targets: ["PillVision"]),
        .executable(name: "pillsearch", targets: ["PillSearchCLI"]),
        .executable(name: "pillread", targets: ["pillread"]),
        .executable(name: "pillstack", targets: ["pillstack"]),
        .executable(name: "pixygrab", targets: ["pixygrab"]),
        .executable(name: "pixyread", targets: ["pixyread"]),
    ],
    targets: [
        .target(name: "PillSearch"),
        .target(name: "PillVision", dependencies: ["PillSearch"]),
        .executableTarget(name: "PillSearchCLI", dependencies: ["PillSearch"]),
        .executableTarget(name: "pillread", dependencies: ["PillSearch", "PillVision"]),
        .executableTarget(name: "pillstack", dependencies: ["PillVision"]),
        .executableTarget(name: "pixygrab"),
        .executableTarget(name: "pixyread", dependencies: ["PillSearch", "PillVision"]),
        .testTarget(name: "PillSearchTests", dependencies: ["PillSearch"]),
    ]
)

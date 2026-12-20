// swift-tools-version: 5.9
import PackageDescription

// Pure-Swift domain logic for Class Tracker. Foundation only, so it builds and
// tests on Linux (CI runs `swift test` in the swift:6.0 container).
let strict: [SwiftSetting] = [.enableExperimentalFeature("StrictConcurrency")]

let package = Package(
    name: "ClassDomain",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ClassDomain", targets: ["ClassDomain"]),
        .library(name: "ClassSync", targets: ["ClassSync"]),
    ],
    targets: [
        .target(name: "ClassDomain", swiftSettings: strict),
        .target(name: "ClassSync", dependencies: ["ClassDomain"], swiftSettings: strict),
        .testTarget(name: "ClassDomainTests", dependencies: ["ClassDomain"], swiftSettings: strict),
        .testTarget(name: "ClassSyncTests", dependencies: ["ClassSync", "ClassDomain"], swiftSettings: strict),
    ]
)

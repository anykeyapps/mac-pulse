// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacPulseKit",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "PulseCore", targets: ["PulseCore"]),
        .library(name: "PulseSources", targets: ["PulseSources"]),
    ],
    targets: [
        .target(name: "PulseCore"),
        .target(name: "PulseSources", dependencies: ["PulseCore"]),
        .testTarget(name: "PulseCoreTests", dependencies: ["PulseCore"]),
        .testTarget(name: "PulseSourcesTests", dependencies: ["PulseSources"]),
    ]
)

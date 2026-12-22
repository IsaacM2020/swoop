// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Swoop",
    platforms: [.macOS("15.0")],
    dependencies: [
        // runs the speech model (Fluid Speech Mini) on the Neural Engine. Pinned.
        .package(url: "https://github.com/altic-dev/FluidAudio.git", revision: "386f7195670b77f2954c7ee143ec63fcb50b6c3b"),
    ],
    targets: [
        .executableTarget(name: "Swoop", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SwoopTests", dependencies: ["Swoop"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ])

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VerseCast",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Parakeet speech recognition (Core ML, runs on the Neural Engine). Apache-2.0.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7")
    ],
    targets: [
        .executableTarget(name: "VerseCast",
                          dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
                          path: "Sources/VerseCast")
    ]
)

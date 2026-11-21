// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Euthus",
    platforms: [.macOS("26.0")],
    dependencies: [
        // Parakeet speech recognition (Core ML, runs on the Neural Engine). Apache-2.0.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7"),
        // In-app updates from GitHub Releases (EdDSA-signed appcast; no Apple Developer Program needed).
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
        // Runs the Telugu speech model (AI4Bharat IndicConformer, MIT) on-device. MIT.
        .package(url: "https://github.com/microsoft/onnxruntime-swift-package-manager", exact: "1.19.2")
    ],
    targets: [
        .executableTarget(name: "Euthus",
                          dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), .product(name: "Sparkle", package: "Sparkle"),
                                         .product(name: "onnxruntime", package: "onnxruntime-swift-package-manager")],
                          path: "Sources/Euthus"),
        // The AI assistant connector (MCP over stdio); ships inside Euthus.app/Contents/MacOS.
        .executableTarget(name: "euthus-mcp", path: "Sources/EuthusMCP")
    ]
)

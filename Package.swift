// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Anthem",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Parakeet speech recognition (Core ML, runs on the Neural Engine). Apache-2.0.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.7"),
        // In-app updates from GitHub Releases (EdDSA-signed appcast; no Apple Developer Program needed).
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
        // Runs the Telugu speech model (AI4Bharat IndicConformer, MIT) on-device. MIT. Vendored: the upstream repo and binaries are gone.
        .package(path: "Vendor/onnxruntime-swift-package-manager")
    ],
    targets: [
        .executableTarget(name: "Anthem",
                          dependencies: [.product(name: "FluidAudio", package: "FluidAudio"), .product(name: "Sparkle", package: "Sparkle"),
                                         .product(name: "onnxruntime", package: "onnxruntime-swift-package-manager")],
                          path: "Sources/Anthem"),
        // The AI assistant connector (MCP over stdio); ships inside Anthem.app/Contents/MacOS.
        .executableTarget(name: "anthem-mcp", path: "Sources/AnthemMCP"),
        // `swift test`: settings that survive upgrades, the network safeguards and the app's own self-checks.
        .testTarget(name: "AnthemTests", dependencies: ["Anthem"], path: "Tests/AnthemTests")
    ]
)

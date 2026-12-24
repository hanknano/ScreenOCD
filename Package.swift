// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScreenOCD",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ScreenOCDCore"),
        .executableTarget(name: "ScreenOCD", dependencies: ["ScreenOCDCore"], exclude: ["Resources"]),
        .testTarget(name: "ScreenOCDCoreTests", dependencies: ["ScreenOCDCore"]),
    ],
    swiftLanguageModes: [.v5]
)

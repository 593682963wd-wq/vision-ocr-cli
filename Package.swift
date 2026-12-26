// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "vision-ocr-cli",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "vision-ocr", targets: ["VisionOCR"])],
    targets: [
        .executableTarget(name: "VisionOCR", path: "Sources"),
        .testTarget(name: "VisionOCRTests", dependencies: ["VisionOCR"], path: "Tests")
    ]
)

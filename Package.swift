// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SkydiveMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SkydiveMac", targets: ["SkydiveMac"])
    ],
    targets: [
        .executableTarget(name: "SkydiveMac", path: "Sources/SkydiveMac")
    ],
    swiftLanguageModes: [.v5]
)

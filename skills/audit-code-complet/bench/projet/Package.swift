// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Boutique",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "Boutique", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "BoutiqueTests", dependencies: ["Boutique"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

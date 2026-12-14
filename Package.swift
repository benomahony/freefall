// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Freefall",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Freefall", targets: ["Freefall"])],
    targets: [
        .target(name: "FreefallCore"),
        .executableTarget(name: "Freefall", dependencies: ["FreefallCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "FreefallCoreTests", dependencies: ["FreefallCore"])
    ]
)

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "brave-cli",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "brave", path: "Sources/brave"),
        .testTarget(name: "BraveTests", dependencies: ["brave"], path: "Tests/Unit")
    ]
)

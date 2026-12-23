// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "private-search",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PrivateSearchCore"),
        .executableTarget(name: "psearch", dependencies: ["PrivateSearchCore"]),
        .executableTarget(name: "PrivateSearchApp", dependencies: ["PrivateSearchCore"]),
        .testTarget(name: "PrivateSearchTests", dependencies: ["PrivateSearchCore"]),
    ]
)

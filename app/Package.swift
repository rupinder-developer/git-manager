// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "GitManager",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "GitManager",
            path: "Sources/GitManager"
        ),
        .testTarget(
            name: "GitManagerTests",
            dependencies: ["GitManager"],
            path: "Tests/GitManagerTests"
        ),
    ]
)

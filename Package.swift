// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AllLaPublic",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SwiftTerm", path: "Sources/SwiftTerm", exclude: ["Mac/README.md", "Apple/Metal/Shaders.metal"]),
        .executableTarget(name: "AllLaPublic", dependencies: ["SwiftTerm"]),
        .testTarget(name: "AllLaPublicTests", dependencies: ["AllLaPublic"])
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Finderp",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "FinderpCore"),
        .target(name: "FinderpSkin"),
        .executableTarget(name: "Finderp", dependencies: ["FinderpCore", "FinderpSkin"]),
        .testTarget(name: "FinderpCoreTests", dependencies: ["FinderpCore"]),
        .testTarget(name: "FinderpSkinTests", dependencies: ["FinderpSkin"]),
        .testTarget(name: "FinderpTests", dependencies: ["Finderp"]),
    ]
)

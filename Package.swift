// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Finderp",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.2"),
    ],
    targets: [
        .target(name: "FinderpCore"),
        .target(name: "FinderpSkin"),
        .executableTarget(
            name: "Finderp", dependencies: ["FinderpCore", "FinderpSkin", .product(name: "Sparkle", package: "Sparkle")],
            // Where build-app.sh puts Sparkle.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "FinderpCoreTests", dependencies: ["FinderpCore"]),
        .testTarget(name: "FinderpSkinTests", dependencies: ["FinderpSkin"]),
        .testTarget(name: "FinderpTests", dependencies: ["Finderp"]),
    ]
)

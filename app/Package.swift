// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OverclaudeBar",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "OverclaudeBar", targets: ["OverclaudeBar"]),
        .library(name: "OverclaudeCore", targets: ["OverclaudeCore"])
    ],
    targets: [
        .target(name: "OverclaudeCore", exclude: ["crew.json"]),
        .executableTarget(
            name: "OverclaudeBar",
            dependencies: ["OverclaudeCore"],
            exclude: ["Info.plist"],
            resources: [.copy("Resources/Art")]  // for `swift run`; the .app gets its own copy
        ),
        .testTarget(
            name: "OverclaudeCoreTests",
            dependencies: ["OverclaudeCore"],
            resources: [.copy("Fixtures")]
        )
    ]
)

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FileCue",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FileCue", targets: ["FileCue"]),
        .library(name: "FileCueCore", targets: ["FileCueCore"]),
    ],
    targets: [
        // Everything that isn't UI: folders, listing, the name index, activity.
        .target(name: "FileCueCore"),
        // The SwiftUI app.
        .executableTarget(
            name: "FileCue",
            dependencies: ["FileCueCore"]
        ),
        // Command-line check of Ask Cue against your folders and a running Ollama.
        .executableTarget(
            name: "cue-check",
            dependencies: ["FileCueCore"]
        ),
        .testTarget(
            name: "FileCueCoreTests",
            dependencies: ["FileCueCore"]
        ),
    ]
)

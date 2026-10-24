// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "OrcaAutoswitchMenuBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "OrcaAutoswitchMenuBar"),
        .testTarget(name: "OrcaAutoswitchMenuBarTests", dependencies: ["OrcaAutoswitchMenuBar"])
    ]
)

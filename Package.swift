// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Peekshot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Peekshot", path: "Sources/Peekshot")
    ]
)

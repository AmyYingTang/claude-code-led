// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "cc-led",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "cc-led",
            path: "Sources"
        )
    ]
)

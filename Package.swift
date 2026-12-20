// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MemoryWidget",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MemoryWidget",
            path: "Sources/MemoryWidget",
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)

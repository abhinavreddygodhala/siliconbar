// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Siliconbar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Siliconbar",
            path: "Sources/Siliconbar",
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)

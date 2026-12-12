// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Drain",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Drain",
            path: "Sources/Drain",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("IOKit")]
        )
    ]
)

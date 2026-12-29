// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HearingProtection",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "HearingProtection",
            path: "Sources"
        )
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VoiceBooth",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "VoiceBooth",
            path: "Sources/VoiceBooth",
            swiftSettings: [.unsafeFlags(["-parse-as-library"])]
        )
    ]
)

// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Velieko",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "Velieko",
            path: "Sources/Velieko"
        )
    ]
)

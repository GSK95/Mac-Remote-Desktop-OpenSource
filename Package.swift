// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacRDP",
    platforms: [.macOS(.v10_15)],
    targets: [
        .executableTarget(
            name: "MacRDP",
            path: "Sources/MacRDP",
            linkerSettings: [
                .linkedFramework("NetFS"),
                .linkedFramework("Security"),
            ]
        )
    ]
)

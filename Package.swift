// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MissionTidy",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MissionTidy",
            path: "Sources/MissionTidy",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)

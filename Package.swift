// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Shelfie",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Shelfie",
            path: "Sources/Shelfie",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)

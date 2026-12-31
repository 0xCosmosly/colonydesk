// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ColonyDesk",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ColonyDesk", targets: ["ColonyDesk"])
    ],
    targets: [
        .executableTarget(
            name: "ColonyDesk",
            path: "Sources/ColonyDesk",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "ColonyDeskTests",
            dependencies: ["ColonyDesk"],
            path: "Tests/ColonyDeskTests"
        )
    ]
)

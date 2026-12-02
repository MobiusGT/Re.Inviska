// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "ReInviska",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "ReInviskaCore",
            targets: ["ReInviskaCore"]
        ),
        .executable(
            name: "ReInviska",
            targets: ["ReInviska"]
        )
    ],
    targets: [
        .target(
            name: "ReInviskaCore",
            path: "Sources/ReInviskaCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "ReInviska",
            dependencies: ["ReInviskaCore"],
            path: "Sources/ReInviska",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "ReInviskaCoreTests",
            dependencies: ["ReInviskaCore"],
            path: "Tests/ReInviskaCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)

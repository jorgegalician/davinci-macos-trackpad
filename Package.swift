// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ResolveTrackpad",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ResolveTrackpadCore",
            targets: ["ResolveTrackpadCore"]
        ),
        .executable(
            name: "ResolveTrackpad",
            targets: ["ResolveTrackpad"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .target(
            name: "ResolveTrackpadCore",
            path: "Sources/ResolveTrackpadCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "ResolveTrackpad",
            dependencies: [
                "ResolveTrackpadCore",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/ResolveTrackpad",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .testTarget(
            name: "ResolveTrackpadCoreTests",
            dependencies: ["ResolveTrackpadCore"],
            path: "Tests/ResolveTrackpadCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)

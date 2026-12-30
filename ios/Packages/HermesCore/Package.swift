// swift-tools-version: 6.2
// HermesCore: the trip model (the same JSON the server stores) and the logic derived from it
// (lanes, connection checks, day time zones, journeys). Pure Foundation, so its tests run on
// the Mac with `swift test`.
import PackageDescription

let package = Package(
    name: "HermesCore",
    platforms: [.iOS("27.1"), .macOS("27.0")],
    products: [
        .library(name: "HermesCore", targets: ["HermesCore"]),
    ],
    targets: [
        .target(
            name: "HermesCore",
            resources: [.copy("Resources/settings.schema.json")]
        ),
        .testTarget(
            name: "HermesCoreTests",
            dependencies: ["HermesCore"],
            exclude: ["Fixtures/README.md"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

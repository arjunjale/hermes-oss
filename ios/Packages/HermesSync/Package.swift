// swift-tools-version: 6.2
// HermesSync: talking to a Hermes server. HTTP + Server-Sent Events, the optimistic trip store
// (edits apply at once and are sent as field-patch ops), undo, and the offline cache.
import PackageDescription

let package = Package(
    name: "HermesSync",
    platforms: [.iOS("27.1"), .macOS("27.0")],
    products: [
        .library(name: "HermesSync", targets: ["HermesSync"]),
    ],
    dependencies: [
        .package(path: "../HermesCore"),
    ],
    targets: [
        .target(
            name: "HermesSync",
            dependencies: [.product(name: "HermesCore", package: "HermesCore")]
        ),
        .testTarget(
            name: "HermesSyncTests",
            dependencies: ["HermesSync", .product(name: "HermesCore", package: "HermesCore")]
        ),
    ]
)

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DoodleKit",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [.library(name: "DoodleKit", targets: ["DoodleKit"])],
    dependencies: [
        .package(url: "https://github.com/automerge/automerge-swift.git", exact: "0.7.2"),
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(name: "DoodleKit", dependencies: [
            .product(name: "Automerge", package: "automerge-swift"),
            .product(name: "GRDB", package: "GRDB.swift"),
        ]),
        .testTarget(name: "DoodleKitTests", dependencies: ["DoodleKit"]),
    ]
)

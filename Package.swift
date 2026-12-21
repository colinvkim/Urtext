// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Urtext",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "UrtextCore", targets: ["UrtextCore"]),
        .library(name: "UrtextApp", targets: ["UrtextApp"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "UrtextCore", dependencies: ["CSQLite"]),
        .target(name: "UrtextApp", dependencies: ["UrtextCore", "CSQLite"]),
        .testTarget(name: "UrtextCoreTests", dependencies: ["UrtextCore", "CSQLite"]),
        .testTarget(name: "UrtextAppTests", dependencies: ["UrtextApp", "UrtextCore", "CSQLite"])
    ]
)

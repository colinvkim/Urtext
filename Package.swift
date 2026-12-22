// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Urtext",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "UrtextCore", targets: ["UrtextCore"]),
        .library(name: "UrtextApp", targets: ["UrtextApp"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "UrtextCore", dependencies: ["CSQLite"]),
        .target(name: "UrtextApp", dependencies: ["UrtextCore", "CSQLite"], resources: [.process("Resources")]),
        .testTarget(name: "UrtextCoreTests", dependencies: ["UrtextCore", "CSQLite"]),
        .testTarget(name: "UrtextAppTests", dependencies: ["UrtextApp", "UrtextCore", "CSQLite"])
    ]
)

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Recount",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "RecountCore", targets: ["RecountCore"]),
        .library(name: "RecountApp", targets: ["RecountApp"])
    ],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "RecountCore", dependencies: ["CSQLite"]),
        .target(name: "RecountApp", dependencies: ["RecountCore", "CSQLite"]),
        .testTarget(name: "RecountCoreTests", dependencies: ["RecountCore", "CSQLite"]),
        .testTarget(name: "RecountAppTests", dependencies: ["RecountApp", "RecountCore", "CSQLite"])
    ]
)

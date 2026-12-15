// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StacheKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "StacheKit", targets: ["StacheKit"]),
        .executable(name: "stache", targets: ["stache"]),
    ],
    targets: [
        .target(name: "StacheKit"),
        .executableTarget(name: "stache", dependencies: ["StacheKit"]),
        .testTarget(name: "StacheKitTests", dependencies: ["StacheKit"]),
    ]
)

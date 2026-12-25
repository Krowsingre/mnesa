// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MnesaCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MnesaCore", targets: ["MnesaCore"])],
    targets: [
        .target(name: "MnesaCore"),
        .testTarget(name: "MnesaCoreTests", dependencies: ["MnesaCore"]),
    ]
)

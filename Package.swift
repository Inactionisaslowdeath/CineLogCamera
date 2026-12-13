// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CineLogLab",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "LabCore", targets: ["LabCore"])],
    targets: [
        .target(name: "LabCore", path: "LabCore"),
        .testTarget(name: "LabCoreTests", dependencies: ["LabCore"], path: "Tests")
    ]
)

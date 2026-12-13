// swift-tools-version: 5.9
import PackageDescription

// Scripts/prepare_xtool.py puts this manifest alongside the app sources.
let package = Package(
    name: "CineLogCamera",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "CineLogCamera", targets: ["CineLogCamera"])
    ],
    targets: [
        .target(name: "CineLogCamera")
    ]
)

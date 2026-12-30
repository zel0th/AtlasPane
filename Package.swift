// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AtlasPane",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "AtlasPane", targets: ["AtlasPane"])],
    targets: [
        .target(name: "AtlasPaneCore"),
        .executableTarget(name: "AtlasPane", dependencies: ["AtlasPaneCore"]),
        .testTarget(name: "AtlasPaneCoreTests", dependencies: ["AtlasPaneCore"])
    ]
)

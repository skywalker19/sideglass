// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sideglass",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Sideglass", targets: ["Sideglass"])],
    targets: [
        .target(name: "SideglassCore"),
        .executableTarget(
            name: "Sideglass", dependencies: ["SideglassCore"],
            resources: [.process("Resources")]
        ),
        .testTarget(name: "SideglassCoreTests", dependencies: ["SideglassCore"]),
        .testTarget(name: "SideglassAppTests", dependencies: ["Sideglass"]),
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Yobo",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Yobo", targets: ["Yobo"])],
    targets: [
        .systemLibrary(name: "CSQLite"),
        .target(name: "YoboCore", dependencies: ["CSQLite"]),
        .executableTarget(name: "Yobo", dependencies: ["YoboCore"]),
        .testTarget(name: "YoboCoreTests", dependencies: ["YoboCore"]),
        .testTarget(name: "YoboIntegrationTests", dependencies: ["Yobo"])
    ],
    swiftLanguageModes: [.v5]
)

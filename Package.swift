// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FileManager",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "FileManagerApp", targets: ["FileManagerApp"]),
        .executable(name: "FileManagerAskpass", targets: ["FileManagerAskpass"])
    ],
    targets: [
        .target(name: "FileManagerCore"),
        .executableTarget(name: "FileManagerApp", dependencies: ["FileManagerCore"]),
        .executableTarget(name: "FileManagerAskpass"),
        .testTarget(name: "FileManagerCoreTests", dependencies: ["FileManagerCore"])
    ]
)

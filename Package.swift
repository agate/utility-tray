// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "UtilityTray",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "UtilityTrayCore"),
        .executableTarget(name: "UtilityTray", dependencies: ["UtilityTrayCore"]),
        .executableTarget(name: "utility-tray-lint", dependencies: ["UtilityTrayCore"]),
        .testTarget(name: "UtilityTrayCoreTests", dependencies: ["UtilityTrayCore"]),
    ]
)

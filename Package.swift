// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Xuyu",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "TimeCore", targets: ["TimeCore"]),
        .executable(name: "XuyuMac", targets: ["XuyuMac"])
    ],
    targets: [
        .target(name: "TimeCore"),
        .executableTarget(name: "XuyuMac", dependencies: ["TimeCore"], path: "Sources", exclude: ["TimeCore", "iOS", "Widget"], sources: ["Mac", "SharedUI"]),
        .testTarget(name: "TimeCoreTests", dependencies: ["TimeCore"])
    ]
)

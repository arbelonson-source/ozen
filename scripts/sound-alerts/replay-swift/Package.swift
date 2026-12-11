// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SmokeAlarmReplay",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "OzenKit", path: "../../..")],
    targets: [
        .executableTarget(
            name: "SmokeAlarmReplay",
            dependencies: [.product(name: "OzenKit", package: "OzenKit")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)

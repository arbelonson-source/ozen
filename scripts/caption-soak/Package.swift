// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CaptionSoak",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "ozen", path: "../..")],
    targets: [
        .target(name: "CHeap"),
        .executableTarget(
            name: "CaptionSoak",
            dependencies: ["CHeap", .product(name: "OzenKit", package: "ozen")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ICloudSyncAgent",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ICloudSyncAgent",
            targets: ["ICloudSyncAgent"]
        )
    ],
    targets: [
        .target(
            name: "ICloudSyncAgent",
            path: "Sources/ICloudSyncAgent"
        )
    ]
)

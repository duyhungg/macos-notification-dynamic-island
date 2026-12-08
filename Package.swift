// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "DynamicNoti",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "DynamicNotiCore",
            targets: ["DynamicNotiCore"]
        ),
        .executable(
            name: "DynamicNotiApp",
            targets: ["DynamicNotiApp"]
        ),
        .executable(
            name: "DynamicNotiFanHelper",
            targets: ["DynamicNotiFanHelper"]
        )
    ],
    targets: [
        .target(
            name: "DynamicNotiCore",
            path: "Sources/DynamicNotiCore"
        ),
        .executableTarget(
            name: "DynamicNotiApp",
            dependencies: ["DynamicNotiCore"],
            path: "Sources/DynamicNotiApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("EventKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .executableTarget(
            name: "DynamicNotiFanHelper",
            dependencies: ["DynamicNotiCore"],
            path: "Sources/DynamicNotiFanHelper",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("Foundation")
            ]
        ),
        .testTarget(
            name: "DynamicNotiCoreTests",
            dependencies: ["DynamicNotiCore"],
            path: "Tests/DynamicNotiCoreTests"
        )
    ]
)

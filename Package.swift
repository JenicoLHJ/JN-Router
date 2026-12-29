// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JN-Router",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "JNCore", targets: ["JNCore"]),
        .executable(name: "JN-Router", targets: ["JNRouterApp"])
    ],
    targets: [
        .target(
            name: "JNCore",
            path: "Sources/JNCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("Security"),
                .linkedFramework("Network")
            ]
        ),
        .executableTarget(
            name: "JNRouterApp",
            dependencies: ["JNCore"],
            path: "Sources/JNRouterApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .target(
            name: "JNTestSuite",
            dependencies: ["JNCore"],
            path: "Tests/JNCoreTests"
        ),
        .executableTarget(
            name: "JNSelfTest",
            dependencies: ["JNTestSuite"],
            path: "Tests/JNSelfTest"
        )
    ]
)

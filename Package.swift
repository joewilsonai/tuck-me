// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TuckMe",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "TuckMeCore", targets: ["TuckMeCore"]),
        .executable(name: "TuckMe", targets: ["TuckMe"])
    ],
    targets: [
        .target(
            name: "TuckMeCore",
            path: "Sources/TuckMeCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CloudKit"),
                .linkedFramework("Security"),
                .linkedFramework("AppKit", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "TuckMe",
            dependencies: ["TuckMeCore"],
            path: "Sources/TuckMe",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "TuckMeCoreTests",
            dependencies: ["TuckMeCore"],
            path: "Tests/TuckMeCoreTests"
        )
    ]
)

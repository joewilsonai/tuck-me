// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TuckMe",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "TuckMe",
            path: "Sources/TuckMe",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Vision"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("CoreImage"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)

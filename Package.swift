// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "iStatus",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "iStatus",
            path: "Sources/iStatus",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("IOKit"),
                .linkedFramework("Metal"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)

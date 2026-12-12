// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "xcbg",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "xcbg", targets: ["xcbg"]),
    ],
    targets: [
        // The SwiftUI app. xcb itself is not linked: scripts/bundle.sh builds it from
        // source and puts the binary in xcbg.app/Contents/Helpers.
        .executableTarget(
            name: "xcbg",
            dependencies: ["XcbgCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // UI-free logic: running xcb, parsing simctl/xcodebuild output, ANSI colors, matching.
        .target(
            name: "XcbgCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "XcbgCoreTests",
            dependencies: ["XcbgCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PopAllInOne",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PopAllInOneCore", targets: ["PopAllInOneCore"]),
        .executable(name: "PopAllInOne", targets: ["PopAllInOne"]),
        .executable(name: "PopAllInOneVisionHelper", targets: ["PopAllInOneVisionHelper"])
    ],
    dependencies: [
        .package(path: "Vendor/kubai-icons-swift")
    ],
    targets: [
        .target(
            name: "PopAllInOneCore",
            dependencies: [
                "PopAllInOneVisionWire",
                "PopAllInOneAgentWire",
                .product(name: "KubaiIcons", package: "kubai-icons-swift")
            ],
            path: "Sources/PopAllInOneCore",
            resources: [.copy("WordmarkFonts"), .copy("Plugins/PluginGuide.md"), .copy("Plugins/PluginGuide.zh-Hans.md")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("WebKit")
            ]
        ),
        // Helper wire format (Foundation only): the app depends on this, so it never loads Vision.framework.
        .target(
            name: "PopAllInOneVisionWire",
            path: "Sources/PopAllInOneVisionWire"
        ),
        // Tool list, messages and socket shared by the app and `popagent` (Foundation only).
        .target(
            name: "PopAllInOneAgentWire",
            path: "Sources/PopAllInOneAgentWire"
        ),
        // Bundled in Contents/MacOS: the MCP server / command line other AI agents run (DEVELOPMENT.md 3.7).
        .executableTarget(
            name: "popagent",
            dependencies: ["PopAllInOneAgentWire"],
            path: "Sources/PopAgentTool"
        ),
        // Vision runner. Only the helper below runs Vision (DEVELOPMENT.md 3.4).
        .target(
            name: "PopAllInOneVision",
            dependencies: ["PopAllInOneVisionWire"],
            path: "Sources/PopAllInOneVision",
            linkerSettings: [.linkedFramework("Vision")]
        ),
        .executableTarget(
            name: "PopAllInOneVisionHelper",
            dependencies: ["PopAllInOneVision"],
            path: "Sources/PopAllInOneVisionHelper"
        ),
        .executableTarget(
            name: "PopAllInOne",
            dependencies: ["PopAllInOneCore"],
            path: "Sources/PopAllInOne"
        ),
        // Maintainer CLI for the plugin library: check / sign / keygen (PLUGIN_REVIEW.md). Not bundled in the app.
        .executableTarget(
            name: "paio",
            dependencies: ["PopAllInOneCore"],
            path: "Sources/PopPluginTool"
        ),
        .testTarget(
            name: "PopAllInOneTests",
            dependencies: ["PopAllInOneCore", "PopAllInOneVision"],
            path: "Tests/PopAllInOneTests"
        )
    ]
)

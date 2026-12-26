// swift-tools-version: 5.10
import PackageDescription

#if os(Linux) || os(Windows)
// The plugin directory server (web/) and the Windows app only need `paio`: same parser, checks and signature as the Mac app.
let package = Package(
    name: "PopAllInOne",
    dependencies: [.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0")],
    targets: [
        .target(name: "PopAllInOneAgentWire", path: "Sources/PopAllInOneAgentWire", exclude: ["AgentWire.swift"]),
        .target(
            name: "PopAllInOnePluginKit",
            dependencies: ["PopAllInOneAgentWire", .product(name: "Crypto", package: "swift-crypto")],
            path: "Sources/PopAllInOnePluginKit"
        ),
        .executableTarget(
            name: "paio",
            dependencies: ["PopAllInOnePluginKit", .product(name: "Crypto", package: "swift-crypto")],
            path: "Sources/PopPluginTool"
        )
    ]
)
#else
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
        .package(path: "Vendor/kubai-icons-swift"),
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .target(
            name: "PopAllInOneCore",
            dependencies: [
                "PopAllInOneVisionWire",
                "PopAllInOneAgentWire",
                "PopAllInOnePluginKit",
                .product(name: "KubaiIcons", package: "kubai-icons-swift"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/PopAllInOneCore",
            resources: [.copy("WordmarkFonts"), .process("UI/Onboarding/Pictures"), .copy("Plugins/PluginGuide.md"), .copy("Plugins/PluginGuide.zh-Hans.md"), .copy("Services/Defuddle")],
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
        // `.paio` format, publishing checks and review signature (Foundation only). The plugin directory server runs these too.
        .target(
            name: "PopAllInOnePluginKit",
            dependencies: ["PopAllInOneAgentWire"],
            path: "Sources/PopAllInOnePluginKit"
        ),
        // Bundled in Contents/MacOS: the MCP server / command line other AI agents run (DEVELOPMENT.md 3.7).
        .executableTarget(
            name: "popagent",
            dependencies: ["PopAllInOneAgentWire", "PopAllInOnePluginKit"],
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
            dependencies: ["PopAllInOnePluginKit"],
            path: "Sources/PopPluginTool"
        ),
        .testTarget(
            name: "PopAllInOneTests",
            dependencies: ["PopAllInOneCore", "PopAllInOneVision"],
            path: "Tests/PopAllInOneTests"
        )
    ]
)
#endif

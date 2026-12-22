// swift-tools-version: 5.9
// Kubai Icons for SwiftUI: the layered, two-tone and line icons drawn and animated natively.
// https://icons.kubai.design/
import PackageDescription

// PopAllInOne copy of kubai-icons-swift 0.24.2. Differences: `LineCatalog` decodes icons on demand from the
// uncompressed line.json (see LineModel.swift), and the test target is left out.

let package = Package(
    name: "KubaiIcons",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        .library(name: "KubaiIcons", targets: ["KubaiIcons"]),
    ],
    targets: [
        .target(name: "KubaiIcons", resources: [.copy("Resources/layered.json.deflate"), .copy("Resources/layered-motion.js.deflate"), .copy("Resources/duotone.json.deflate"), .copy("Resources/line.json")]),
    ]
)

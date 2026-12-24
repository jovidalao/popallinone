// swift-tools-version: 5.10
import PackageDescription

// The line icons of Kubai Icons 0.24.2, cut down to what PopAllInOne draws. See README.md.
let package = Package(
    name: "KubaiIcons",
    platforms: [.macOS(.v14)],
    products: [.library(name: "KubaiIcons", targets: ["KubaiIcons"])],
    targets: [.target(name: "KubaiIcons", resources: [.copy("Resources/line.json")])]
)

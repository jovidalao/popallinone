# KubaiIcons for SwiftUI

[Kubai Icons](https://icons.kubai.design/) for iOS, macOS, visionOS, tvOS and watchOS: every style (layered, two-tone and line) drawn natively with SwiftUI, each icon with the same motion as on the web. No web view, no dependencies.

In Xcode, choose **File › Add Package Dependencies…** and enter:

```
https://github.com/kubai087/kubai-icons-swift
```

Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/kubai087/kubai-icons-swift", from: "0.20.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "KubaiIcons", package: "kubai-icons-swift"),
    ]),
]
```

Then `import KubaiIcons` where you use an icon. Versions follow the npm packages: each release of `kubai-icons` on npm is tagged here with the same number.

## Layered

The default style: 3105 icons, badged (`.folderPlus`) and slashed (`.wifiOff`) ones included.

```swift
import KubaiIcons

KubaiIcon(.folder)                                         // plays while the pointer is over it
KubaiIcon(.folder, isActive: isDropTarget)                 // runs in while true, back when false
KubaiIcon(.bell, trigger: unreadCount)                     // plays in and back once per change
KubaiIcon(.bookmark, isOn: isSaved)                        // icons a tap toggles: their state
KubaiIcon(.folderPlus, color: .pink, variant: .soft, badge: .semantic)
KubaiIcon(.folder, progress: 0.5)                          // held halfway into its motion
```

Parameters: `size` (default 24; the drop shadow reaches a little outside the frame), `color` (the accent every colour in the icon is derived from, default `.kubaiBlue`, #5393FF), `variant` (`.color` or `.soft`), `isOn` (for the icons a tap toggles; without it a tap toggles them), `badge`, `label`.

Layered icons are drawn by SwiftUI too. Their motion runs each icon's own definition from the web in JavaScriptCore, Apple's built-in script engine, so it is the same to the frame: JavaScriptCore works out each frame's shapes and SwiftUI draws them. It is not a web view (no page, no separate process) and starts the first time an icon moves. watchOS has no JavaScriptCore: there, layered icons are drawn at rest.

## Two-tone

```swift
KubaiDuotoneIcon(.folder)                                  // plays while the pointer is over it
KubaiDuotoneIcon(.bell, isActive: isOn)                    // runs in while true, back when false
KubaiDuotoneIcon(.bell, trigger: unreadCount)              // plays in and back once per change
KubaiDuotoneIcon(.calendarCheck, size: 32, badge: .semantic)
KubaiDuotoneIcon(.heart, color: .pink, label: "Favourite")
KubaiDuotoneIcon(.download, progress: 0.5)                 // held halfway into its motion
```

Parameters: `size` (points, default 24; `nil` fills the frame you give it), `color` (default `.kubaiPrimary`, #5A76F2), `light` (the light tone, by default `color` at 40% over white), `badge` (`.primary`, `.semantic` or `.custom(Color)`), `label`.

## Line

```swift
KubaiLineIcon(.bell)                                       // plays when the pointer arrives
KubaiLineIcon(.wifi, isActive: searching)                  // a looping motion runs while true
KubaiLineIcon(.bell, trigger: unreadCount)                 // plays once per change
KubaiLineIcon(.bell, strokeWidth: 1.5, variant: .lineDuo, color: .indigo)
KubaiLineIcon(.globe, progress: 0.3)                       // a still, 30% into its motion
```

A line motion plays once and returns to rest; looping ones (Wi-Fi bars, a turning globe) repeat while the pointer stays or `isActive` is true, and stop at the end of a cycle.

Parameters: `size`, `strokeWidth` (any width above 0, default 2), `variant` (`.outline`, `.lineDuo`, `.fill` or `.solidTint`), `color` (default `.primary`), `background` (what the light tone and fill of `.lineDuo` and `.solidTint` are mixed toward: white, or black in dark mode, unless given), `badge`, `label`.

## Every style

Names are the icon names on the website in camel case (`alarm-clock` is `.alarmClock`), so a misspelt name fails to compile. `KubaiIconName(rawValue:)`, `KubaiDuotoneName(rawValue:)` and `KubaiLineName(rawValue:)` look one up by its web name, and `allCases` lists them all, each with its `category` and `tags`.

Without a `label` an icon is decorative and hidden from VoiceOver. The motion follows Reduce Motion. On iPhone there is no pointer, so use `isActive` or `trigger`.

## UIKit and AppKit

The icons are SwiftUI views. In UIKit, put one in a `UIHostingController`; in AppKit, in an `NSHostingView`:

```swift
import KubaiIcons
import SwiftUI

// UIKit, in a view controller
let host = UIHostingController(rootView: KubaiIcon(.folder, label: "Folder"))
host.sizingOptions = .intrinsicContentSize
host.view.backgroundColor = .clear
addChild(host)
view.addSubview(host.view)
host.didMove(toParent: self)

// AppKit
let icon = NSHostingView(rootView: KubaiIcon(.folder, label: "Folder"))
```

To start the motion from UIKit code, keep the value you pass to `isActive` or `trigger` in an `@Observable` model that the view reads. There is no need for a `WKWebView`: the package draws the same icons and motion natively.

Requires iOS 17, macOS 14, tvOS 17, watchOS 10 or visionOS 1. The icon data is compressed in the package (about 1.7 MB for all three styles) and read once, the first time an icon of that style is drawn.

This repository is published from [kubai087/kubai-icons](https://github.com/kubai087/kubai-icons/tree/master/packages/swift) on each release; issues and changes go there.

[Website](https://icons.kubai.design/) · MIT License

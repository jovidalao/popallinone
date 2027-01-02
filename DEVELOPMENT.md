# PopAllInOne Developer & AI Handoff Guide

This document is the primary architectural reference for engineers and AI coding agents (Claude Code, Codex, Gemini, Cursor, Antigravity) maintaining or extending **PopAllInOne**. It documents build and signing workflows, module topology, coordinate systems, state machines, localization architecture, and hard-won **macOS platform invariants that must never be regressed during refactoring**.

---

## 1. Build, Test, Sign, and Hot-Restart

```bash
cd macos   # the Mac app; the website is in web/, the Windows app in windows/ (section 6)

# 1. Run the full automated unit, localization, and security regression suite (0 warnings required)
swift test

#    Translating, asking, rewriting, speech and annotating against a real app in front; takes the screen for 30 s, so only on request
LIVE_FLOWS="$(mktemp -d)" swift test --filter LiveFlowTests

# 2. Build Release .app bundle (including KubaiIcons bundle, AppIcon.icns, and lproj resources)
#    and sign with your local Apple Development certificate
./Scripts/bundle_app.sh

# 3. Hot-restart the running menu bar app while preserving macOS TCC permissions
killall PopAllInOne 2>/dev/null || true
open dist/PopAllInOne.app

# 4. Stream structured runtime logs (in zsh, `log` is a shell builtin, so invoke /usr/bin/log explicitly)
/usr/bin/log stream --level debug --predicate 'subsystem == "com.popallinone.app"'
```

> **Mandatory Code-Signing Invariant (Never revert to `codesign -s -`)**:
> `Scripts/bundle_app.sh` automatically locates an `Apple Development` identity in the local Keychain to sign `dist/PopAllInOne.app` under bundle identifier `com.popallinone.app`. When signed with a stable developer certificate, macOS TCC (`Accessibility` and `Screen Recording`) binds permissions to the Designated Requirement, so rebuilds keep their grants. Reverting to ad-hoc signing (`codesign -s -`) changes the CDHash on every build and silently invalidates TCC permissions.

---

## 2. Repository Layout & Module Map

The Mac app, the Windows app, the website and the official plugins share this repository. Paths in sections 1 to 5 that start with `Package.swift`, `Scripts/`, `Vendor/`, `Resources/`, `Sources/` or `Tests/` are inside `macos/`; section 6 describes `windows/`.

The Mac app uses Swift Package Manager (`Package.swift`) targeting `macOS 14.0+` (with native SwiftUI `.glassEffect` **Liquid Glass** enabled on `macOS 26+` via `@available(macOS 26.0, *)`):

```text
PopAllInOne/
├── macos/Package.swift                  # SwiftPM manifest: PopAllInOneCore, PopAllInOne app, paio CLI, popagent MCP/CLI, VisionHelper, tests
├── DEVELOPMENT.md                 # This architecture and engineering handoff guide
├── AGENTS.md                      # Hard engineering constraints for coding agents
├── docs/
│   ├── PLAN.md                    # Product specification and interaction baseline
│   └── PLUGIN_REVIEW.md           # Maintainer guide for reviewing, signing, and publishing plugins
├── .github/                       # CI and release workflows, issue forms, CONTRIBUTING, CODE_OF_CONDUCT, SECURITY
├── README.md                      # Primary English README
├── README.zh-CN.md                # Simplified Chinese README
├── macos/Scripts/
│   ├── bundle_app.sh              # Release build, KubaiIcons bundle copy, AppIcon/PluginIcon.icns, en/zh-Hans lproj, Apple Development codesign
│   ├── generate_app_icon.swift    # Native CoreGraphics + iconutil multi-resolution macOS squircle icon generator
│   ├── make_dmg.sh                # Packs dist/PopAllInOne.app into the DMG people download (window layout in Resources/dmg)
│   ├── setup_release_secrets.sh   # Maintainer, once: checks and stores the Developer ID certificate and notarization key on GitHub
│   └── generate_plugin_icon.swift # Native CoreGraphics + iconutil .paio document icon generator
├── Plugins/                       # Official plugin sources. Test live app automation manually (Bob and Muse). `OfficialPluginTests` uses a stand-in for Bob inside the sandbox.
├── web/                           # popallin.one: home page, plugin directory, submissions and review (see 3.10, web/README.md)
├── .github/workflows/             # ci.yml (app, website, plugins) and release.yml (tag v* -> signed, notarized DMG)
├── macos/Vendor/kubai-icons-swift/ # Vendored KubaiIcons 0.24.2 with lazy on-demand JSON decoding (see 3.6)
├── macos/Resources/
│   ├── AppIcon.png                # Source artwork (>= 1024px transparent square; padding and shadow added at build time)
│   └── AppIcon.icns               # 16px-1024px @2x native macOS app icon
├── windows/                       # The Windows app: C#, .NET 10 and WPF (see section 6)
├── macos/Sources/
│   ├── PopAllInOneAgentWire/
│   │   ├── Localization.swift     # Shared i18n runtime: AppLanguage, ResolvedLanguage, PopLocalization (@TaskLocal override), L(_:_:)
│   │   └── AgentWire.swift        # Shared wire types for App & popagent: capabilities, tool schemas, agent rules, Unix domain socket framing
│   ├── PopAllInOnePluginKit/      # `.paio` format, publishing checks, signature, and on macOS the runner. Also compiled for Linux (see 3.10)
│   │   ├── PluginFormat.swift     # `paio 1` parser/serializer, `# popclip` importer, scheme blocker
│   │   ├── PluginInputs.swift     # Options, question, placeholders, `command` arguments, folder permissions
│   │   ├── PluginIcon.swift       # Allowlist for the SVG in `--- icon`
│   │   ├── PluginSecurity.swift   # Capability summaries, PluginSignature (Ed25519), PluginLinter
│   │   ├── PluginPackageIO.swift  # Reads and checks a file: 64 KB cap, signature, version comparison
│   │   ├── PluginProcess.swift    # PluginRunner (macOS): runs a script or a `command` program with input, streaming, limits, picture output
│   │   ├── PluginSandbox.swift    # The `sandbox-exec` profile (macOS)
│   │   ├── PluginRequests.swift   # `pop status`, `pop ask` and `pop open` from a running script (macOS)
│   │   ├── LoginShellPathResolver.swift  # Async `zsh +o monitor -ilc` PATH resolver (~0.2s without SIGTTOU hangs)
│   │   └── ProcessSupport.swift   # Process groups, bounded pipe reader, incremental UTF-8
│   ├── PopAgentTool/              # `popagent`: stdio MCP server + CLI helper bundled inside Contents/MacOS, and its `plugin_test` (see 3.7)
│   ├── PopPluginTool/main.swift   # `paio`: plugin linter (`check`), Ed25519 key generator (`keygen`), and signer (`sign`)
│   ├── PopAllInOneVision/         # Wire protocol and prewarm renderer shared with PopAllInOneVisionHelper
│   ├── PopAllInOneVisionHelper/   # Short-lived child executable running Apple Vision models out-of-process (see 3.4)
│   ├── PopAllInOne/
│   │   └── PopAllInOneApp.swift   # @main entry, NSStatusBar item, NSPopover, popallinone:// URL router, frontmost external app tracker
│   └── PopAllInOneCore/
│       ├── Models/
│       │   └── CoreModels.swift   # Global enums (appearance presets, anchors, shortcuts, SmartDetectionPreferences, CapturePayload, AI configs)
│       ├── Actions/
│       │   ├── ActionModels.swift        # ActionDescriptor, icon resolution (Kubai / SF Symbols / monogram), built-in action catalog
│       │   └── TextTransformations.swift # Case conversions, CJK spacing, Simplified/Traditional Chinese, sorting, wrapping, word/char stats
│       ├── Storage/
│       │   ├── AppSettings.swift              # Backward-compatible JSON persistence, language state, provider configs, safe backup export/import
│       │   ├── KeychainStore.swift            # macOS Keychain wrapper (host-bound API keys, local HistoryIndexKey, iCloud sync DEK)
│       │   ├── HistoryCrypto.swift            # Authenticated envelopes (PAIOHIST AES-256-GCM+LZFSE / PAIOPLN1), PBKDF2 wrapping, image encryption
│       │   ├── HistoryStorageEngine.swift     # Dedicated serial I/O queue: frame-level WAL (F_BARRIERFSYNC), atomic snapshots, .bak recovery
│       │   ├── HistoryICloudSyncEngine.swift  # Incremental iCloud history sync (CloudSync/ & legacy HistorySync/, CAS image dedup, tombstones)
│       │   ├── ConfigICloudSyncEngine.swift   # Sectioned iCloud settings sync (7 modules, plugin review queue, E2EE-only host-bound API keys)
│       │   ├── CloudSyncManager.swift         # Unified multi-device iCloud coordinator (loop prevention, first-sync merge guard, passphrase unlock)
│       │   └── RecentCapturesStore.swift      # History controller: retention, encryption (on by default), bilingual search index, on-device image text index
│       ├── Services/
│       │   ├── PermissionManager.swift        # Progressive Accessibility and Screen Recording permission checks and prompts
│       │   ├── GlobalInputMonitor.swift       # NSEvent global + local mouse monitors with trackpad momentum & micro-jitter filtering
│       │   ├── AXService.swift                # Off-main-thread serial AX queue (150ms timeout), 3-tier selection extractor, SafeTextReplacer
│       │   ├── HotKeyManager.swift            # Carbon global hotkeys (conflict detection, system shortcut checks, recording suspension)
│       │   ├── AppleTranslation.swift         # Built-in offline translator (macOS 26+) and its language download prompt
│       │   ├── ImageTranslation.swift         # Translation drawn over a screenshot: paragraphs from OCR lines, sampled colors, fitted text
│       │   ├── ServiceProviders.swift         # Customizable routers: OCR, Translation, Search, Custom Desktop AI, TTS, deadlock-free CLI runner
│       │   ├── NoteIntegrationService.swift   # Notes targets: Apple Notes (parameterized JXA), Obsidian, Notion REST API (2025-09-03, data sources, image upload), Logseq, Bear, Local Markdown
│       │   ├── WebClipService.swift           # Loads a page off screen and runs the bundled Defuddle (Services/Defuddle) in an isolated JS world: article as Markdown for URL note saves
│       │   ├── AgentAccess.swift              # App-side Unix socket server for external AI agents: per-call permission checks, redaction, audit log
│       │   ├── AgentSetup.swift               # Installs shared Agent Skill (~/.agents/skills/popallinone) and updates project AGENTS.md blocks
│       │   ├── SmartContentDetector.swift     # 16+ local offline semantic detectors (URLs, JSON, JWT, timestamps, math, cron, code/errors, etc.)
│       │   ├── FolderOpener.swift             # Opens a folder of the disk in a terminal or coding agent: what is installed, the default, the menu, links and scripts
│       │   ├── EntityDetector.swift           # Dates, addresses, flights, parcels, units via DataDetection (macOS 26+), with the limits that keep it quiet
│       │   ├── ShortcutActions.swift          # What the Shortcuts actions do (declared in Sources/PopAllInOne/ShortcutIntents.swift)
│       │   └── AppUpdater.swift               # Sparkle; active only in published builds that carry the public key. Its window can open behind others, so the menu bar panel and About show the new version too
│       ├── Brush/
│       │   ├── StrokeClassifier.swift         # Real-time geometric stroke classifier (highlight/underline vs closed/semi-closed circle lasso)
│       │   ├── BrushOverlayController.swift   # Single-press Screen Brush overlay, edge glow, smooth Bezier stardust trail, settlement scan animation
│       │   ├── VisionHelperClient.swift       # Subprocess client for PopAllInOneVisionHelper (prewarmed stdin/stdout BGRA frame IPC)
│       │   ├── StrokeTextPicker.swift         # Which words a highlighter stroke means: lines first, then whole words; dragging an end by character
│       │   ├── VisionOCRService.swift         # Reads the lines around a stroke, cuts picked text out for other services, QR detection
│       │   └── SensitiveImageDetector.swift   # Two-pass OCR (Chinese, then English) + face + barcode + NSDataDetector scanner for secrets, recovery phrases, OTPs, IDs, passports, plates, addresses, bank cards and accounts
│       ├── AI/
│       │   ├── AIActionRecognizer.swift       # Optional non-blocking intent recognizer for the Smart slot (secret-guarded)
│       │   └── AIRunners.swift                # Three execution channels: DesktopAppAIRunner, CLIAIRunner, DirectAPIAIRunner (SSE streaming)
│       ├── Plugins/
│       │   ├── PluginEngine.swift             # PluginStore (files, option values, secrets), matching
│       │   ├── PluginProcess.swift            # Hands a selection to `PluginRunner` in the Kit
│       │   ├── PluginDirectory.swift          # One-click install from popallin.one, and update notices (see 3.10)
│       │   ├── PluginPackageIO.swift          # Opening and exporting `.paio` files
│       │   ├── PluginGuide.md                 # Plugin docs in English: popallin.one/plugins/guide, and bundled for AI instructions and `plugin_guide`
│       │   └── PluginGuide.zh-Hans.md         # The same in Simplified Chinese
│       ├── Coordinator/
│       │   └── AppCoordinator.swift           # Central orchestrator: selection flows, smart slot ranking, panels, toasts, and safe replacement
│       └── UI/
│           ├── Icons/PopIconView.swift              # Static monochrome KubaiIcons bridge (`isActive` always false) + SF Symbol passthrough
│           ├── Theme/PopDesignSystem.swift          # Design tokens, typography scale, custom button/toggle styles, Markdown renderer
│           ├── Theme/NativeGlassStyling.swift       # Surface modifiers (macOS 26+ Liquid Glass / material fallback, System / Light / Dark)
│           ├── Theme/WindowMotion.swift             # How windows and pages come and go: `FadingPanel`, `PageEntrance`
│           ├── Theme/ChannelHoverMenu.swift         # Hover-triggered native NSMenu switcher for AI, Search, and Notes action buttons
│           ├── Panels/CapsuleAndCardsViews.swift    # Action Bar, OCR refinement popover, redactable screenshot card, Toast HUD
│           ├── Panels/BarPulse.swift                # What the Action Bar shows after a click: light, and a tick once it is done
│           ├── Panels/BarPlacement.swift            # Where the Action Bar comes up: user placement, avoiding an app's own selection popup
│           ├── Panels/TranslationPopoverView.swift  # Inline translation popover (language pair, editable original, other engines below) + the strip of Translate and Replace
│           ├── Panels/AskQuestionPanel.swift        # What goes to an AI, editable before it is sent
│           ├── Panels/SpeechStrip.swift             # Sentence back/forward, pause, position, speed, voice and stop while something is read aloud
│           ├── Panels/ImageAnnotationEditor.swift   # Annotating and redacting a screenshot, in a window of its own
│           ├── Panels/PinnedImageWindow.swift       # Floating always-on-top reference image window (drag, scroll-zoom, ghost opacity)
│           ├── Panels/CaptureHistoryView.swift      # Standalone History panel (`⌥H`): search (including image OCR text), filters, batch actions
│           ├── Panels/StreamingResultPanel.swift    # Multi-turn streaming Markdown panel (generation-ID isolation, code copy, safe replace)
│           ├── Panels/AgentCapturePrompt.swift      # Top/bottom banner prompting the user to approve or decline an AI agent screen capture
│           ├── MenuBar/MenuBarPopoverView.swift     # Status bar popover (master toggle, Screen Brush, pause, mute current app, latest capture)
│           ├── Onboarding/OnboardingFlow.swift      # Welcome guide: select, brush, access, finish. All pages exist from the start and slide past
│           ├── Onboarding/OnboardingDemos.swift     # The guide's self-playing demos, each a function of the time in its loop
│           ├── Onboarding/OnboardingWindow.swift    # Mandatory sequential plugin source review window
│           └── Settings/
│               ├── SettingsWindow.swift             # Custom frameless 10-tab Settings window (with ⌘F bilingual settings search & language picker)
│               ├── CloudSyncSettingsSection.swift   # Unified iCloud sync card in General Settings: one switch, details folded
│               ├── PluginWorkshopView.swift         # Plugins tab: install/dropzone, instructions for an AI, source sheet with Test dock
│               ├── PluginOptionsWindow.swift        # Option values of an installed plugin
│               ├── ShortcutsAndHistorySettingsTabs.swift # Shortcuts recorder tab & History retention/encryption tab
│               ├── AgentAccessSettingsTab.swift     # AI Agents tab: master switch, capabilities, skill installer, AGENTS.md writer, request log
│               ├── AboutSettingsTab.swift           # About tab: version, app updates, welcome guide, diagnostics, project links
│               ├── ActionItemEditor.swift           # What opens under a row of the Action Bar tab: icon picker, name, folder, order, prompt
│               ├── ActionInlineEditors.swift        # The parts of that editor for AI Actions and Save to Notes
│               └── ServiceProvidersSettingsView.swift # 6-category provider hub (OCR, Translation, Search, AI Connections, Speech, Notes)
└── macos/Tests/
    └── PopAllInOneTests/              # XCTest suite covering security boundaries, sync, Vision helper, UI type scale, plugins, and i18n
```

---

## 3. Core Architecture & Non-Negotiable macOS Invariants

### 3.1 Global Mouse Monitoring: Why `NSEvent` Instead of `.listenOnly` `CGEventTap`

- **The macOS Pitfall**: On modern macOS (`macOS 15` through `macOS 27`), calling `CGEvent.tapCreate(..., options: .listenOnly, eventsOfInterest: mouse | keyDown)` before permissions are granted does **not** return `nil`. Instead, it returns a dead Mach port whose tap stays `enabled=false` inside WindowServer. Worse, including `.keyDown` in a `.listenOnly` tap subjects it to **Input Monitoring** TCC checks, leaving mouse selection broken even after the user grants Accessibility.
- **Required Design** (`GlobalInputMonitor.swift`):
  - Mouse events (`leftMouseDown`, `leftMouseDragged`, `leftMouseUp`, `rightMouseDown`, `scrollWheel`) must use `NSEvent.addGlobalMonitorForEvents` + `NSEvent.addLocalMonitorForEvents`. AppKit mouse monitors require zero Input Monitoring permission, activate at launch millisecond zero, and are never disabled by WindowServer timeouts.
  - The local monitor makes text selection work inside our own ordinary windows too, while ignoring clicks inside floating panels and Settings (`isPointInsideIgnoredPopWindow`).
  - The `.keyDown` monitor (used only to dismiss the Action Bar when typing begins) is attached separately via `refreshKeyMonitorIfTrusted()` once `AXIsProcessTrusted()` is true. `handleGlobalKeyDown` skips synthetic keystrokes originating from our own process (`eventSourceUnixProcessID == getpid()`) so simulated `⌘C` fallback does not dismiss its own capture.

### 3.2 Three-Tier Accessibility Extraction & the `"AXWindow"` Role Trap

- **The macOS Pitfall**: Unawakened Chromium/Electron apps (VS Code, Cursor, Chrome, WeChat) and selections where the cursor releases slightly outside a text view report `"AXWindow"` for both `AXUIElementCopyElementAtPosition` and `kAXFocusedUIElementAttribute`. Adding `"AXWindow"` or `"AXToolbar"` to `rejectedInteractiveControlRoles` aborts extraction on line 1 before Electron wakeup or `⌘C` fallback can run.
- **Required Design** (`AXService.swift`):
  - **Dedicated background serial queue + `150ms` timeout**: Every `AXUIElement` call runs on `com.popallinone.ax.serial` with `AXUIElementSetMessagingTimeout(elem, 0.15)` so a frozen (`SIGSTOP`) target app never blocks the main thread.
  - **Never ask our own process through AX** (`AXService.copyElement`, `ownWindowPayload`): HIServices answers a request to the calling process on the calling thread, so from this queue SwiftUI's accessibility code runs off the main thread, and the app crashes or its main thread hangs for good. Hit tests go to the target app where one of our windows lies over the point; with our app in front, the selection is read on the main thread by `readOwnWindowSelection`.
  - **Surgical control filtering**: `rejectedInteractiveControlRoles` rejects only `AXScrollBar`, `AXSlider`, `AXSplitter`, menu bars, and window control subroles. **Never add `"AXWindow"` or `"AXToolbar"`.**
  - **Three-tier extraction pipeline**:
    1. **Non-blocking window displacement snapshot**: `mouseDown` records top-level window bounds off-main-thread via `CGWindowListCopyWindowInfo` (~1.7 ms, zero cross-process AX IPC contention), while `GlobalInputMonitor` filters trackpad momentum scrolling (`momentumPhase != []`) and micro-scroll jitter on release.
    2. **Tier 1 (Zero-clipboard direct AX read)**: Walks `kAXParentAttribute` from `hitElement`, `downHitElement`, and `focusedElement` (discovering `AXWebArea`, `AXTextArea`, `AXDocument`), probing `kAXSelectedTextAttribute`, `kAXSelectedTextRange(s)` + `kAXStringForRangeParameterizedAttribute` (PDFKit/custom views), and WebKit `AXSelectedTextMarkerRange` + `AXStringForTextMarkerRange` (Safari/Mail/Notes cross-DOM selections).
    3. **Tier 2 (Electron/CEF wakeup + re-hit)**: Detects `Electron Framework.framework` and CEF bundles automatically, sets `AXManualAccessibility = true` on the app element, and **re-runs `AXUIElementCopyElementAtPosition`** so the newly materialized DOM node is hit.
    4. **Tier 3 (Guarded `⌘C` + `AXPress` fallback)**: Never reject Tier 3 based on a stale `kAXEnabledAttribute == false` on an unopened Edit > Copy menu item. After verifying the target is not a secure password field, terminal, password manager, remote desktop/VM client (`remoteOrVMBundlePrefixes`), or `ConcealedType` clipboard, sends `⌘C` via `CGEventSource(stateID: .privateState)` and restores the previous pasteboard snapshot tagged with `AutoGeneratedType` and `TransientType`. If the target app writes late (up to 1s after the 216ms wait), `watchForLateCopy` restores the snapshot unless the user clicked or typed in the meantime. Snapshots over 16 MB are never borrowed.

### 3.3 Cross-Window Writeback Protection (`SafeTextReplacer`)

- Every selection records a `SelectionOriginToken` (`pid`, focused `AXUIElement`, `selectedRange`, `originalText`).
- When replacing original text (`AXService.shared.safelyReplaceOriginalSelection(token:with:)`):
  1. First verifies on the AX queue that `kAXSelectedTextAttribute` still matches `originalText` and writes directly via `AXUIElementSetAttributeValue` without changing focus or touching the clipboard.
  2. If direct AX write is unsupported, verifies that the original process is **still frontmost**, the focused element has not changed, and the selected text still matches before synthesizing `⌘V`. **If focus moved to any other window or field, `⌘V` is strictly forbidden**; PopAllInOne copies the result to the clipboard and shows a toast prompting manual paste.

- **Rewrite in place** (`rewriteInPlace`, `translateAndReplace`) is offered only for an editable selection and an AI that answers in the app. A result that lost or added a number, date or link, and a text with a secret in it, opens the answer window instead of being written back.
- **Spelling** (`SpellingSuggestion`) must stay silent when unsure: lowercase words only, wrong in every English and in the user's languages, never in code editors or terminals.
- **Copy** sends the app its own `⌘C` and keeps the result only if its text is the selection (`AXService.copyKeepingFormat`); otherwise the clipboard gets the plain text as before.
- **Website rules** are `AppRule`s with the id `website:<host>`, so saving, sync and backup need nothing extra. The page address is read only while at least one such rule exists.

### 3.4 Screen Brush, ScreenCaptureKit Caching, Vision Helper Isolation, and Coordinate Systems

- **Carbon Hotkey Target**: `HotKeyManager.swift` binds to `GetEventDispatcherTarget()` rather than `GetApplicationEventTarget()` so `⌥S` / `⌥⇧S` / `⌥⌘S` fire reliably while running as a background `.accessory` app without typing `ß`.
- **`CGPreflightScreenCaptureAccess()` Cache Pitfall**: macOS caches `false` inside a running process even after the user enables Screen Recording in System Settings. `BrushOverlayController.beginBrushSession` never blocks on `CGPreflightScreenCaptureAccess()`; it presents the stroke overlay immediately and queries `SCShareableContent.excludingDesktopWindows` live (filtering out `owningApplication?.processID == selfPID`), prompting for permission only if `SCShareableContent` throws.
- **Four Coordinate Systems**:
  1. **AppKit screen coordinates**: Origin at the **bottom-left** of the primary display, Y-axis up.
  2. **Quartz / `CGEvent` / `AXBounds` coordinates**: Origin at the **top-left** of the primary display, Y-axis down. Conversion: `cgY = primaryScreenHeight - appKitY` (for rects: `appKitY = primaryScreenHeight - cgRect.origin.y - cgRect.height`).
  3. **`ScreenCaptureKit` `CGImage` pixel coordinates**: Origin at the **top-left** of the captured display, scaled by `backingScaleFactor` (2x Retina). View point `(vx, vy)` (bottom-left origin) to pixel: `px = vx * scaleX`, `py = (screen.height - vy) * scaleY`.
  4. **Apple `Vision` normalized `[0, 1]` coordinates**: Origin at the **bottom-left** of the input ROI image. To top-left ROI pixels: `x = box.minX * roiW`, `y = (1.0 - box.maxY) * roiH`.
- **Out-of-Process Vision Isolation (`PopAllInOneVisionHelper`)**: Running Apple Vision once inside the main process permanently pins 60 to 100 MB of Espresso kernels and weights in resident memory. All Apple Vision requests therefore run in short-lived `Contents/MacOS/PopAllInOneVisionHelper` child processes via `VisionHelperClient` (JSON header + raw BGRA bytes over `stdin`, JSON results over `stdout`, exit after one request). **Never `import Vision` inside `PopAllInOneCore`**, and never call Vision in the main process (sharing the `com.apple.e5rt.e5bundlecache` across two binary identities triggers 12 to 25s model recompilations). `BrushOverlayController` prewarms a helper with matching `strokeTextOptions`; canceling closes `stdin` cleanly (`dropPrewarmed`) without `SIGKILL` so any first-run model compilation finishes cleanly.
- **Tables**: Extract Text (`recognizeAllText(tables: true)`, macOS 26+) also runs `RecognizeDocumentsRequest`, after the text request and never beside it. Only its tables are used, as tab-separated rows in place of the lines inside them; its running text joins lines and misreads more than `VNRecognizeTextRequest`. Automatic language detection stays off there because it misreads `¥` and `"`.
- **What a Stroke Means (`StrokeTextPicker`)**: A stroke chooses lines first and then words on them; never go back to collecting every character within reach of the brush, which on closely set text takes the lines above and below too. Between two lines the upper one is meant (an underline). Several lines painted, one drag across lines, a bar down the margin and, where circling reads text, a loop each have their own reading. English and other spaced text snaps to whole words; Chinese and Japanese go by character, and a word is only completed with a character the pen touched. In Latin text Vision's box "per character" is the box of the whole word (a URL is one word), so the picker shares it out by glyph width. `BrushIntentTests` draws shaky strokes on known pages; change the rules only with it.
- **Reading While Drawing**: Text around the pen is read as soon as it moves, and the words it would take are marked live, so lifting the pen has nothing to wait for (~15 ms). Keep the region small (`readingRegion`): Vision needs ~10 ms per line and loses lines in strips wider than ~2000 pt. On a screen without Retina the region is doubled first, or most small lines in a wide strip are missed. Other OCR services use the same on-device lines and get only the picked text (`cutOut`), not its neighbours.
- **One-Time Model Compile**: macOS compiles a text model per kind of request (with and without language correction, and with tables) once per app build and OS version, 12 to 14s each on M5. Compiles that overlap **all fail** with `CRImageReaderError`, even in separate processes, and one capture starts several recognitions at once. `VisionHelperClient` therefore runs each kind alone until it has worked once (`firstRun`), and `compileModels` does these compiles in the background 3s after launch. The model cache belongs to the executable name: running tests from two checkouts at once makes them evict each other and fail.

### 3.5 Shell `$PATH`, CLI Sandboxing, and `.paio` Plugin Security

- **Preventing `SIGTTOU` Hangs** (`LoginShellPathResolver.swift`): Spawning `zsh -ilc` from a background process hangs on `SIGTTOU` because interactive job control (`monitor`) fights over terminal process groups. Always pass `+o monitor` and `DISABLE_AUTO_UPDATE=true` (~0.21s resolution including `pnpm`, `mise`, `~/.local/bin`).
- **Which AI Gets It**: "Command line first" means first, not only: with no CLI and no connected API the AI app on this Mac is simply used, without a warning (`AppSettings.defaultAIRoute`). A local model needs no key and is therefore always listed as ready, even when nothing runs there, so it is never picked automatically (`isUnchosenLocalModel`). The welcome guide only names the AI that will be used; choosing another is left to Settings.
- **Handing Over to a Desktop AI** goes through the clipboard. What the user had there comes back once the content has arrived, unless it is still needed for a manual ⌘V, or something new was copied meanwhile (`DesktopAppAIRunner.restoreClipboard`). The fixed wait after ⌘N stays: polling for the input box right away finds the one of the old chat.
- **CLI Start-Up Is Not the Bottleneck**: `claude -p` is ready in ~0.1 s (2 to 3 s only when its 340 MB binary is not in the disk cache) and the first words come after ~1.1 s; a process kept open for follow-ups would save ~0.4 s. The waiting line therefore names who is awaited and counts the seconds instead.
- **Claude Code & Codex CLI Isolation** (`AIRunners.swift`):
  - Prompts are always piped via **`stdin`** (`CLIAIRunner.promptStdin`), never appended to `argv` (variadic flags like `--tools`, `--allowedTools`, and `-i` swallow trailing positional arguments).
  - `claude` text mode runs in an empty temp directory with `claude -p --restricted --tools ""`. Vision mode stages only `capture.png` in that temp directory and passes `--restricted --tools "Read" --allowedTools "Read"`.
  - `codex` runs `codex exec --json -o <file> --ephemeral --skip-git-repo-check --ignore-user-config -s read-only [-i capture.png]`, labeled clearly in the UI as a read-only tool agent.
- **Plugin & Import Security Boundaries** (`PluginEngine.swift`, `PluginSecurity.swift`, `AppSettings.swift`):
  - Because macOS attributes child-process TCC access to the responsible host app (`PopAllInOne`), `PluginParser.parseForSelectionInstall` **blocks direct selection-based installation of script plugins** (`shell`, `python`, `applescript`, `javascript`, and `ai` with `command`), opening them in the Plugins source sheet instead.
  - **Every plugin from every source** (workshop, `.paio` file, selection, backup import, iCloud sync, or `popagent`) must pass through `PluginReviewWindowController` showing full source code and plain-language capability warnings before saving.
  - Script plugins execute strictly via `PluginSandbox.wrap` (`/usr/bin/sandbox-exec`), denying all access by default and opening only declared `network` (IP + mDNSResponder only, no Unix sockets), `localhost`, single ports, `files` (user-visible folders only; dotfiles and `~/Library` stay blocked) or single folders that pass `PluginFolder`, for reading unless written as `write:`. Only user-approved `permissions: full` runs unsandboxed.
  - **What another program runs later is never writable**: folders on `PATH`, version managers and shell or editor settings (`PluginFolder.startsPrograms`) are denied last in the profile, whatever the permissions say. So are the settings, hooks, skills and programs in another program's own folder (`startsCommands`), such as `~/.codex/config.toml`. No folder on the way to them can be moved away or replaced by a link. The user's temp folder is closed too, except for names nobody can guess: Apple's developer tools keep a cache there that decides which `git` and `python3` start.
  - Seatbelt traps, each found the hard way: an `allow` for `file-read*` does not override a `deny` for `file-read-data`; its regular expressions have no `{10}`; a sandboxed process cannot start another sandbox; and a folder that a plugin may write can be renamed and replaced by a link, so `$TMPDIR` and `$POP_DATA` themselves are not writable. The clipboard service is closed as well, so once the user has changed keyboard layouts, `osascript` writes system log lines about them to its error output; `PluginRunner` leaves those out.
  - **Nothing in a file is guessed or skipped.** The parser refuses unknown fields, unknown permissions, unused options and unfilled placeholders, all at once and with line numbers. An AI wrote the file and will correct it; a field that silently does nothing would never be noticed.
  - **A part of a result is never a result**: more than 1 MB of output, a timeout or an exit code other than 0 means that nothing is replaced or copied. The script's input comes from a file, not a pipe: with a pipe, a script that ignores more than 64 KB of input ended the app through `SIGPIPE`.
  - **A badge (`output: badge`) runs without a click**, so it sees every selection, passwords too. It therefore gets the text and nothing else: the parser refuses `permissions`, `ask`, `timeout` and secrets, `$POP_DATA` is its work folder, which is gone after the run, and `PluginSandbox` closes the names in the user's temp folder that other scripts may use. Otherwise it could collect selections for a later version, or another plugin, that has network access. It is no action (`buildAllConfigurableActions` leaves it out), ends with the bar, and is added after everything else on it, so that no button moves (`AppCoordinator.runBadges`).
  - **`pop` is the only way back into the app** (`PluginRequests.swift`): one Unix socket in the run's own folder. `status` needs nothing, `ask` needs `permissions: ai` (5 per run) and `open` needs `links` (3 per run, `http` and `https` only). `ask` goes to the default AI after the same question about keys and passwords, and never to a plugin the user did not make the default. A `provides: ai` plugin cannot ask, or it might ask itself.
  - **A `command` program is held to every rule for scripts** (`isScriptPlugin`). No shell runs it: `PluginCommand` splits the line, the prompt is one argument or stdin, and interpreters are refused because their code would escape the checks that read scripts. Never add the user's shell environment to it.
  - **A plugin that answers prompts** (`command`, or a script with `provides: ai`) goes through the same AI route as every other AI, so the question about keys and passwords comes first and `POP_TEXT` is the masked text. The app never picks it by itself. The user can make it the default (`AppSettings.defaultPluginAI`); if it is then missing, that is an error and not a reason to send the text to another AI. It stays the default after an update only if its access and its program stay the same (`canReplaceDefaultAI`). Its source is compared before every turn.
  - `POP_SESSION_ID` stays the same only while a conversation simply goes on. After an error, a retry or an answer from another AI, a new session starts at turn 1 with everything said so far, because the program's own memory would no longer match what the user sees.
  - **Plugins are written by an AI, outside the app.** The app only copies the instructions and takes the answer from the clipboard; it sends nothing. A test uses the app's runner with option values and a data folder of its own, so a new version never gets the saved keys before it is installed. A test of a plugin with `permissions: full` that is not the installed source asks first, because it runs without a sandbox.
  - **macOS has no Python.** `/usr/bin/python3` only opens an installer, so official plugins use JavaScript for Automation or shell (`OfficialPluginTests` refuses `python`), and a Python plugin gets a message that says how to install it.
  - **The Keychain stays shut in the sandbox.** Rust programs (Codex) ask it for root certificates and fail to connect, so sandboxed plugins get `SSL_CERT_FILE=/etc/ssl/cert.pem`. Do not open `com.apple.SecurityServer` for this.
  - **Option values** are in `Plugins/options.json`, secrets only in the Keychain. Neither is exported or synced. Anyone can reuse an `id`, so the review window asks whether a new version may keep them together with `$POP_DATA`. The box is ticked for the user's own edits, and there is no question when both versions are signed.
  - **Pictures and links a plugin leaves behind** are read outside the sandbox, so `$POP_OUTPUT_IMAGE` must be a regular file, never a symlink.
  - **Only approved sources are loaded** (`PluginStore.reload`). `Plugins/approved.json` holds the hash of every source the user approved, written by `saveApprovedPlugin` alone. A file that another program, such as an AI agent, puts into the folder or changes waits on the Plugins page for a review, and one that no longer parses is listed there with its mistake. A signature is no substitute: whoever changes a signed file can delete the signature too. The first start with this list trusts what is there. It is a plain file, like `settings.json`, so it stops mistakes and shortcuts, not malware written for this app.
  - Official review signatures (`--- signature <base64 Ed25519>`) are verified offline against `PluginSignature.officialPublicKeys`; any tampered or untrusted signature is rejected at both `PluginPackageIO.parse` and `PluginStore.saveApprovedPlugin`.
  - Importing external JSON backups (`AppSettings.applyImportedSettings`) automatically disables executable CLI providers pending manual re-approval and re-keys Keychain credential IDs whenever a provider's endpoint host differs from the local configuration.
- **Fail-Closed Screenshot Redaction**: `ImageAnnotationRenderer.render` throws immediately if any CoreImage filter or graphics context fails, never falling back to the unredacted image. The card is hidden and its actions stay locked (`RecentCapturesStore.redactionEditingURL`) while `ImageAnnotationEditor` has its image open. The renderer draws mosaics first, then masks, then the other marks: a mosaic is made from the original, so drawn later it could bring back what a mask covers.

- **Opening a Folder** (`FolderOpener.swift`, on Windows `FolderOpeners.cs`): a selected path, or what is selected in Finder or File Explorer when the user summons the bar with the keyboard.
  - It starts only from a click. The tool gets the folder and nothing else: no prompt and no flag that skips its own questions. `popagent` has no way to it.
  - Nothing is written into the folder. The Mac's script for a command line agent lives in a temporary folder and stops when `cd` fails, so an agent never starts in the wrong place.
  - Command line agents are the enabled ones from the settings, so a backup from elsewhere, which disables them, cannot put a program of its own into this menu. The user's own CLI entries are made for one prompt and are not offered.
  - A path goes into a link fully percent-encoded (`claude://code/new?folder=`, `codex://threads/new?path=`, `warp://action/new_window?path=`).
  - The tool picked last becomes the default. That is a habit of this computer: it is in no backup and is not synced.

### 3.6 UI Performance, Design Tokens, and Window Lifecycle

- **Long Settings Stay Folded**: a feature with a master switch shows only that switch; its details open with a button in the same row and are folded again on the next visit. Whatever needs the user (locked vault, paused sync, plugins to review) is never folded away. Help and troubleshooting live in About, not General.
- **Frameless Sidebar Settings Window**: Do **not** replace the custom `HStack` sidebar in `SettingsWindow.swift` with `NavigationSplitView + List` (which renders unselected rows upside-down inside manual `NSWindow` instances on macOS 27). Closing Settings or the menu bar popover releases `contentViewController` immediately so hidden SwiftUI trees consume zero background CPU.
- **Titled Windows**: right after `contentViewController` is set, a window measures 0 × 0. Call `setContentSize` before `center()`, or its corner lands in the middle of the screen. With `.fullSizeContentView`, also set `safeAreaRegions = []` on the hosting controller, or the title bar pushes the buttons to the bottom edge.
- **Reusable Action Bar & Non-Activating Panels**: Mouse selection reuses a single `reusableCapsulePanel` (`orderFrontRegardless`) guarded by `presentationEpoch`. Transient panels inherit `FloatingTransientPanel` (`allowsToolTipsWhenApplicationIsInactive = true` and `CGRect.shifted(into:)` bottom-edge clamping).
- **System Menus over Full-Screen Apps**: While a standard window (Settings, onboarding, plugin review) gives the app a Dock icon (`.regular`), macOS shows its `NSMenu`s only on desktops, never on another app's full-screen space; panels are not affected, and setting `collectionBehavior` on the menu's window does not help. `PopAllInOneAppDelegate.observeMenus` therefore turns the app `.accessory` while a menu is open there, and only there: on a desktop the same switch sometimes closes the menu.
- **Motion** (`WindowMotion.swift`, durations in `PopMotion`): every borderless window is a `FadingPanel`. Opening and closing are Core Animation on the content layer, so the render server plays them even while the main thread builds the next view. A closed panel is closed at once for everybody else: `isVisible` is false, clicks go through, and it gives up the keyboard before it fades, because writing into a selection needs the source app's focus. Never delay `orderOut` for an animation. Let content go with `orderOutReleasingContent()`, not by setting `contentView = nil`, which blanks the fade. Panels with `isLeaving` are left out of screenshots. `NSWindow.animationBehavior` is no substitute (its fade cannot be interrupted), except `.none`, which turns the fade off, and for titled windows, where the system's own is used. Settings pages use `PageEntrance`, not a SwiftUI transition, which would lay out both pages. The welcome guide has only four light pages, so it keeps them all and moves them (`PopMotion.pageTurn`); its demos show one still moment with Reduce Motion. Reduce Motion turns all of it off.
- **Answer to a Click** (`BarPulse.swift`): a pressed button of the Action Bar sends light over the whole bar, because the pointer covers the button itself, and its icon becomes a tick once the action is done. The action never waits for this: the bar is closed at once, and `FadingPanel` only keeps its picture longer (`keepPicture`). There is no list of actions, so plugins and the user's own prompts need nothing extra. An action that takes a moment calls `awaitSuccess(of:)` when it begins, and every success goes through `succeed(_:_:)`: a tick while the bar can be seen (0.6 s at most, when the strip of a slow script comes up), else the toast. Pass `tellsMore` when the message holds the result or a place. Never call `succeed` for something that was only sent or opened, and never tick a failure; those have their toast or window. An action from a menu counts for the button that opened it (`pulse.press`). Reduce Motion leaves the tint and the tick, which then do not move. `BAR_PULSE=<folder> swift test --filter BarPulseTests/testPictures` makes a picture of every frame.
- **Brush Motion**: what `BrushStrokeDrawingView` draws (marks, darkness, handles, window frame) follows its goal in `follow(_:)`, by elapsed time and not per frame, so 60 and 120 Hz look the same. Set the goal; never draw it directly. One line can have several marks (labels, columns): `glide` must lead each to its own goal, or the mark and its handle stay behind the place that can be dragged and the display link never stops. A frame costs ~2 ms, and the display link stops when nothing moves.
- **Place of the Action Bar**: `BarPlacement` holds the rules, all pure functions. Where the user dragged the bar (`AppSettings.barPlacements`, by website or app, this Mac only) it stays, unless that is off the screen. Everywhere else it keeps clear of an app's own selection popup, in three looks. (1) At mouse up, in the 25 ms pause before the text is read: the page's own buttons (`pageBefore`), which also wakes a sleeping page. (2) While the text is analysed (`firstPopupLook`), so the bar is clear from its first frame. Never show it first and move it then: it fades in within 0.2 s, and a jump in the middle looks like a second bar. The bar waits 30 ms at most for this, then goes by the window list alone. (3) Eight times in the second after (`keepBarClear`), for popups that come later; the bar slides once at most (`WindowSlide`, in step with the display) and never from under the pointer. A popup is a small window in front of the document (`popupWindows`, ~0.5 ms, not on the AX queue) or a button that was not there before (`popupControls`). Web pages list their visible buttons with `AXUIElementsForSearchPredicate` (1 to 3 ms, 15 ms with 130 buttons); Chromium answers it only for `AXDirectionNext`, and answers a grid of hit tests a little differently each time. Other apps are felt out with hit tests under the bar. Chrome and Edge show a page to Accessibility only after somebody has read `AXRole` of the application element, Safari after a hit test: a look at a sleeping page says nothing and the next one counts as the first. The free side is remembered in memory only, because on disk it would be a list of visited websites. Toolbars that an app draws without Accessibility are not seen; there the user drags.
- **One copy at a time**: `PopAllInOneMain` exits at once when another `PopAllInOne` process runs, from any folder, debug builds included. Two copies show two Action Bars, and each takes the other's for an app's own popup and moves below the selection. Quit the installed app before trying a build.
- **Strict Typography & Icon Scale**: Font and icon sizes >= 8pt in `Sources/**/*.swift` must belong to `[10, 11, 12, 13, 14, 15, 16, 17, 20, 22, 26, 32]` (`TypeScaleTests` enforces this). Use `PopPrimaryButtonStyle`, `PopSecondaryButtonStyle`, `PopInlineButtonStyle`, and `PopTactileButtonStyle` rather than system `.bordered` or `.plain`.
- **Icons on the Action Bar**: one color, one line width, all from Kubai. The user can change any of them in the Action Bar tab (`ActionItemEditor`), where only Kubai icons are offered so that the bar stays one set. Prompts and folders keep the picked icon in their own entry, everything else in `AppSettings.actionIcons`, which `buildAllConfigurableActions` applies; draw `ActionDescriptor.drawnIcon`, not `icon`. The icon of an app (`app:`) is a colored tile: official plugins must not use it (`OfficialPluginTests`), and the guide advises against it. Turning such a tile into a line icon by program was tried on 23 apps and left out: detailed icons become unreadable at 17 points and no check catches all of them. Redraw it by hand as an SVG.
- **Marks**: The app shows what it does with its own gestures: a selection is a tint with a bar at both ends, Screen Brush is highlighter yellow (`PopMarkedText`, `GestureStage`; `.picked`, `.brushed` and `.covered` on the website). One mark per screen. A selected row in a list gets the selection tint (accent at 0.18 to 0.2), never solid accent, which is for the primary button and switches. Accent-coloured text and icons use `.popAccent` (readable on dark), fills use `.accentColor`. The close button of a floating panel is `PopCloseButton`, top right.
- **History Index & Search**: `RecentCapturesStore` builds the display/search index off the main thread after a restore (~120ms for 2,000 items); `indexEntry` builds single entries on demand until then. Search compares folded, precomposed UTF-8 bytes (`HistoryItemIndex.matcher`), about 10x faster than `String.contains`.
- **Partial AI Translations**: `TranslationServiceRouter.translate(onPartial:)` streams AI engines into the popover (main result, comparison, back-translation) at up to ~30 updates/s. `isTranslating` stays on, so copy, replace, speak, and save wait for the full text; canceled or failed requests clear the partial text.
- **Translation Engines & Voices**: An AI engine with `linkedAPIProviderID` uses only that connection; if it is gone the engine reports it and never falls back to the default one. `trans.apple` is part of the system, so `addingAppleEngine` adds it to older settings, imports and synced configs. Engines that must be told the source language (Apple Translation, system voices) use `likelyLanguage`, not `detectLanguage`: short words are detected wrong. A system voice speaks only its own language, so never leave `utterance.voice` empty: an English voice reads Chinese as silence.
- **Translation Direction & Text**: `.auto` means `AppSettings.translationPair` (first ⇄ second language; `defaultTranslationTarget` is the stored key of the first). Pass the pair to every `translate` call. `cleanedForTranslation` joins wrapped lines of text the user only reads; an editable selection is a draft, so its breaks stay.
- **Translation Window Keys**: `AppCoordinator.handleTranslationKey` handles them before the text field does. ↩ must not reach the field: it would select everything, and the next letter would erase the original. After an edit `hasUntranslatedEdit` blocks copy, replace and save until the new text is translated. Every other engine ticked in Settings has a row under the result. A row only sends a request while it is open; opening or closing it is remembered (`TranslationProviderConfig.staysOpen`), so there is no setting for it. Changing the main engine keeps the other answers.
- **Translate and Replace**: The strip never becomes key, so the source app keeps its focus and selection. `HotKeyManager.onEscape` takes Esc from every app while the strip is up; it hangs on `replaceStripPanel` so that it is always given back.
- **Translate Image**: Recognition always runs in the Vision helper, because cloud OCR gives no positions. The whole picture is one request with a line per paragraph; if the number of lines changes, each half is asked for again. The result is a new card, and it is dropped if the original was closed or redacted meanwhile.
- **Vendored KubaiIcons**: `Vendor/kubai-icons-swift` maps uncompressed `line.json` and decodes icons lazily on demand instead of decoding all 1,450 icons up front. `Scripts/bundle_app.sh` copies `KubaiIcons_KubaiIcons.bundle` into `Contents/Resources/`.

#### AI actions

- Every AI action, "Send to", `ai` plugin and script output goes through `AppCoordinator.startAI` or `presentAskPanel`, which shows the instruction for editing (`AskQuestionSession`). Do not call `executeAIRoute` directly from a new action. Exceptions: rewriting in place, a plugin that has just asked its own question, and `settings.sendsToAIDirectly`.
- What the user sees in the field, plus the selection, is all that is sent. Never add a hidden line to a prompt.
- The AI button always does the same (`AIOperationMenu.suggestedID`): Explain for text, Explain Image for pictures. Do not relabel it by length or content.
- `{{language}}` is `settings.answerLanguage`. Use it for explanations and summaries; rewrites keep the language of the text.
- When a prompt in `CustomPromptAction.defaultPrompts` changes, add its old text to `shippedTemplates`, or users keep the old one.
- `SyncedAIConfig.desktopAIAutoSubmit` carries `sendsToAIDirectly`; 1.2.0 cannot read a config without that key.

### 3.7 External AI Agent Bridge (`popagent`)

Local AI agents talk to PopAllInOne through `Contents/MacOS/popagent` (`popagent mcp` for stdio MCP, supporting both `2026-07-28` handshake-less `server/discover` and classic `initialize`; or `popagent <tool> key=value` for CLI).

- **App-side enforcement only**: `AgentAccessService.run` checks `agentAccessEnabled` and `AgentCapability` on every request over `~/Library/Application Support/PopAllInOne/agent.sock` (`0600`, same-UID peer check, closed whenever disabled, zero network ports). Caller-supplied client names are display-only.
- **Strict two-domain scope**: Screen content (`history_search`, `history_get`, `request_capture`) and plugin management (`plugin_list`, `plugin_guide`, `plugin_check`, `plugin_test`, `plugin_save`, `plugin_delete`). Never expose API keys, settings mutation, cross-app text replacement, history deletion, running an installed plugin, or unconfirmed plugin edits.
- **The app never runs a plugin for an agent.** For `plugin_test` it only says yes or no; the plugin then runs inside `popagent` (`PluginTest.swift`), in the same sandbox but as a child of the agent, so it cannot inherit the app's Accessibility and Screen Recording access. It gets no saved keys and an empty `$POP_DATA`, and `pop` only writes down what it would do. A plugin that reads folders or uses the network needs the user's yes in an `NSAlert`: for exactly that set of permissions, for one hour, in memory only, never joined with another set. `permissions: full` is refused.
- **Unconditional privacy masking**: Text passes through `AgentPrivacy.mask` (using `ocr: true` on OCR text so dotted spellcheck underlines do not split leaked tokens) and screenshots pass through `AgentPrivacy.export` (fail-closed). `history_search` matches against post-redaction text so secrets cannot be probed via search hits. `plugin_save` rejects sources containing redaction placeholders (`[REDACTED]` / `[已遮盖]`).
- **History needs a yes, once an hour**: `settings.json` is a plain file that any program of the same user can edit, so `agentCapabilities` alone never opens history. `history_search` and `history_get` wait for `requireHistoryConsent`: one `NSAlert` for all callers (Return means no, closes itself as a no after 50 seconds, not shown again for a minute after a no). The permission lasts an hour, is kept in memory only, and ends when access is switched off or the user clicks **Stop Now**.
- **Interactive user consent**: `request_capture` opens Screen Brush and returns data only after the user clicks **Send**. `plugin_save` opens `PluginReviewWindowController`, and `plugin_delete` presents an `NSAlert` via `RunLoop.main.perform` where Return defaults to **Cancel** (`keyEquivalent = "\r"` on button 1).
- **Device-local settings**: `agentAccessEnabled` and `agentCapabilities` are excluded from JSON backup import and iCloud sync.

### 3.8 Localization Architecture (i18n, English Primary)

- **Shared Runtime (`Sources/PopAllInOneAgentWire/Localization.swift`)**:
  - `AppLanguage` (`.system`, `.english`, `.simplifiedChinese`) resolves against `Locale.preferredLanguages` in priority order and **falls back to `.english`** for all non-Chinese system locales.
  - `L(_ english: String, _ simplifiedChinese: String)` is `@inlinable` and shared across `PopAllInOneCore`, `PopAllInOne`, `popagent`, and `paio`. English is always the first argument and primary source of truth.
  - `PopLocalization.withLanguage(_:_:)` uses a `@TaskLocal` override so synchronous and `async` XCTests can deterministically assert both `.english` and `.simplifiedChinese` behavior in parallel without mutating global state.
- **Live SwiftUI Refresh & Built-in Provider Display Names**:
  - `AppSettings.appLanguage` calls `PopLocalization.setAppLanguage(_:)`, triggers `RecentCapturesStore.shared.rebuildDisplayIndex()`, and syncs across Macs via `SyncedPreferencesConfig` (encoding `.system` as `nil` for backward compatibility).
  - Top-level SwiftUI views observe `settings.appLanguage` and apply `.environment(\.locale, settings.effectiveLocale)`.
  - Persisted built-in records (`APIProviderConfig`, `OCRProviderConfig`, `TranslationProviderConfig`, `SearchEngineConfig`, `TTSProviderConfig`, `NoteTargetConfig`, `CustomPromptAction`) provide computed `.displayName` / `.displayTitle` properties that localize unmodified default names dynamically while preserving user-customized names.
- **Localized Resources & App Bundle**:
  - `PluginDeveloperGuide.markdown` automatically serves `PluginGuide.md` (English) or `PluginGuide.zh-Hans.md` (Simplified Chinese) based on `PopLocalization.current`. Both files are bundled via `Package.swift`, so that the instructions copied for an AI match the installed version and work offline. People read them on the website, which renders the same files: `##` is a group in the contents, `###` a page section, and links to `#section` are checked by `web/test`. What an AI must do is a section of the guide, not text in Swift. Verified by `PluginPackageTests` + `LocalizationTests`.
  - `Scripts/bundle_app.sh` sets `CFBundleDevelopmentRegion` to `en`, registers `en` and `zh-Hans` in `CFBundleLocalizations`, and generates localized `InfoPlist.strings` (`NSAccessibilityUsageDescription` and `NSScreenCaptureUsageDescription`) under `Contents/Resources/{en,zh-Hans}.lproj/`.

### 3.9 iCloud Sync Key and Cost

- **The sync key travels by iCloud Keychain** (`HistorySyncKeychain`), one item per key, named after its fingerprint: a Mac that starts a new vault must not overwrite the key other Macs still use. `HistoryICloudSyncEngine.dek(opening:)` picks the key that matches `vault.json`, because this Mac's own can be an old one. Until it arrives the state is `needsUnlock`, and the 25 s poll tries again.
- The app cannot ask whether the user has iCloud Keychain on, so copying the key and the passphrase stay available under Advanced.
- **A pass that finds nothing new must write nothing**: the sync folder is watched, so any write starts the next pass. Each device's tombstone file is rewritten only when its content changes (`HeavyUseTests.testSyncWritesNothingWhenNothingChanged`).
- **Records are read once**: `HistoryICloudSyncEngine.recordCache` (memory only) keeps decoded records by file name, valid while inode, size, mtime, and ctime are unchanged and the folder and key are the same. A coordinated read costs ~600us per file. Conflict versions are still checked for every file on every pass.
- **`didChangeLocal` means the visible history changes**: records beyond this Mac's item limit, or screenshots whose image is not here, do not count, otherwise every pass would reload the whole history.
- **A merge plan replaces the whole history**: if anything was captured, edited, or deleted while the pass ran (`revision` moved), `runSyncPass` discards the plan and merges again. Applying it would delete the new capture and its image.
- **Evicted image blobs still in use are not downloaded** during cleanup, so "Optimize Mac Storage" keeps working.
- **`settings.json` cannot switch encryption off**: any program of the same user can edit it. At launch `RecentCapturesStore.restore` keeps encryption on while encrypted history files are still there (turning it off in Settings rewrites them at once), and an existing encrypted cloud vault stays encrypted whatever the file says.

### 3.10 Plugin Directory: One Set of Rules, Three Machines

- **`PopAllInOnePluginKit` is the only judge of a plugin.** The app, the `paio` tool and the website all run it. The website calls `paio check --json -` (Linux build, `swift-crypto` instead of CryptoKit) and never re-implements a rule in JavaScript, so "passes on the website" and "installs in the app" cannot drift apart. Keep AppKit, CryptoKit-only APIs and Apple-only regex features out of this module; CI builds it on Linux.
- **Install link**: `popallinone://plugin?id=<id>` carries only an id. `PluginDirectory` builds the URL on `popallin.one` itself, requires a valid official signature and the same id in the file (so a redirect cannot smuggle in anything else), and then opens the normal review window. A web page can start an install but can never supply the file or skip the review.
- **Update notices** (`PluginUpdates`): the app downloads the whole public list and compares it here, so the site never learns what is installed. At most once a day, and only if app updates are checked automatically. An update is a normal install with the review window, never silent.
- **Signing**: the key is mounted only in the `signer` container (no network, unix socket). `paio sign` checks the file again before it signs. The app verifies offline, so a compromised website can hide plugins but cannot change or add one.
- **Selected text reaches scripts and programs through a file, not `Process`** (`PluginProcess.swift`): Foundation decomposes accents and Hangul (NFC to NFD) in environment values and arguments, so `zsh` reads both from files and then becomes the program.
- **One format, `paio 1`**: no compatibility with earlier drafts is kept. Version 1.2.0 ignores fields it does not know, later ones refuse them, so a plugin in `Plugins/` that uses new ones carries `minAppVersion` and is published only after that app release.
- **Icons are drawn, never run**: `PluginIcon` lets through shapes and plain attributes only. The website still shows a drawing as an `<img>` with a `data:` address, not as inline markup.

### 3.11 Releases

- The version is the newest entry in `CHANGELOG.md`, written year.month.number (`26.12.1`, no leading zeros), and the build number is the commit count; nothing else to edit. A plugin keeps its own three-part version (`1.0.0`). `release.yml` refuses a tag that is not on `main` or has no changelog entry.
- Local builds use the hardened runtime and `Resources/PopAllInOne.entitlements` as well, so anything it blocks shows up before a release. `apple-events` is the only entitlement in that file (Apple Notes and AppleScript actions).
- **iCloud Keychain needs a provisioning profile.** `bundle_app.sh` adds `keychain-access-groups` and the two identifiers it depends on only together with a profile that fits the app, the certificate and the Mac. Never add them to `PopAllInOne.entitlements`: macOS does not start an app that claims them without a profile. Local builds take any fitting profile Xcode has installed (a wildcard one will do); releases take `Resources/DeveloperID.provisionprofile`. Without a profile the app works, and the sync key is copied by hand.
- A Developer ID build has a different designated requirement from an Apple Development build. Switching between them on one Mac asks for Accessibility and Screen Recording again. This is expected.

---

## 4. Runtime File Paths & Lifecycle

- **Configuration, Plugins & Agent Socket**:
  - `~/Library/Application Support/PopAllInOne/settings.json`
  - `~/Library/Application Support/PopAllInOne/Plugins/*.paio`, `Plugins/options.json`, `Plugins/approved.json` and `Plugins/Data/<id>/` (`$POP_DATA`, deleted with the plugin)
  - `~/Library/Application Support/PopAllInOne/agent.sock` (exists only while `Allow Local AI Agents to Connect` is enabled)
  - `~/.agents/skills/popallinone/SKILL.md` and `~/.claude/skills/popallinone` (symlink)
- **Credentials**:
  - macOS Login Keychain (`Service: com.popallinone.apikeys`, `Account: <provider.id>`, with host-binding metadata).
- **History & iCloud Sync**:
  - `~/Library/Application Support/PopAllInOne/Captures/*.png` (`0700` directory, `0600` files, encrypted with `PAIOIMG1` AES-256-GCM by default; reference-counted cleanup).
  - `~/Library/Application Support/PopAllInOne/capture_history.json` / `.bak` / `.wal` (written only when retention is not `Current Session Only`).
  - `~/Library/Mobile Documents/com~apple~CloudDocs/PopAllInOne/CloudSync/` (or legacy `HistorySync/` if already initialized; stores E2EE `vault.json`, `config/*.section`, `items/`, `blobs/`, and `tombstones/`).
- **Ephemeral Subprocess Directories**:
  - `$TMPDIR/PopAllInOneCLIRun_<UUID>/` (per-invocation isolated directory deleted immediately via `defer`).

---

## 5. Common Extension Checkpoints

1. **Adding a new setting**: Add the field with a default value to `PersistedData`, decode via `decodeIfPresent` in `init(from:)`, expose an `@Published` property (`didSet { save() }`), wire `init`, `applyImportedSettings`, and `makeSnapshot`, localize UI labels with `L("...", "...")`, and add a bilingual entry to `SettingsMainView.searchIndex`.
2. **Adding a global shortcut**: Append a new case at the end of `AppShortcutAction` in `CoreModels.swift` (preserving existing `rawValue` keys and Carbon `hotKeyID` ordering) and handle it in `AppCoordinator.handleShortcut(_:)`.
3. **Adding a built-in action**: Register an `ActionDescriptor` with `L("...", "...")` titles in `ActionModels.swift` (`standardBuiltinActions`) and implement its handler in `AppCoordinator.executeAction(_:on:isFromPersistentImageCard:)`.
4. **Adding a new Smart Content type**: Extend `SmartContentDetector.swift`, add a corresponding case to `PluginContentType` in `PluginFormat.swift`, and document the `` `<type>` `` token in both `PluginGuide.md` and `PluginGuide.zh-Hans.md`.
5. **Adding a plugin field**: parse it in `PluginFormat.swift`, write it in `PluginSerializer`, add it to `PluginParser.fieldNames` and, if it changes what a plugin can reach, to `capabilities`. Document it in both guides; tests fail until you do.

## 6. Windows

The preview targets x64 and ARM64 with .NET 10, WPF and per-monitor DPI awareness. The target SDK surface starts at Windows 10 build 19041. Validate Windows 11 separately on each architecture. The Mac-specific features and shortcut differences are listed in the [README](README.md#windows-preview).

### Build and run

Use the SDK in `windows/global.json`, Python 3.9+ for packaging, and Swift for Windows with the Visual Studio C++ tools for the architecture being built. The exact CI toolchain and runner setup are in [windows.yml](.github/workflows/windows.yml). From the repository root in PowerShell, build the shared Swift parser and signature verifier first.

```powershell
Push-Location macos
swift build -c release --product paio --static-swift-stdlib -Xswiftc -Osize -Xlinker /OPT:REF -Xlinker /OPT:ICF -Xcxx -D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH
if ($LASTEXITCODE) { throw "paio build failed" }
New-Item -ItemType Directory -Force ../windows/artifacts/paio | Out-Null
Copy-Item .build/release/paio.exe ../windows/artifacts/paio/paio.exe
Pop-Location
Set-Location windows
dotnet build PopAllInOne.slnx
dotnet run --no-build --project tests/PopAllInOne.Core.Tests
dotnet run --no-build --project src/PopAllInOne.App
```

The first build restores NuGet packages and the two pinned PP-OCRv6 ONNX models, verifies both SHA-256 digests and copies the models next to the app. The core tests can also run on macOS with the native Swift `paio` from `cd macos && swift build --product paio`. Set `PAIO` to use another trusted, host-native validator for tests. Cross-compiling the WPF projects does not exercise their windows.

### Boundaries and files

- `src/PopAllInOne.Core` holds selection rules, actions, providers, brush geometry, OCR, notes, plugins, history, backups and agent permissions. `src/PopAllInOne.App` owns WPF windows, the tray, UI Automation, hooks and the coordinator. `src/popagent` runs OCR and JavaScript out of process and provides the stdio MCP server and CLI.
- `%LOCALAPPDATA%\PopAllInOne` holds settings, remembered UI choices, history, captures, reviewed plugins and plugin data. `POPALLINONE_HOME` overrides this location for isolated tests. Credentials use Windows Credential Manager. Isolating the data directory alone does not isolate the clipboard, desktop, user registry or credential store.
- Selection uses UI Automation first. Simulated copy restores the clipboard only while the app still owns it. An app that is still copying needs the clipboard once more, so everything that opens it goes through `ClipboardStore.Reading`, which waits for the app. Win+V can keep a copy. Never paste over a changed selection or into a password field. Elevated apps may deny access. Redaction blocks sharing until edits finish.
- `paio.exe` is built from `macos/Sources/PopAllInOnePluginKit`. Directory downloads require a valid signature. All installs go through source review. Jint runs isolated in a helper. Windows has no program sandbox here, so external Python or AI commands require user-reviewed `permissions: full`. Shell and AppleScript are unavailable. Agent tests never inherit saved secrets or unrestricted execution.
- Local agents are disabled by default. Use Settings › AI Agents to grant individual capabilities. `popagent.exe mcp` speaks stdio and the app listens only on a per-user named pipe. The app authorizes every request. History requires a separate expiring approval. A capture goes out only after manual selection, Send and privacy filtering. External backups never grant agent access or activate executable providers.
- Default shortcuts are Alt+Shift+S for Screen Brush, Alt+Shift+P for selected text and Alt+Shift+H for History. The installed app registers `.paio` and `popallinone://`. For example, `popallinone://settings?tab=services&sub=notes` opens an existing window or starts the app.

### Desktop tests and packaging

Use a disposable, unlocked Windows desktop. The tests synthesize real input and exercise startup registration. Quit the app first. From `windows/` run the commands below. Set `SCREENSHOTS` to a folder outside source control to retain test captures. The separate real-app suite needs Notepad, Edge and Chrome and creates temporary documents and browser profiles.

```powershell
dotnet run --no-build --project tests/PopAllInOne.App.Tests -- -class- PopAllInOne.App.Tests.SelectionInAppsTests
$env:PAIO_DESKTOP_TESTS = '1'
dotnet run --no-build --project tests/PopAllInOne.App.Tests -- -class PopAllInOne.App.Tests.SelectionInAppsTests
python tools/package.py x64
```

For ARM64 substitute `arm64` and provide ARM64 `paio.exe`. Architecture-specific files under `artifacts/paio-x64/` and `artifacts/paio-arm64/` take priority over `artifacts/paio/`. It adds the Visual C++ runtime files that the programs name, from a pinned Microsoft package, because a new Windows does not have them and GitHub's machines do. The script checks the executable architectures, helper files, models, licenses and portable archive. It writes the unsigned installer, portable ZIP, full update package, feed metadata and checksums to `artifacts/packages/win-<arch>/<version>/`. The hosted-only `tools/test_package.ps1` checks clean install, file and URL handlers, app startup, communication with both helpers, second launch, an offline upgrade between two previews, retained settings, MCP reconnection and uninstall. The Windows workflow has read-only repository permissions.

Previews do not check for updates. `--release` selects the first numeric changelog version and enables the installed build's update code. It does not sign or publish anything. Before distribution, arrange Windows signing, verify signatures, upgrade and rollback with retained user data, and validate the release feed for both architectures. Keep each full package and its matching `releases.win-<arch>.json` together on the stable GitHub release. Installed stable builds check at launch at most once a day, can apply downloaded updates on next launch and allow a manual check from About. The macOS release workflow remains separate.

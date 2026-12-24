# PopAllInOne Development Guide

Priorities, in order: staying out of the way, safety, speed, features.

Reference for contributors and coding agents. `AGENTS.md` states the bans; this file holds the design and macOS traps behind them.

## 1. Build, Test, Sign, and Logs

```bash
# Unit, localization, and security suite (0 warnings required)
swift test

# Live flows against a real front app (takes the screen for 30s; run only on request)
LIVE_FLOWS="$(mktemp -d)" swift test --filter LiveFlowTests

# Website tests (Node 26, no npm packages)
(cd web && node --test)

# Release .app bundle (helpers, Sparkle, resource bundles, icons, .lproj, Shortcuts, codesign)
./Scripts/bundle_app.sh

# Hot-restart keeping TCC grants
killall PopAllInOne 2>/dev/null || true
open dist/PopAllInOne.app

# Runtime logs (`log` is a zsh builtin, so call /usr/bin/log explicitly)
/usr/bin/log stream --level debug --predicate 'subsystem == "com.popallinone.app"'
```

`Scripts/bundle_app.sh` signs `dist/PopAllInOne.app` (`com.popallinone.app`) with a local `Apple Development` certificate, or `Developer ID Application` when `DISTRIBUTION=1` is set in `release.yml`. Real signing binds Accessibility and Screen Recording grants to the designated requirement; ad-hoc signing (`codesign -s -`) changes the CDHash every build and drops them. Newcomer build steps are in [CONTRIBUTING.md](CONTRIBUTING.md).

## 2. Repository Layout

`Package.swift` targets `macOS 14.0+`, with SwiftUI `.glassEffect` on `macOS 26+`. On Linux it builds only `paio` for `web/`.

| Folder / Module | Responsibility |
| --- | --- |
| `Sources/PopAllInOne/` | App entry (`PopAllInOneApp.swift`), menu bar popover, `popallinone://` router, Shortcuts (`ShortcutIntents.swift`) |
| `Sources/PopAllInOneCore/Coordinator/` | `AppCoordinator.swift`: selection flow, smart slot, panels, toasts, replacement |
| `Sources/PopAllInOneCore/Models/` | `CoreModels.swift`: enums, `AppShortcutAction`, `AppRule`, `CapturePayload`, configs |
| `Sources/PopAllInOneCore/Actions/` | Built-in actions (`ActionModels.swift`), text transforms, `SpellingSuggestion`, `RewriteReview` |
| `Sources/PopAllInOneCore/Storage/` | Settings JSON, Keychain, encrypted WAL history, `RecentCapturesStore`, iCloud sync (`ConfigICloudSyncEngine`, `HistoryICloudSyncEngine`) |
| `Sources/PopAllInOneCore/Services/` | Input/AX monitors, hotkeys, shell PATH, provider routers (OCR, translation, search, TTS, notes, `Defuddle/` web clipping), detectors, `AgentAccess`, `ShortcutActions`, Sparkle updater |
| `Sources/PopAllInOneCore/Brush/` | Screen Brush overlay, stroke classifier, `StrokeTextPicker`, Vision client/OCR, `SensitiveImageDetector` |
| `Sources/PopAllInOneCore/AI/` | Smart-slot intent recognizer and AI runners (Desktop App, CLI, SSE API) |
| `Sources/PopAllInOneCore/Plugins/` | Plugin store/runner (`PluginEngine.swift`), `PluginSandbox.swift`, directory install/updates (`PluginDirectory.swift`), `PluginGuide*.md` |
| `Sources/PopAllInOneCore/UI/Theme/` | Design tokens and Markdown (`PopDesignSystem.swift`), surfaces (`NativeGlassStyling.swift`), motion (`WindowMotion.swift`) |
| `Sources/PopAllInOneCore/UI/Panels/` | Action Bar and cards (`CapsuleAndCardsViews.swift`, holds `ImageAnnotationRenderer`), `BarPlacement.swift`, `ChannelHoverMenu.swift`, translation, ask, search, speech, annotation, history, streaming, agent prompt, plugin review (`PluginReviewWindow.swift`) |
| `Sources/PopAllInOneCore/UI/Settings/` | Frameless 10-tab Settings (`SettingsWindow.swift`), `GestureStage.swift`, iCloud sync card, Plugin Workshop, provider hub |
| `Sources/PopAllInOneCore/UI/MenuBar/`, `Icons/`, `Onboarding/` | Menu bar popover, `PopIconView.swift`, welcome guide |
| `Sources/PopAllInOneVisionWire/` | Foundation-only Vision wire format (`VisionHelperWire.swift`) so `PopAllInOneCore` never links `Vision.framework` |
| `Sources/PopAllInOneVision/`, `PopAllInOneVisionHelper/` | Apple Vision runner and short-lived helper binary in `Contents/MacOS/` (see 3.4) |
| `Sources/PopAllInOneAgentWire/`, `PopAgentTool/` | Shared i18n (`Localization.swift`), agent schemas/socket (`AgentWire.swift`), `popagent` MCP/CLI helper in `Contents/MacOS/` (see 3.7) |
| `Sources/PopAllInOnePluginKit/`, `PopPluginTool/` | Foundation-only `.paio` format (`PluginFormat.swift`, `PluginContentType`), linter and Ed25519 signing (`PluginSecurity.swift`), `paio` CLI; also builds on Linux (see 3.10) |
| `Vendor/kubai-icons-swift/` | Cut-down KubaiIcons 0.24.2: static outline icons only, `KubaiLineIcon.swift`, memory-mapped `Resources/line.json` shared with `web/html.js` |
| `Plugins/`, `Tests/PopAllInOneTests/` | Official `.paio` plugins (tested in the real sandbox by `OfficialPluginTests`) and XCTest suite |
| `Scripts/`, `Resources/`, `.github/workflows/` | `bundle_app.sh`, `make_dmg.sh`, icon generators, release secret scripts, `PopAllInOne.entitlements`, `ci.yml`, `release.yml` |
| `web/` | `popallin.one` site, plugin directory, and review app: Node 26, no npm packages, no build step (see 3.10, `web/README.md`) |

## 3. Architecture and macOS Invariants

### 3.1 Global Mouse Monitoring

- **No `.listenOnly` `CGEventTap` with `.keyDown`**: Before permissions are granted on macOS 15+, a `.listenOnly` tap returns a dead Mach port left `enabled=false` by WindowServer instead of `nil`. Including `.keyDown` also triggers Input Monitoring TCC checks, breaking selection even after Accessibility is granted.
- **Mouse monitors (`GlobalInputMonitor.swift`)**: Use `NSEvent.addGlobalMonitorForEvents` and `addLocalMonitorForEvents` for mouse and scroll events. They need no Input Monitoring permission, work from launch, and never time out in WindowServer. Local monitoring covers our own ordinary windows; `isPointInsideIgnoredPopWindow` skips floating panels and Settings.
- **Key dismiss**: Attach `.keyDown` in `refreshKeyMonitorIfTrusted()` only after `AXIsProcessTrusted()` is true. `handleGlobalKeyDown` skips our own synthetic keys (`eventSourceUnixProcessID == getpid()`) so a `⌘C` fallback does not cancel its own capture.

### 3.2 Accessibility Extraction

- **Serial queue and timeout (`AXService.swift`)**: Run all `AXUIElement` calls on `com.popallinone.ax.serial` with `AXUIElementSetMessagingTimeout` (`0.15s`) so a stopped (`SIGSTOP`) app never blocks the main thread.
- **Never query our own process via AX (`copyElement`, `ownWindowPayload`)**: HIServices answers self-requests on the calling thread, running SwiftUI accessibility off the main thread and crashing or deadlocking. Target the underlying app when our window covers the point; read our own windows on the main thread via `readOwnWindowSelection()`.
- **Never reject `"AXWindow"` or `"AXToolbar"`**: Keep `rejectedInteractiveControlRoles` limited to scrollbars, sliders, splitters, menus, and window buttons. Unawakened Chromium/Electron apps and edge drags report `"AXWindow"`, which would abort before wakeup or fallback.
- **Bounds and scroll filter**: `mouseDown` snapshots window bounds off the main thread via `CGWindowListCopyWindowInfo`, avoiding AX IPC. `GlobalInputMonitor` filters trackpad `momentumPhase` and micro-scroll jitter on release.
- **Tier 1 (direct AX)**: Walk `kAXParentAttribute` from hit, mouse-down hit, and focus to read `kAXSelectedTextAttribute`, `kAXSelectedTextRange(s)` + `kAXStringForRangeParameterizedAttribute`, and WebKit `AXSelectedTextMarkerRange` + `AXStringForTextMarkerRange`.
- **Tier 2 (Electron/CEF wakeup)**: Set `AXManualAccessibility = true` on Electron/CEF apps, then re-run `AXUIElementCopyElementAtPosition` to hit the materialized DOM node.
- **Tier 3 (guarded `⌘C` / `AXPress` fallback)**: Never skip Tier 3 on a stale `kAXEnabledAttribute == false` on an unopened Edit > Copy item. Block it in secure fields, terminals, password managers, remote/VM clients (`remoteOrVMBundlePrefixes`), `ConcealedType` or remote clipboards, and snapshots over 16 MB. Send `⌘C` via `CGEventSource(stateID: .privateState)` and restore the snapshot tagged `AutoGeneratedType` and `TransientType`. For late writes (up to 1s after the 216ms poll), `watchForLateCopy` restores the clipboard unless the user clicked or typed.

### 3.3 Safe In-Place Replacement

- **Origin check (`AXService.shared.safelyReplaceOriginalSelection(token:with:)`)**: Every selection stores a `SelectionOriginToken` (`pid`, focused `AXUIElement`, `selectedRange`, `originalText`). Replacement checks on the AX queue that focused element, range, and `kAXSelectedTextAttribute` match, then writes via `AXUIElementSetAttributeValue`.
- **No blind `⌘V`**: If direct write is unsupported, synthesize `⌘V` only when the source PID is still frontmost and focused element, range, and text match. Otherwise copy to the clipboard and show a manual-paste toast.
- **In-place AI (`rewriteInPlace`, `translateAndReplace`)**: Offered only for editable selections and in-app AI routes. If `RewriteReview.factChanges` finds added or dropped numbers, dates, or links, or the input holds a secret, open the result panel instead of writing back unseen.
- **Spelling, formatted copy, and website rules**: `SpellingSuggestion` stays silent unless sure (lowercase ASCII words, wrong in `en`/`en_GB` and user languages, never in editors or terminals). `AXService.copyKeepingFormat` sends a real `⌘C` and keeps it only if the text matches; otherwise it writes plain text. Website rules use `AppRule` id `website:<host>`, and the browser URL is read only when at least one website rule exists.

### 3.4 Screen Brush, Vision Helper, and Coordinates

- **Carbon hotkeys (`HotKeyManager.swift`)**: Bind to `GetEventDispatcherTarget()`, not `GetApplicationEventTarget()`, so hotkeys fire for a background `.accessory` app without typing Option characters. Only three shortcuts have defaults: `⌥S` (Screen Brush), `⌥⌘P` (Show Action Bar), and `⌥H` (Toggle History). "Circle Screenshot" (`forceScreenshot`) and "Highlight Text" (`forceOCR`) have none until the user sets one.
- **`CGPreflightScreenCaptureAccess()` cache trap**: macOS caches `false` per process even after Screen Recording is enabled. `BrushOverlayController.beginBrushSession` never blocks on it; it shows the overlay and queries `SCShareableContent.excludingDesktopWindows` live (excluding our floating windows), prompting only on error.
- **A stroke in progress**: Once the mouse button is down, releasing the hotkey does not cancel; lifting the button ends the stroke. `Esc`, a right click or `⌥S` again cancels before drawing. A highlight that finds no text becomes a screenshot card of that area.
- **Four coordinate systems**:
  1. AppKit screen: bottom-left of primary display, Y up.
  2. Quartz / `CGEvent` / `AXBounds`: top-left of primary display, Y down (`cgY = primaryHeight - appKitY`; rects: `appKitY = primaryHeight - cgRect.origin.y - cgRect.height`).
  3. `ScreenCaptureKit` `CGImage` pixels: top-left of captured display, scaled by `backingScaleFactor` (`px = vx * scaleX`, `py = (screen.height - vy) * scaleY`).
  4. Apple `Vision` normalized `[0, 1]`: bottom-left of input ROI (`x = box.minX * roiW`, `y = (1.0 - box.maxY) * roiH`).
- **Out-of-process Vision (`PopAllInOneVisionHelper`)**: Running Vision in the main process pins 60 to 100 MB of Espresso weights permanently, and sharing `com.apple.e5rt.e5bundlecache` across two binaries triggers repeated recompiles. Never `import Vision` in `PopAllInOneCore`. `VisionHelperClient` pipes JSON header + raw BGRA to `stdin` and reads JSON from `stdout`; the helper exits after one request. `dropPrewarmed()` closes `stdin` instead of `SIGKILL` so a first-run compile can finish.
- **One-time model compile**: macOS compiles each text model variant (language correction on/off, tables) once per build and OS version. Overlapping compiles fail with `CRImageReaderError` even across processes, so `VisionHelperClient` serializes each variant behind `firstRun` until it works once, and `compileModels` runs them 3s after launch. Because the cache is keyed by executable name, running tests from two checkouts at once evicts each other's cache.
- **Tables**: `recognizeAllText(tables: true)` (macOS 26+) runs `RecognizeDocumentsRequest` after `VNRecognizeTextRequest`, never concurrently. Only its tables replace overlapping lines (tab-separated rows); `automaticallyDetectLanguage` stays `false` because detection misreads `¥` and `"` in mixed CJK/English tables.
- **Stroke picking (`StrokeTextPicker`)**: Choose lines first, then words; never grab every character near the brush, which pulls in adjacent lines. Between two lines, pick the upper one (underline). Latin snaps to words and splits Vision's word boxes by glyph width; CJK goes by character. Change picking rules only with `BrushIntentTests`.
- **Live reading and cloud OCR (`VisionOCRService.swift`)**: Keep `readingRegion` bounded because Vision drops lines in strips wider than ~2000 pt. Upscale 2x on non-Retina displays so small lines are not missed. Cloud OCR receives only `cutOut` of the picked rects.

### 3.5 Shell PATH, AI Routes, Plugins, and Redaction

- **Shell PATH (`LoginShellPathResolver.swift`)**: Background `zsh -ilc` hangs on `SIGTTOU` fighting over terminal job control. Always pass `+o monitor` and `DISABLE_AUTO_UPDATE=true`.
- **AI routing and desktop handoff**: `AppSettings.defaultAIRoute` treats "CLI first" as a preference and falls back to API or an installed desktop AI app without warning. Local loopback models need no key and stay out of automatic fallback (`isUnchosenLocalModel`). `DesktopAppAIRunner` uses the clipboard, keeps the fixed delay after `⌘N` (polling immediately hits the old chat box), and restores the clipboard (`restoreClipboard`) unless manual `⌘V` is needed or the clipboard changed.
- **CLI isolation (`AIRunners.swift`)**: Pipe prompts on `stdin` (`CLIAIRunner.promptStdin`), never trailing `argv`, because variadic flags (`--tools`, `--allowedTools`, `-i`) swallow positional arguments. `claude` runs in an empty temp dir (`PopAllInOneCLIRun_<UUID>`) with `claude -p --restricted --tools ""` (or `--tools Read --allowedTools Read` with only `capture.png` for vision). `codex` runs `codex exec --ephemeral --skip-git-repo-check --ignore-user-config --json -s read-only -o <file> [-i capture.png]`.
- **Plugin install gates**: Child processes inherit PopAllInOne's TCC grants, so `PluginParser.parseForSelectionInstall` blocks selection install of script plugins (`shell`, `python`, `applescript`, `javascript`) and opens them in Plugins. Every plugin from any source must pass `PluginReviewWindowController` with full source and capability summary before saving.
- **Plugin sandbox**: Script plugins run in `$TMPDIR/PopPluginExec_<UUID>/` (30s timeout, 1 MB cap) via `PluginSandbox.wrap` (`Sources/PopAllInOneCore/Plugins/PluginSandbox.swift`, `/usr/bin/sandbox-exec`). Default deny opens only declared `network` (IP + `mDNSResponder`, no Unix sockets) or `files` (user-visible folders and `/Volumes`, never dotfiles or `~/Library`). Only user-approved `permissions: full` runs unsandboxed.
- **Signatures and backup import**: `PluginSignature.officialPublicKeys` (`Sources/PopAllInOnePluginKit/PluginSecurity.swift`) verifies `--- signature <base64 Ed25519>` offline; invalid signatures fail in `PluginPackageIO.parse` and `PluginStore.saveApprovedPlugin`. `AppSettings.applyImportedSettings` disables all CLI providers and re-keys Keychain credential IDs whenever a provider's host changed.
- **Fail-closed redaction**: `ImageAnnotationRenderer.render` (`UI/Panels/CapsuleAndCardsViews.swift`) throws on any CoreImage filter or context error and never returns an unredacted image. While `ImageAnnotationEditor` is open, `RecentCapturesStore.redactionEditingURL` locks the card against drag, export, sync, and `popagent`. Draw mosaics before opaque masks: mosaics sample the original image and would expose covered pixels if drawn later.

### 3.6 UI, Motion, Translation, and Icons

- **Folded settings**: Master-switched features show only the switch until expanded and fold again on the next visit. Items needing user action (locked vault, paused sync, plugins to review) stay visible.
- **Frameless Settings (`SettingsWindow.swift`)**: Keep the custom `HStack` sidebar. `NavigationSplitView + List` renders unselected rows upside-down in manual `NSWindow` instances on macOS 27. Closing Settings or the menu bar popover clears `contentViewController` so hidden SwiftUI trees stop observing stores.
- **Reusable bar and panels**: Mouse selection reuses `reusableCapsulePanel` (`orderFrontRegardless`) guarded by `presentationEpoch`. Transient panels inherit `FloatingTransientPanel` (`allowsToolTipsWhenApplicationIsInactive = true`, `CGRect.shifted(into:)`).
- **Motion (`WindowMotion.swift`, `PopMotion`)**: Borderless panels subclass `FadingPanel` (Core Animation on the content layer). Closing sets `isVisible` false, ignores clicks, and returns focus immediately for writeback; never delay `orderOut` for animation. Release content via `orderOutReleasingContent()`, not `contentView = nil` (which blanks the fade), and exclude `isLeaving` panels from screenshots. Settings tabs use `PageEntrance`, not SwiftUI transitions. Reduce Motion turns motion off.
- **Brush motion (`BrushOverlayController.swift`)**: `follow(_:)` steps marks, dim, handles, and window frame by elapsed time so 60 and 120 Hz match. Set goals instead of drawing directly; `glide` pairs each mark on multi-column lines with its own goal so the display link stops.
- **Action Bar placement (`BarPlacement.swift`, `AppCoordinator.keepBarClear`)**: User-dragged placements (`AppSettings.barPlacements`, local only) stay put when on-screen. Otherwise `keepBarClear` checks for an app popup for ~1s via window list and `AXService.popupTraces` (AX queue, 80ms cap). Chrome and Edge expose pages to AX only after reading the app's `AXRole`, so the first look triggers that and waits; if the page never wakes, buttons are ignored. The bar moves at most once, never from under the pointer, and learned free sides stay in memory only so visited sites are not stored.
- **Type scale**: Font and icon sizes `>= 8pt` in `Sources/**/*.swift` must belong to `[10, 11, 12, 13, 14, 15, 16, 17, 20, 22, 26, 32]` (`TypeScaleTests`). Use `PopPrimaryButtonStyle`, `PopSecondaryButtonStyle`, `PopInlineButtonStyle`, and `PopTactileButtonStyle` instead of system `.bordered` or `.plain`.
- **Smart slot (`AppCoordinator.buildOrderedActions`)**: The user's first actions keep their place, one slot changes with the content, Ask AI comes last before `•••`. The bar never waits for the network: `AIActionRecognizer` may only change the slot afterwards.
- **Permissions**: Ask when a feature first needs one: Accessibility at first launch, Screen Recording at the first stroke, Automation at the first save to Apple Notes.
- **Marks and colors (`PopDesignSystem.swift`)**: Show at most one gesture mark (`PopMarkedText`, `GestureStage`) per screen. Selected rows use accent tint (`0.18` to `0.2`), never solid accent. Accent text and icons use `.popAccent`; fills use `.accentColor`. Floating panels close via `PopCloseButton` at top right.
- **History index (`RecentCapturesStore.swift`)**: Restored history indexes off the main thread while `indexEntry` builds single items on demand. Search compares folded, precomposed UTF-8 bytes via `HistoryItemIndex.matcher` (`memmem`).
- **Translation engines and speech (`ServiceProviders.swift`)**: AI engines stream via `translate(onPartial:)` while `isTranslating` blocks actions; canceled or failed calls clear partial text. Engines with `linkedAPIProviderID` report missing connections without falling back, and `addingAppleEngine` keeps `trans.apple` in older, imported, and synced configs. Pass `AppSettings.translationPair` to every `translate` call; `cleanedForTranslation` joins wrapped lines only on read-only selections.
- **Language detection and voices**: Apple Translation and system voices must use `likelyLanguage`, not `detectLanguage`, because short words misdetect. Never leave `utterance.voice` unset: an English voice speaks Chinese as silence.
- **Translation window, strip, and image translation**: `AppCoordinator.handleTranslationKey` intercepts `↩` before the text field (which otherwise selects all and lets the next key erase the text); `hasUntranslatedEdit` blocks actions until re-translated. Comparison engines (`TranslationProviderConfig.comparison`) run only when `.always` or opened and keep answers across main-engine switches. Translate and Replace (`replaceStripPanel`) never becomes key; `HotKeyManager.onEscape` owns `Esc` while it is open. `ImageTranslation.swift` runs OCR in `PopAllInOneVisionHelper` (cloud OCR lacks line bounds), sends one request per image (halving on line-count mismatch), and drops the result if the original closed or entered redaction.
- **Vendored KubaiIcons (`Vendor/kubai-icons-swift/`)**: Cut-down KubaiIcons 0.24.2: static outline icons only, one file of drawing code (`KubaiLineIcon.swift`), and `Resources/line.json` (one icon per line) mapped and decoded one icon at a time. `web/html.js` reads the same `line.json`, so there is no separate `icons.json`. `Scripts/bundle_app.sh` copies `KubaiIcons_KubaiIcons.bundle` into `Contents/Resources/`.

### 3.7 External AI Agent Bridge (`popagent`)

- **Transport and checks (`AgentAccess.swift`, `AgentWire.swift`)**: `Contents/MacOS/popagent` serves stdio MCP (`popagent mcp`: `2026-07-28` handshake-less `server/discover` and classic `initialize`) and CLI (`popagent <tool> key=value`). `AgentAccessService.run` enforces `agentAccessEnabled` and `AgentCapability` per call over `~/Library/Application Support/PopAllInOne/agent.sock` (`0600` before `listen()`, `getpeereid` same-UID check, unlinked when off, no network ports). Caller `client` names are display-only.
- **Fixed scope**: Screen content (`history_search`, `history_get`, `request_capture`) and plugins (`plugin_list`, `plugin_get`, `plugin_guide`, `plugin_save`, `plugin_delete`). Never expose API keys, settings, cross-app writeback, history deletion, plugin execution, or unconfirmed plugin edits.
- **Privacy masking**: Text passes through `AgentPrivacy.mask`, which uses `ocr: true` by default so spellcheck dotted underlines do not split secrets; `ocr: false` is passed only in `plugin_get` for raw `.paio` source. Screenshots pass through fail-closed `AgentPrivacy.export`. `history_search` re-matches post-redaction text so secrets cannot be probed via hits. `plugin_save` rejects sources with redaction placeholders (`SensitiveImageDetector.allMaskPlaceholders`).
- **Consent and local settings**: `request_capture` opens Screen Brush and returns only after confirmation. `plugin_save` opens `PluginReviewWindowController` (one dialog at a time); `plugin_delete` runs via `RunLoop.main.perform` (not main-queue dispatch behind modal alerts) with Return bound to Cancel. `agentAccessEnabled`, `agentCapabilities`, and `agentStarredOnly` stay on this Mac and are excluded from backup import and iCloud sync.

### 3.8 Localization

- **Shared runtime (`Sources/PopAllInOneAgentWire/Localization.swift`)**: `AppLanguage` (`.system`, `.english`, `.simplifiedChinese`) resolves `Locale.preferredLanguages` in order and falls back to `.english`. `L(_:_:)` is `@inlinable` and shared by the app, `popagent`, and `paio`; English is always first. `PopLocalization.withLanguage(_:_:)` uses `@TaskLocal` for deterministic sync and `async` tests.
- **Live refresh and defaults**: `AppSettings.appLanguage` calls `PopLocalization.setAppLanguage(_:)`, rebuilds `RecentCapturesStore`'s display index, and syncs via `SyncedPreferencesConfig` (`.system` encodes as `nil`). Top-level views set `.environment(\.locale, settings.effectiveLocale)`. Built-in records expose computed `.displayName` / `.displayTitle` so default names localize without overwriting custom names.
- **Bundled resources (`Scripts/bundle_app.sh`)**: `PluginDeveloperGuide.markdown` serves `PluginGuide.md` or `PluginGuide.zh-Hans.md` by `PopLocalization.current`. `bundle_app.sh` sets `CFBundleDevelopmentRegion` to `en`, registers `en` and `zh-Hans`, writes `NSScreenCaptureUsageDescription` and `NSAppleEventsUsageDescription` to `{en,zh-Hans}.lproj/InfoPlist.strings`, writes `zh-Hans.lproj/Localizable.strings` for Shortcuts, and runs `appintentsmetadataprocessor` on `ShortcutIntents.swift` alone (so it must not use other files in `PopAllInOne`).

### 3.9 iCloud History Sync

- **No writes on no-op passes**: The sync folder is watched, so any write triggers another pass. Rewrite `<deviceID>.tombstones` only when its content changes (`HeavyUseTests.testSyncWritesNothingWhenNothingChanged`).
- **Read records once**: `HistoryICloudSyncEngine.recordCache` caches decoded records in memory by filename and `FileStamp` (inode, size, mtime, ctime), scoped to folder and key. `NSFileVersion` conflicts are still checked every pass.
- **Visible changes only**: Entries past `maxItems`, or screenshots missing their local image, must not set `didChangeLocal`, or every pass reloads history.
- **Abort stale plans**: A merge replaces local history. If `RecentCapturesStore.revision` moved during `runSyncPass`, discard the plan and re-merge so new captures, edits, or deletions are not lost.
- **Keep evicted blobs evicted**: Orphan cleanup skips downloading `.icloud` placeholders for hashes still in use, preserving "Optimize Mac Storage".

### 3.10 Plugin Directory

- **One judge (`PopAllInOnePluginKit`)**: The app, `paio`, and `web/` validate plugins through `PopAllInOnePluginKit` (`web/` runs the Linux-built `paio check --json -` with `swift-crypto`). Never rewrite rules in JavaScript, and keep AppKit, CryptoKit-only APIs, and Apple-only regex features out of this module.
- **Install link (`PluginDirectory`)**: `popallinone://plugin?id=<id>` carries only an ID. The app builds the URL on `popallin.one`, requires a valid official signature and matching `id`, and opens `PluginReviewWindowController`.
- **Update notices (`PluginUpdates`)**: Downloads the full public `plugins.json` and compares locally so the site never learns what is installed. Checks at most once a day from the menu bar (when automatic app updates are on) and when the Plugins page opens (at most every 10 minutes). Updates go through the normal review dialog, never silently.
- **Isolated signing**: The Ed25519 private key lives only in the network-less `signer` container (`web/signer.js`, Unix socket). `paio sign` re-checks before signing, and the app verifies offline.
- **Text via file (`PluginEngine.swift`)**: Foundation decomposes Unicode (NFC to NFD) in `Process.environment`, silently altering accents and Hangul. Write the selection to a temp file and let `zsh` export `POP_TEXT` (`POPCLIP_TEXT`) via `zsh/mapfile` before `exec`.

### 3.11 Releases

- **Version and tags**: Version is the newest `## x.y.z` entry in `CHANGELOG.md`; build number is `git rev-list --count HEAD`. `release.yml` rejects tags not on `main` or without a changelog entry.
- **Hardened runtime and Sparkle**: Local builds use hardened runtime and `Resources/PopAllInOne.entitlements` (`apple-events` only, for Apple Notes and AppleScript) so release blocks appear early. Sparkle keys are added only when `DISTRIBUTION=1` and `Resources/sparkle-public-key.txt` exists, so local builds never auto-update.
- **Certificate switching**: Developer ID and Apple Development builds have different designated requirements; switching between them on one Mac re-prompts for Accessibility and Screen Recording.

## 4. Runtime Paths

- **Config, plugins, agent socket**: `~/Library/Application Support/PopAllInOne/settings.json`, `Plugins/*.paio`, `agent.sock` (only while `agentAccessEnabled` is true), `~/.agents/skills/popallinone/SKILL.md`, and symlink `~/.claude/skills/popallinone`.
- **Credentials**: macOS Login Keychain (`Service: com.popallinone.apikeys`, `Account: <provider.id>`, with host-binding metadata), local `HistoryIndexKey`, and iCloud sync DEK.
- **History**: `~/Library/Application Support/PopAllInOne/Captures/*.png` (`0700` dir, `0600` files, encrypted with `PAIOIMG1` AES-256-GCM by default) and `capture_history.json` / `.bak` / `.wal` (only when retention is not `Current Session Only`).
- **iCloud sync**: `~/Library/Mobile Documents/com~apple~CloudDocs/PopAllInOne/CloudSync/` (or the ubiquity container's `Documents/CloudSync/`; holds `vault.json`, `config/*.section`, `items/`, `blobs/`, `tombstones/`). Support for legacy `HistorySync/` and settings from never-released builds was removed.
- **Ephemeral subprocess dirs**: `$TMPDIR/PopAllInOneCLIRun_<UUID>/` (CLI AI runs) and `$TMPDIR/PopPluginExec_<UUID>/` (script plugin runs), both deleted on exit.

## 5. Extension Checkpoints

1. **Adding a setting**: Add the field and default to `AppSettings.PersistedData`, decode with `decodeIfPresent` in `init(from:)`, add `@Published` (`didSet { save() }`), wire `init`, `applyImportedSettings`, and `makeSnapshot`, decide in `ConfigICloudSyncEngine.swift` whether it syncs (updating its section struct, `mergeThreeWay`, and apply path if so), localize UI with `L("...", "...")`, and add a bilingual entry to `SettingsMainView.searchIndex`.
2. **Adding a global shortcut**: Append the new case at the end of `AppShortcutAction` in `CoreModels.swift` (keeping existing `rawValue` strings and Carbon `hotKeyID` order) and handle it in `AppCoordinator.handleShortcut(_:)`.
3. **Adding a built-in action**: Add an `ActionDescriptor` with `L("...", "...")` title to `ActionDescriptor.standardBuiltinActions` in `ActionModels.swift` and handle it in `AppCoordinator.executeAction(_:on:isFromPersistentImageCard:)`.
4. **Adding a Smart Content type**: Extend `SmartContentDetector.swift`, add the matching case to `PluginContentType` in `Sources/PopAllInOnePluginKit/PluginFormat.swift` and `isRecognized(in:)` in `PluginEngine.swift`, and document the token in `PluginGuide.md` and `PluginGuide.zh-Hans.md`.

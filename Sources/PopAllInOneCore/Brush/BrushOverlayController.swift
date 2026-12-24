import Foundation
import AppKit
import QuartzCore
import ScreenCaptureKit
import CoreGraphics
import PopAllInOneVisionWire

@MainActor
public final class BrushOverlayController {
    /// The image is set for a fresh screenshot: its pixels, so the card needn't read the file back.
    public var onCaptureCompleted: ((CapturePayload, NSImage?) -> Void)?
    public var onCaptureError: ((String) -> Void)?
    /// The user resized/moved a screenshot selection: (id of the payload first delivered, re-cropped payload).
    public var onCaptureAdjusted: ((UUID, CapturePayload, NSImage?) -> Void)?
    /// The user trimmed or redrew a recognised highlighter stroke: (payload shown so far, its replacement).
    public var onOCRAdjusted: ((CapturePayload, CapturePayload) -> Void)?
    /// A QR code found in a delivered screenshot file, after the card is already up.
    public var onCaptureQRDetected: ((URL, String) -> Void)?
    /// Fired whenever the overlay goes away (any path), so the result card can drop back to its normal level.
    public var onSessionEnded: (() -> Void)?
    /// Returns window IDs of PopAllInOne's own floating capsules, HUDs, and pinned cards to exclude (keeping Onboarding visible for interactive demo!).
    public var excludedOverlayWindowIDsProvider: (() -> Set<CGWindowID>)?

    private var activeSessionID: UUID?
    private var overlayWindow: BrushOverlayWindow?
    private var canvasView: BrushCanvasView?
    private var activeScreen: NSScreen?
    private var invocationMode: BrushInvocationMode = .smart
    private var isMousePenDown: Bool = false
    private var isSettlingStroke: Bool = false
    private var escKeyMonitor: Any?

    private var screenshotTask: Task<CGImage?, Error>?
    private var capturedFreezeImage: CGImage?
    private var sourceAppSnapshot: (bundleID: String?, name: String?) = (nil, nil)

    /// The last successful highlighter stroke, kept in memory only, for 「再次识别上一区域」.
    struct LastOCRRegion {
        let displayID: CGDirectDisplayID
        let screenFrame: CGRect
        let imagePixelSize: CGSize
        let imagePixelPoints: [CGPoint]
        let radiusPx: CGFloat
        let strokeScreenRect: CGRect
        /// The range was set by hand: the characters under it, no whole words.
        var exact = false
        var sourceApp: (bundleID: String?, name: String?) = (nil, nil)
    }
    private var lastOCRRegion: LastOCRRegion?
    private var isRerunningOCR = false

    /// The lines of text around the pen, read while it is still drawing. Kept for the session: the screen is frozen.
    private final class TextReading {
        /// In overlay view coordinates.
        let region: CGRect
        let task: Task<[StrokeTextPicker.Row], Error>
        var rows: [StrokeTextPicker.Row]?
        init(region: CGRect, task: Task<[StrokeTextPicker.Row], Error>) {
            self.region = region
            self.task = task
        }
    }
    private var textReading: TextReading?
    /// What is marked on the overlay, and the rows it points into, while it can still be adjusted.
    private var shownPick: (rows: [StrokeTextPicker.Row], pick: StrokeTextPicker.Pick)?
    private var draggedPick: StrokeTextPicker.Pick?

    /// Set after a screenshot (lasso / window / full screen) is delivered: the overlay stays up so the selection can be adjusted.
    private struct AdjustContext {
        let fullImage: CGImage
        let screenFrame: CGRect
        let prefix: String
        let payloadID: UUID
    }
    private var adjustContext: AdjustContext?
    private var adjustGeneration = 0
    /// Moved with the arrow keys, not cropped yet.
    private var nudgedRect: CGRect?
    /// ⌘C while a result can still be adjusted: the id of that result.
    var onCopyRequested: ((UUID) -> Void)?
    /// Set after highlighter text is delivered: the overlay keeps showing what was read so the stroke can be refined.
    private var ocrAdjustPayload: CapturePayload?

    public var isSessionActive: Bool {
        overlayWindow != nil
    }

    /// True while a delivered screenshot's selection can still be resized on the overlay.
    public var isAdjustingCapture: Bool {
        adjustContext != nil || ocrAdjustPayload != nil
    }

    /// Ends the adjust phase (e.g. the user started using the result card). No-op otherwise.
    public func finishAdjusting() {
        if isAdjustingCapture { cancelSessionAnimated() }
    }

    public init() {}

    // MARK: - Tap-Once Unified Smart Brush Lifecycle

    /// Tap shortcut once to arm Smart Brush and wait for a single stroke (smear or circle).
    /// Tapping the shortcut a second time before drawing cleanly toggles off the overlay.
    public func beginBrushSession(mode: BrushInvocationMode = .smart, triggeredByHotKey: Bool = false) {
        if overlayWindow != nil {
            if triggeredByHotKey && !isMousePenDown && !isSettlingStroke {
                cancelSessionAnimated()
            }
            return
        }

        PermissionManager.shared.refreshPermissions()

        let mousePoint = NSEvent.mouseLocation
        guard let screen = AXService.screenContaining(appKitPoint: mousePoint) else {
            return
        }

        let sessionID = UUID()
        self.activeSessionID = sessionID

        let frontApp = NSWorkspace.shared.frontmostApplication
        sourceAppSnapshot = (frontApp?.bundleIdentifier, frontApp?.localizedName)

        self.activeScreen = screen
        self.invocationMode = mode
        self.isMousePenDown = false
        self.isSettlingStroke = false
        self.capturedFreezeImage = nil

        // 1. Single-frame (<16ms) transparent overlay window with hardware-layered backdrop & AI Screen Recognition aura
        let window = BrushOverlayWindow(screen: screen)
        let canvas = makeCanvas(on: screen, mode: mode, sessionID: sessionID)
        window.contentView = canvas
        window.alphaValue = 1.0
        window.orderFrontRegardless()
        window.makeKey()
        window.makeFirstResponder(canvas)
        NSCursor.crosshair.push()
        canvas.playEntranceAnimation()

        // Ensure Escape / Space work even if another app had focus when global hotkey fired
        escKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            let keyCode = ev.keyCode
            guard keyCode == 53 || (keyCode == 49 && !ev.isARepeat) else { return }
            Task { @MainActor in
                guard let self, self.activeSessionID == sessionID else { return }
                if keyCode == 53 {
                    self.cancelSessionAnimated()
                } else {
                    self.toggleWindowPick()
                }
            }
        }

        self.overlayWindow = window
        self.canvasView = canvas
        Self.prewarmOCR(for: mode)

        // 2. Asynchronously capture clean static screen image excluding ONLY floating panels/overlays (keeping Onboarding sample visible!)
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let overlayWindowID = CGWindowID(window.windowNumber)
        var excludedIDs = excludedOverlayWindowIDsProvider?() ?? []
        excludedIDs.insert(overlayWindowID)
        let windowInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        canvas.windowRects = Self.pickableWindowRects(in: windowInfo, screenFrame: screen.frame, excluding: excludedIDs)
        let scaleFactor = screen.backingScaleFactor

        self.screenshotTask = Task.detached(priority: .high) {
            try await Self.captureDisplay(displayID: displayID, scaleFactor: scaleFactor, excluding: excludedIDs)
        }

        Task { @MainActor [weak self] in
            guard let self, let task = self.screenshotTask else { return }
            do {
                let image = try await task.value
                guard self.activeSessionID == sessionID, self.overlayWindow != nil else { return }
                if let image {
                    self.capturedFreezeImage = image
                    self.canvasView?.setFrozenBackdrop(image)
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.activeSessionID == sessionID else { return }
                PermissionManager.shared.refreshPermissions()
                if !self.isMousePenDown {
                    self.cancelSession()
                    PermissionManager.shared.openSystemSettings(pane: "Privacy_ScreenCapture")
                    self.onCaptureError?(L(
                        "Screen Brush requires Screen Recording permission (relaunch PopAllInOne if you just enabled it): \(error.localizedDescription)",
                        "屏幕画笔需要「屏幕录制」权限（若刚开启请重新打开应用）：\(error.localizedDescription)"
                    ))
                }
            }
        }
    }

    private func makeCanvas(on screen: NSScreen, mode: BrushInvocationMode, sessionID: UUID) -> BrushCanvasView {
        let canvas = BrushCanvasView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            invocationMode: mode,
            shortcutLabel: AppSettings.shared.shortcutDisplay(for: .smartBrush),
            backingScale: screen.backingScaleFactor,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        )
        canvas.onPenDown = { [weak self] in
            guard let self, self.activeSessionID == sessionID else { return }
            self.isMousePenDown = true
            Self.prewarmOCR(for: mode) // a second stroke on the same overlay: the first one used up the helper
        }
        // One stroke per session: while the first is being recognised, a second press must neither cancel it nor settle again.
        canvas.canBeginStroke = { [weak self] in self?.isSettlingStroke == false }
        canvas.onPenCancelled = { [weak self] in
            guard let self, self.activeSessionID == sessionID else { return }
            self.cancelSessionAnimated()
        }
        canvas.onPenUpWithPoints = { [weak self] viewPoints in
            Task { @MainActor in
                await self?.settleStroke(sessionID: sessionID, viewPoints: viewPoints)
            }
        }
        canvas.onPenMoved = { [weak self] viewPoints in self?.previewText(sessionID: sessionID, under: viewPoints) }
        canvas.onHandleDragged = { [weak self] end, viewPoint in self?.dragPickEnd(end, to: viewPoint) }
        canvas.onHandleReleased = { [weak self] in
            Task { @MainActor in
                await self?.settleDraggedPick(sessionID: sessionID)
            }
        }
        canvas.onSpacePressed = { [weak self] in
            guard let self, self.activeSessionID == sessionID else { return }
            self.toggleWindowPick()
        }
        canvas.onRectPicked = { [weak self] viewRect, prefix in
            Task { @MainActor in
                await self?.settleRect(sessionID: sessionID, viewRect: viewRect, prefix: prefix)
            }
        }
        canvas.onAdjustFinished = { [weak self] viewRect in
            self?.nudgedRect = nil
            Task { @MainActor in
                await self?.recaptureAdjusted(sessionID: sessionID, viewRect: viewRect)
            }
        }
        // Held arrow keys: crop once they rest.
        canvas.onAdjustNudged = { [weak self] viewRect in
            self?.nudgedRect = viewRect
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                if self?.nudgedRect == viewRect { await self?.applyNudge(sessionID: sessionID) }
            }
        }
        canvas.onAdjustDismissed = { [weak self] in
            Task { @MainActor in
                await self?.applyNudge(sessionID: sessionID)
                guard let self, self.activeSessionID == sessionID else { return }
                self.cancelSessionAnimated()
            }
        }
        canvas.onAdjustCopied = { [weak self] in
            Task { @MainActor in
                await self?.applyNudge(sessionID: sessionID)
                guard let self, self.activeSessionID == sessionID, let id = self.adjustContext?.payloadID ?? self.ocrAdjustPayload?.id else { return }
                self.onCopyRequested?(id)
            }
        }
        return canvas
    }

    #if DEBUG
    /// A session on `image` instead of the screen, without a window: tests draw on the returned view.
    func beginTestSession(mode: BrushInvocationMode = .smart, image: CGImage, windows: [CGRect] = []) -> NSView? {
        guard let screen = NSScreen.main else { return nil }
        let sessionID = UUID()
        activeSessionID = sessionID
        activeScreen = screen
        invocationMode = mode
        capturedFreezeImage = image
        let canvas = makeCanvas(on: screen, mode: mode, sessionID: sessionID)
        canvas.windowRects = windows
        canvas.setFrozenBackdrop(image)
        canvasView = canvas
        return canvas
    }
    var testMarks: [CGRect] { canvasView?.marks ?? [] }
    func testStepFrames(_ count: Int) { for _ in 0..<count { canvasView?.strokeOverlayView.stepAnimationFrame(nil) } }
    #endif

    /// Loads the on-device text model while the user is still drawing, so the stroke only waits for its own recognition.
    private static func prewarmOCR(for mode: BrushInvocationMode) {
        let provider = AppSettings.shared.activeOCRProvider
        guard mode != .forceScreenshot else { return }
        VisionHelperClient.prewarm(text: strokeTextOptions(of: provider))
    }

    /// After launch: the slow one-time model compile, for reading strokes and for finding sensitive text.
    static func compileOCRModels() {
        guard let sample = OCRServiceRouter.makeSelfTestImage() else { return }
        let provider = AppSettings.shared.activeOCRProvider
        VisionHelperClient.compileModels(
            for: [
                strokeTextOptions(of: provider), SensitiveImageDetector.textOptions, SensitiveImageDetector.englishTextOptions,
                VisionOCRService.fullImageOptions(languages: visionLanguages(of: provider), accurate: provider.useAccurateLevel, tables: true)
            ],
            sample: sample
        )
    }

    /// Which lines a stroke means is always worked out on the device, also when another service then reads them.
    private static func strokeTextOptions(of provider: OCRProviderConfig) -> VisionHelperRequest.Text {
        provider.kind == .appleVision
            ? VisionOCRService.strokeTextOptions(languages: visionLanguages(of: provider), accurate: provider.useAccurateLevel)
            : VisionOCRService.strokeTextOptions(languages: visionLanguages(of: nil), accurate: true)
    }

    private static func visionLanguages(of provider: OCRProviderConfig?) -> [String] {
        let languages = (provider?.languages ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return languages.isEmpty ? ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"] : languages
    }

    nonisolated static func captureDisplay(displayID: CGDirectDisplayID, scaleFactor: CGFloat, excluding excludedIDs: Set<CGWindowID>) async throws -> CGImage {
        let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
            throw NSError(
                domain: "PopAllInOne.ScreenCapture",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: L("Target display changed or disconnected; please try again", "目标显示器已变更或断开连接，请重试")]
            )
        }
        // Exclude our whole app, then re-admit only its ordinary windows (e.g. the Onboarding sample).
        // A per-window list alone races: a brush overlay that is still fading out from the previous
        // session, or one not yet listed, would be baked into the frozen backdrop as a ghost hint pill.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let overlayLevel = Int(CGWindowLevelForKey(.screenSaverWindow))
        let ownApps = shareable.applications.filter { $0.processID == ownPID }
        let keptOwnWindows = shareable.windows.filter {
            $0.owningApplication?.processID == ownPID
                && !excludedIDs.contains($0.windowID)
                && $0.windowLayer < overlayLevel
        }
        let filter = ownApps.isEmpty
            ? SCContentFilter(display: scDisplay, excludingWindows: shareable.windows.filter { excludedIDs.contains($0.windowID) })
            : SCContentFilter(display: scDisplay, excludingApplications: ownApps, exceptingWindows: keptOwnWindows)
        let config = SCStreamConfiguration()
        config.width = Int(CGFloat(scDisplay.width) * scaleFactor)
        config.height = Int(CGFloat(scDisplay.height) * scaleFactor)
        config.showsCursor = false
        config.capturesAudio = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    // MARK: - 再次识别上一区域

    /// Why a remembered region can no longer be trusted, or nil when it still lines up with the screen.
    nonisolated static func lastRegionMismatch(
        rememberedFrame: CGRect,
        rememberedPixelSize: CGSize,
        rememberedBundleID: String?,
        currentFrame: CGRect?,
        currentPixelSize: CGSize?,
        frontBundleID: String?,
        ownBundleID: String?
    ) -> String? {
        guard let currentFrame else {
            return L("The display from the last extraction was disconnected; please highlight again", "上次提取所在的显示器已断开，请重新涂抹")
        }
        if currentFrame != rememberedFrame || currentPixelSize != rememberedPixelSize {
            return L("Display arrangement or resolution changed; please highlight again", "显示器排列或分辨率已变化，请重新涂抹")
        }
        if let rememberedBundleID, let frontBundleID, frontBundleID != rememberedBundleID, frontBundleID != ownBundleID {
            return L("Active app changed; please highlight again", "前台窗口已切换到其他应用，请重新涂抹")
        }
        return nil
    }

    /// Re-recognizes the last highlighter region on a fresh frame, without drawing again. Explicit trigger only.
    public func rerunLastOCRRegion() async {
        guard !isRerunningOCR, overlayWindow == nil else { return }
        guard let region = lastOCRRegion else {
            onCaptureError?(L("No previous region yet — highlight text with Screen Brush first", "还没有可重复识别的区域，请先用屏幕画笔涂抹一次"))
            return
        }
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == region.displayID
        }
        let pixelSize = screen.map { CGSize(width: $0.frame.width * $0.backingScaleFactor, height: $0.frame.height * $0.backingScaleFactor) }
        if let reason = Self.lastRegionMismatch(
            rememberedFrame: region.screenFrame,
            rememberedPixelSize: region.imagePixelSize,
            rememberedBundleID: region.sourceApp.bundleID,
            currentFrame: screen?.frame,
            currentPixelSize: pixelSize,
            frontBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
            ownBundleID: Bundle.main.bundleIdentifier
        ) {
            lastOCRRegion = nil
            onCaptureError?(reason)
            return
        }
        guard let screen else { return }
        isRerunningOCR = true
        defer { isRerunningOCR = false }
        let excluded = excludedOverlayWindowIDsProvider?() ?? []
        let fullImage: CGImage
        do {
            fullImage = try await Self.captureDisplay(displayID: region.displayID, scaleFactor: screen.backingScaleFactor, excluding: excluded)
        } catch {
            onCaptureError?(L("Screen capture failed: \(error.localizedDescription)", "重新截取屏幕失败：\(error.localizedDescription)"))
            return
        }
        guard CGSize(width: fullImage.width, height: fullImage.height) == region.imagePixelSize else {
            lastOCRRegion = nil
            onCaptureError?(L("Display resolution changed; please highlight again", "屏幕分辨率已变化，请重新涂抹"))
            return
        }
        let (payload, error) = await recognizeHighlight(
            fullImage: fullImage,
            imagePixelPoints: region.imagePixelPoints,
            radiusPx: region.radiusPx,
            scaleX: CGFloat(fullImage.width) / region.screenFrame.width,
            scaleY: CGFloat(fullImage.height) / region.screenFrame.height,
            strokeScreenRect: region.strokeScreenRect,
            screenFrame: region.screenFrame,
            sourceApp: region.sourceApp,
            exact: region.exact
        )
        if let error { onCaptureError?(error) }
        if let payload { onCaptureCompleted?(payload, nil) }
    }

    /// Tap-once trigger mode: releasing the hotkey keeps the Smart Brush armed and waiting for the user's stroke!
    public func handleHotKeyReleased(mode: BrushInvocationMode) {
        // Intentional no-op in tap-to-arm mode ("按一下快捷键就等用户画一笔").
    }

    public func cancelSessionAnimated() {
        guard let window = overlayWindow else {
            cancelSession()
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            cancelSession()
            return
        }
        let closingSessionID = activeSessionID
        activeSessionID = nil
        screenshotTask?.cancel()
        screenshotTask = nil
        isMousePenDown = false
        isSettlingStroke = false
        if let escKeyMonitor {
            NSEvent.removeMonitor(escKeyMonitor)
            self.escKeyMonitor = nil
        }
        canvasView?.stopAnimations()
        NSCursor.pop()
        self.overlayWindow = nil
        self.canvasView = nil
        self.activeScreen = nil
        self.capturedFreezeImage = nil
        self.adjustContext = nil
        self.ocrAdjustPayload = nil
        forgetText()
        VisionHelperClient.dropPrewarmed()
        _ = closingSessionID
        onSessionEnded?()

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 0.0
        } completionHandler: {
            Task { @MainActor in
                window.orderOut(nil)
            }
        }
    }

    public func cancelSession() {
        activeSessionID = nil
        screenshotTask?.cancel()
        screenshotTask = nil
        capturedFreezeImage = nil
        isMousePenDown = false
        isSettlingStroke = false
        if let escKeyMonitor {
            NSEvent.removeMonitor(escKeyMonitor)
            self.escKeyMonitor = nil
        }
        canvasView?.stopAnimations()
        if overlayWindow != nil {
            NSCursor.pop()
        }
        let hadOverlay = overlayWindow != nil
        overlayWindow?.orderOut(nil)
        overlayWindow = nil
        canvasView = nil
        activeScreen = nil
        adjustContext = nil
        ocrAdjustPayload = nil
        forgetText()
        VisionHelperClient.dropPrewarmed()
        if hadOverlay { onSessionEnded?() }
    }

    // MARK: - Space → Window Pick / Full-Screen Capture

    private func toggleWindowPick() {
        guard !isMousePenDown, !isSettlingStroke, !isAdjustingCapture else { return }
        canvasView?.toggleWindowPickMode()
    }

    /// Front-to-back normal (layer 0) app windows on `screenFrame`, converted to overlay view coordinates.
    nonisolated static func pickableWindowRects(
        in windowInfo: [[String: Any]],
        screenFrame: CGRect,
        excluding excludedIDs: Set<CGWindowID>
    ) -> [CGRect] {
        let viewBounds = CGRect(origin: .zero, size: screenFrame.size)
        return windowInfo.compactMap { entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let windowID = entry[kCGWindowNumber as String] as? CGWindowID,
                  !excludedIDs.contains(windowID),
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict) else {
                return nil
            }
            let viewRect = AXService.appKitRectFromCGRect(cgRect)
                .offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
                .intersection(viewBounds)
            return (viewRect.width >= 40 && viewRect.height >= 40) ? viewRect : nil
        }
    }

    /// Waits for the frozen screen image; if it never arrives, tears the session down and reports why.
    private func awaitFrozenImage(sessionID: UUID) async -> CGImage? {
        var image = capturedFreezeImage
        if image == nil, let inflightTask = screenshotTask {
            image = try? await inflightTask.value
        }
        guard activeSessionID == sessionID else { return nil }
        if image == nil {
            cancelSession()
            PermissionManager.shared.refreshPermissions()
            onCaptureError?(L(
                "Could not capture the screen. Check Screen Recording permission in System Settings.",
                "未能获取屏幕画面，请检查系统设置中的「屏幕录制」权限后重试"
            ))
        }
        return image
    }

    private func makeImagePayload(
        from fullImage: CGImage,
        cropRectPx: CGRect,
        prefix: String,
        scaleX: CGFloat,
        scaleY: CGFloat,
        anchorRectOnScreen: CGRect,
        screenFrame: CGRect
    ) async -> (payload: CapturePayload, image: NSImage?)? {
        let sourceApp = sourceAppSnapshot
        guard cropRectPx.width >= 8, cropRectPx.height >= 8,
              let cropped = fullImage.cropping(to: cropRectPx) else {
            return nil
        }
        // The QR scan launches the Vision helper (seconds on its first run). Give it as long as the scan animation;
        // if it isn't back by then the card shows without it and the code is reported later.
        // It runs alongside the PNG encode, which stays off the main thread so the animation keeps its frames.
        let qrTask = Task.detached(priority: .userInitiated) { VisionOCRService.detectQRCode(in: cropped) }
        async let cardImage = Task.detached(priority: .userInitiated) { Self.standaloneImage(cropped) }.value
        guard let savedURL = await RecentCapturesStore.shared.saveCGImageInBackground(cropped, prefix: prefix) else {
            qrTask.cancel()
            return nil
        }
        let early = await Self.firstResult(of: qrTask, within: 0.3)
        if early == nil {
            Task { @MainActor [weak self] in
                guard let qr = await qrTask.value else { return }
                self?.onCaptureQRDetected?(savedURL, qr)
            }
        }
        let payload = CapturePayload(
            source: .brushLasso,
            imageURL: savedURL,
            imageSize: CGSize(width: CGFloat(cropped.width) / scaleX, height: CGFloat(cropped.height) / scaleY),
            detectedQRCode: early ?? nil,
            isEditable: false,
            sourceBundleID: sourceApp.bundleID,
            sourceAppName: sourceApp.name,
            anchorRectOnScreen: anchorRectOnScreen,
            screenFrame: screenFrame
        )
        return (payload, await cardImage.map { NSImage(cgImage: $0, size: .zero) })
    }

    /// A copy with its own pixels: a crop keeps the whole frozen frame (~24 MB) alive for as long as its card is open.
    /// nil for anything but 8-bit frames, which the card then reads back from the saved PNG.
    nonisolated static func standaloneImage(_ image: CGImage) -> CGImage? {
        guard image.bitsPerComponent == 8, let space = image.colorSpace,
              let ctx = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// `.some(value)` if `task` finishes within `seconds`, otherwise nil (the task keeps running).
    nonisolated static func firstResult<T: Sendable>(of task: Task<T, Never>, within seconds: Double) async -> T? {
        let once = ResumeOnce()
        return await withCheckedContinuation { (cont: CheckedContinuation<T?, Never>) in
            Task { let v = await task.value; if once.claim() { cont.resume(returning: v) } }
            Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)); if once.claim() { cont.resume(returning: nil) } }
        }
    }

    /// Captures a picked window (or the whole screen) given in overlay view coordinates.
    private func settleRect(sessionID: UUID, viewRect: CGRect, prefix: String) async {
        guard activeSessionID == sessionID, !isSettlingStroke, let screen = activeScreen else { return }
        isSettlingStroke = true
        canvasView?.setCursor(.arrow)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let scanAnimationTask: Task<Void, Never> = Task { @MainActor [weak self] in
            guard let self, !reduceMotion, let canvas = self.canvasView else { return }
            await canvas.playSettlementScanAnimation(gesture: .lasso, targetRect: viewRect, duration: 0.25)
        }

        guard let fullImage = await awaitFrozenImage(sessionID: sessionID) else { return }
        await deliverAdjustableCapture(
            sessionID: sessionID,
            fullImage: fullImage,
            screenFrame: screen.frame,
            viewRect: viewRect,
            prefix: prefix,
            scanAnimation: scanAnimationTask
        )
    }

    /// Crops `viewRect` (overlay view coordinates) out of the frozen frame.
    private func imagePayload(fullImage: CGImage, screenFrame: CGRect, viewRect: CGRect, prefix: String) async -> (payload: CapturePayload, image: NSImage?)? {
        let scaleX = CGFloat(fullImage.width) / screenFrame.width
        let scaleY = CGFloat(fullImage.height) / screenFrame.height
        // ponytail: crops the frozen frame (what you see is what you get), so a window partly covered by another
        // includes that overlap; capture the SCWindow via SCContentFilter(desktopIndependentWindow:) if that matters.
        let cropRectPx = CGRect(
            x: viewRect.minX * scaleX,
            y: (screenFrame.height - viewRect.maxY) * scaleY,
            width: viewRect.width * scaleX,
            height: viewRect.height * scaleY
        ).integral
        return await makeImagePayload(
            from: fullImage,
            cropRectPx: cropRectPx,
            prefix: prefix,
            scaleX: scaleX,
            scaleY: scaleY,
            anchorRectOnScreen: viewRect.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY),
            screenFrame: screenFrame
        )
    }

    /// Delivers a screenshot but keeps the overlay up with a resizable selection; only a click outside it
    /// (or Esc / right-click / the shortcut again / using the result card) ends the flow.
    private func deliverAdjustableCapture(
        sessionID: UUID,
        fullImage: CGImage,
        screenFrame: CGRect,
        viewRect: CGRect,
        prefix: String,
        scanAnimation: Task<Void, Never>
    ) async {
        let capture = await imagePayload(fullImage: fullImage, screenFrame: screenFrame, viewRect: viewRect, prefix: prefix)
        canvasView?.finishSettlementScan()
        await scanAnimation.value
        guard activeSessionID == sessionID else { return }
        guard let (payload, image) = capture, let canvas = canvasView else {
            cancelSessionAnimated()
            return
        }
        adjustContext = AdjustContext(fullImage: fullImage, screenFrame: screenFrame, prefix: prefix, payloadID: payload.id)
        isSettlingStroke = false
        isMousePenDown = false
        canvas.beginAdjusting(viewRect)
        onCaptureCompleted?(payload, image)
    }

    private func applyNudge(sessionID: UUID) async {
        guard let rect = nudgedRect else { return }
        nudgedRect = nil
        await recaptureAdjusted(sessionID: sessionID, viewRect: rect)
    }

    private func recaptureAdjusted(sessionID: UUID, viewRect: CGRect) async {
        guard activeSessionID == sessionID, let ctx = adjustContext else { return }
        adjustGeneration &+= 1
        let generation = adjustGeneration
        let capture = await imagePayload(fullImage: ctx.fullImage, screenFrame: ctx.screenFrame, viewRect: viewRect, prefix: ctx.prefix)
        guard let (payload, image) = capture else { return }
        // A newer drag (or the end of the session) superseded this crop: drop its temp file.
        guard activeSessionID == sessionID, adjustContext?.payloadID == ctx.payloadID, generation == adjustGeneration else {
            if let url = payload.imageURL { try? FileManager.default.removeItem(at: url) }
            return
        }
        onCaptureAdjusted?(ctx.payloadID, payload, image)
    }

    // MARK: - Selection adjust geometry

    /// Which edges of the selection a drag moves; all false = move the whole rect.
    struct SelectionGrip: Equatable {
        var left = false, right = false, top = false, bottom = false
        var isMove: Bool { !(left || right || top || bottom) }
    }

    /// The grip under `pt` (view coordinates, y up), or nil when `pt` is outside the selection.
    nonisolated static func selectionGrip(at pt: CGPoint, in rect: CGRect, tolerance: CGFloat = 8) -> SelectionGrip? {
        let inX = pt.x >= rect.minX - tolerance && pt.x <= rect.maxX + tolerance
        let inY = pt.y >= rect.minY - tolerance && pt.y <= rect.maxY + tolerance
        guard inX, inY else { return nil }
        let grip = SelectionGrip(
            left: abs(pt.x - rect.minX) <= tolerance,
            right: abs(pt.x - rect.maxX) <= tolerance && abs(pt.x - rect.minX) > tolerance,
            top: abs(pt.y - rect.maxY) <= tolerance,
            bottom: abs(pt.y - rect.minY) <= tolerance && abs(pt.y - rect.maxY) > tolerance
        )
        if grip.isMove && !rect.contains(pt) { return nil }
        return grip
    }

    /// `start` dragged by (dx, dy) with `grip`, kept inside `bounds`.
    nonisolated static func adjustedSelection(_ start: CGRect, grip: SelectionGrip, dx: CGFloat, dy: CGFloat, bounds: CGRect) -> CGRect {
        if grip.isMove {
            let x = min(max(start.minX + dx, bounds.minX), bounds.maxX - start.width)
            let y = min(max(start.minY + dy, bounds.minY), bounds.maxY - start.height)
            return CGRect(x: x, y: y, width: start.width, height: start.height)
        }
        let x1 = start.minX + (grip.left ? dx : 0), x2 = start.maxX + (grip.right ? dx : 0)
        let y1 = start.minY + (grip.bottom ? dy : 0), y2 = start.maxY + (grip.top ? dy : 0)
        let rect = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
        return rect.intersection(bounds)
    }

    enum StrokeEnd { case start, end }

    // MARK: - Marks in motion

    nonisolated static func glide(_ rect: CGRect, to goal: CGRect, by part: CGFloat) -> CGRect {
        func edge(_ a: CGFloat, _ b: CGFloat) -> CGFloat { abs(b - a) < 0.4 ? b : a + (b - a) * part }
        let x = edge(rect.minX, goal.minX), y = edge(rect.minY, goal.minY)
        return CGRect(x: x, y: y, width: edge(rect.maxX, goal.maxX) - x, height: edge(rect.maxY, goal.maxY) - y)
    }

    /// Marks on their way to `goal`, in reading order (y up): a mark grows and shrinks at its ends, and a new one starts at
    /// the side from which reading gets to it. The first ones are just there; they fade in.
    nonisolated static func glide(_ shown: [CGRect], to goal: [CGRect], by part: CGFloat) -> [CGRect] {
        guard !shown.isEmpty else { return goal }
        func sameLine(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.midY - b.midY) < min(a.height, b.height) / 2 }
        return goal.enumerated().map { i, mark in
            // A line can have several marks (columns, labels), and each must follow its own, or it never arrives. After one
            // step there are as many as there should be, in the same order.
            let now = shown.count == goal.count && sameLine(shown[i], mark)
                ? shown[i] : shown.first { sameLine($0, mark) && $0.minX <= mark.maxX && $0.maxX >= mark.minX }
            if let now { return glide(now, to: mark, by: part) }
            let comesAfter = shown.contains { sameLine($0, mark) ? $0.minX < mark.minX : $0.midY > mark.midY }
            return glide(CGRect(x: comesAfter ? mark.minX : mark.maxX, y: mark.minY, width: 0, height: mark.height), to: mark, by: part)
        }
    }

    // MARK: - Text under the pen

    private func forgetText() {
        textReading = nil
        shownPick = nil
        draggedPick = nil
    }

    /// The lines around a stroke, read once per place, within the window it is in.
    private func reading(around viewPoints: [CGPoint]) -> TextReading? {
        guard let screen = activeScreen, let canvas = canvasView, let first = viewPoints.first else { return nil }
        let stroke = StrokeClassifier.minimumUprightBoundingRect(for: viewPoints)
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let window = canvas.windowRects.first { $0.contains(first) }.flatMap { $0.contains(stroke) ? $0 : nil } ?? bounds
        let brush = Self.brushWidthPt * 0.5
        if let textReading, textReading.region.contains(stroke.insetBy(dx: -brush * 20, dy: -brush * 2.5).intersection(window)) { return textReading }
        let region = VisionOCRService.readingRegion(around: stroke, brushRadius: brush, yPointsUp: true).intersection(window)
        let options = Self.strokeTextOptions(of: AppSettings.shared.activeOCRProvider)
        let frozen = capturedFreezeImage, capture = screenshotTask, size = bounds.size
        let task = Task.detached(priority: .userInitiated) {
            var image = frozen
            if image == nil { image = try await capture?.value }
            guard let image else { throw OCRRegionError() }
            let x = CGFloat(image.width) / size.width, y = CGFloat(image.height) / size.height
            return try VisionOCRService.rows(
                in: image,
                region: CGRect(x: region.minX * x, y: (size.height - region.maxY) * y, width: region.width * x, height: region.height * y),
                brushRadius: brush * x, languages: options.languages, accurate: options.accurate
            )
        }
        let reading = TextReading(region: region, task: task)
        textReading = reading
        Task { @MainActor [weak self] in
            let rows = try? await task.value
            guard let self, let sessionID = self.activeSessionID, self.textReading === reading, let canvas = self.canvasView else { return }
            guard let rows else { self.textReading = nil; return } // the next stroke tries again
            reading.rows = rows
            self.previewText(sessionID: sessionID, under: canvas.penPoints)
        }
        return reading
    }

    /// Marks the words the stroke would take if the pen were lifted now.
    private func previewText(sessionID: UUID, under viewPoints: [CGPoint]) {
        guard activeSessionID == sessionID, let canvas = canvasView, isMousePenDown, !isSettlingStroke,
              invocationMode != .forceScreenshot, viewPoints.count >= 2 else { return }
        // One reading at a time: the pen may well come back before a second one is needed.
        let reading = textReading.flatMap { $0.rows == nil ? $0 : nil } ?? reading(around: viewPoints)
        guard let rows = reading?.rows, let map = pixelMap(), StrokeClassifier.computeArcLength(viewPoints) >= 12 else { return }
        canvas.livePick = StrokeTextPicker.pick(rows, stroke: viewPoints.map(map.pixel), brushRadius: map.radius).rects.map(map.view)
    }

    /// Between overlay view coordinates (points, bottom-left origin) and pixels of the frozen screen (top-left origin).
    private struct PixelMap {
        let x: CGFloat, y: CGFloat, height: CGFloat
        var radius: CGFloat { BrushOverlayController.brushWidthPt * 0.5 * max(x, y) }
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * x, y: (height - p.y) * y) }
        func view(_ r: CGRect) -> CGRect { CGRect(x: r.minX / x, y: height - r.maxY / y, width: r.width / x, height: r.height / y) }
    }

    private func pixelMap() -> PixelMap? {
        guard let image = capturedFreezeImage, let size = activeScreen?.frame.size else { return nil }
        return PixelMap(x: CGFloat(image.width) / size.width, y: CGFloat(image.height) / size.height, height: size.height)
    }

    /// One end of the marked text follows the pointer, character by character; the other stays.
    private func dragPickEnd(_ end: StrokeEnd, to viewPoint: CGPoint) {
        guard let shown = shownPick, let map = pixelMap(), let caret = StrokeTextPicker.caret(at: map.pixel(viewPoint), in: shown.rows) else { return }
        let pick = StrokeTextPicker.pick(shown.rows, from: end == .start ? shown.pick.end : shown.pick.start, to: caret)
        guard !pick.rects.isEmpty else { return }
        draggedPick = pick
        canvasView?.showPick(pick.rects.map(map.view))
    }

    private func settleDraggedPick(sessionID: UUID) async {
        guard activeSessionID == sessionID, !isSettlingStroke, let screen = activeScreen, let image = capturedFreezeImage, let map = pixelMap(),
              let shown = shownPick, let pick = draggedPick, let previous = ocrAdjustPayload else { return }
        draggedPick = nil
        guard pick != shown.pick else { return }
        isSettlingStroke = true
        // A stroke along the marked text stands for it when the region is read again later.
        let stroke = pick.rects.flatMap { [CGPoint(x: $0.minX, y: $0.midY), CGPoint(x: $0.maxX, y: $0.midY)] }
        let ocr = await readPick(pick, stroke: stroke, exact: true, fullImage: image, screen: screen, map: map)
        guard activeSessionID == sessionID else {
            Self.discardFiles(of: ocr.payload)
            return
        }
        isSettlingStroke = false
        guard let payload = ocr.payload, payload.source == .brushOCR else {
            Self.discardFiles(of: ocr.payload)
            canvasView?.showPick(shown.pick.rects.map(map.view))
            onCaptureError?(ocr.error ?? L("No text found in that range; kept previous result", "该范围未识别到文字，已保留上一次结果"))
            return
        }
        shownPick = (shown.rows, pick)
        lastOCRRegion = ocr.region ?? lastOCRRegion
        ocrAdjustPayload = payload
        canvasView?.showPick(pick.rects.map(map.view))
        onOCRAdjusted?(previous, payload)
    }

    // MARK: - Stroke Settlement with Concurrent AI Scan Convergence Animation

    private func settleStroke(sessionID: UUID, viewPoints: [CGPoint]) async {
        guard self.activeSessionID == sessionID, let screen = activeScreen else {
            return
        }
        let arcLen = StrokeClassifier.computeArcLength(viewPoints)
        // Stationary click (< 6pt) exits cleanly instead of misfiring (and finishes adjusting a delivered result)
        guard viewPoints.count >= 2 && arcLen >= 6.0 else {
            cancelSessionAnimated()
            return
        }

        self.isSettlingStroke = true
        canvasView?.setCursor(.arrow) // reading the stroke: no longer a pen
        // While a recognised result is on screen, every stroke refines it, so it is always read as text.
        let mode = ocrAdjustPayload == nil ? invocationMode : .forceOCR
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let densePoints = StrokeClassifier.densifyStroke(viewPoints, maxStep: 5.0)
        let classification = StrokeClassifier.classify(
            points: densePoints,
            invocationMode: mode,
            brushWidth: Self.brushWidthPt
        )

        // Compute visual scan target rect in view coordinates & immediately start the AI Scan Convergence animation!
        let targetPadding: CGFloat = (classification.gesture == .highlighter) ? 14.0 : 4.0
        let scanTargetViewRect = StrokeClassifier.minimumUprightBoundingRect(
            for: densePoints,
            padding: targetPadding,
            clampTo: CGRect(origin: .zero, size: screen.frame.size)
        )
        let scanAnimationTask: Task<Void, Never> = Task { @MainActor [weak self] in
            // Words marked while drawing are already where they belong: nothing to converge on.
            guard let self, !reduceMotion, let canvas = self.canvasView, classification.gesture == .lasso || canvas.livePick.isEmpty else { return }
            await canvas.playSettlementScanAnimation(
                gesture: classification.gesture,
                targetRect: scanTargetViewRect,
                duration: 0.25
            )
        }

        guard let fullImage = await awaitFrozenImage(sessionID: sessionID) else {
            scanAnimationTask.cancel()
            return
        }
        // Recognition normally takes well under a second, but the Vision helper's first run after an install or
        // macOS update compiles its model (~15–25 s) behind a frozen screen. Say so instead of looking hung.
        let slowHint = L(
            "Extracting text… First run prepares the on-device OCR model (~20s). Press Esc to cancel.",
            "正在提取文字…首次运行需准备本机识别模型（约 20 秒），按 Esc 可取消"
        )
        let slowHintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.activeSessionID == sessionID, self.isSettlingStroke else { return }
            ToastHUDController.shared.show(message: slowHint, symbol: "hourglass", duration: 40, aboveBrushOverlay: true)
        }
        defer {
            slowHintTask.cancel()
            ToastHUDController.shared.dismiss(ifShowing: slowHint)
        }

        if classification.gesture == .lasso {
            let viewRect = StrokeClassifier.minimumUprightBoundingRect(
                for: densePoints,
                padding: 2.0,
                clampTo: CGRect(origin: .zero, size: screen.frame.size)
            )
            await deliverAdjustableCapture(
                sessionID: sessionID,
                fullImage: fullImage,
                screenFrame: screen.frame,
                viewRect: viewRect,
                prefix: "lasso",
                scanAnimation: scanAnimationTask
            )
            return
        }

        // OCR runs while the AI Scan wave sweeps across the target.
        let reading = reading(around: densePoints)
        let map = PixelMap(x: CGFloat(fullImage.width) / screen.frame.width, y: CGFloat(fullImage.height) / screen.frame.height, height: screen.frame.height)
        let pixelPoints = densePoints.map(map.pixel)
        var rows: [StrokeTextPicker.Row] = [], readingError: Error?
        do { rows = try await reading?.task.value ?? [] } catch { readingError = error }
        guard activeSessionID == sessionID else { return }
        let pick = StrokeTextPicker.pick(rows, stroke: pixelPoints, brushRadius: map.radius)
        let ocr = await readPick(pick, readingError: readingError, stroke: pixelPoints, exact: false, fullImage: fullImage, screen: screen, map: map)
        // Cancelled (Esc / right-click / card touched) while recognising: drop the files and leave 「再次识别」's region alone.
        guard activeSessionID == sessionID else {
            Self.discardFiles(of: ocr.payload)
            return
        }
        if ocr.payload?.source == .brushOCR, let region = ocr.region {
            lastOCRRegion = region
        }

        // The sweep only fills the wait: once the text is here, it ends (a prewarmed helper answers in ~70 ms).
        canvasView?.finishSettlementScan()
        await scanAnimationTask.value
        guard activeSessionID == sessionID, let canvas = canvasView else {
            Self.discardFiles(of: ocr.payload)
            return
        }

        // Text found: the overlay stays, showing what was read, so the stroke can be trimmed or redrawn.
        if let payload = ocr.payload, payload.source == .brushOCR {
            let previous = ocrAdjustPayload
            ocrAdjustPayload = payload
            isSettlingStroke = false
            isMousePenDown = false
            shownPick = (rows, pick)
            canvas.beginOCRAdjusting(rects: pick.rects.map(map.view))
            if let previous {
                onOCRAdjusted?(previous, payload)
            } else {
                onCaptureCompleted?(payload, nil)
            }
            return
        }
        // A refinement that read nothing keeps the result already on the card.
        if ocrAdjustPayload != nil {
            Self.discardFiles(of: ocr.payload)
            isSettlingStroke = false
            isMousePenDown = false
            canvas.beginOCRAdjusting(rects: (shownPick?.pick.rects ?? []).map(map.view))
            onCaptureError?(ocr.error ?? L("No text found in that range; kept previous result", "该范围未识别到文字，已保留上一次结果"))
            return
        }

        // Smooth dissolve of screen overlay right as the result capsule / card blooms in
        cancelSessionAnimated()

        if let error = ocr.error {
            onCaptureError?(error)
        }
        if let payload = ocr.payload {
            onCaptureCompleted?(payload, nil)
        }
    }

    nonisolated private static let brushWidthPt: CGFloat = 26.0

    private static func discardFiles(of payload: CapturePayload?) {
        for url in [payload?.imageURL, payload?.fallbackImageURL].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Turns picked text into a payload, asking another service to read it if one is chosen. `stroke` in image pixels.
    private func readPick(
        _ pick: StrokeTextPicker.Pick,
        readingError: Error? = nil,
        stroke: [CGPoint],
        exact: Bool,
        fullImage: CGImage,
        screen: NSScreen,
        map: PixelMap
    ) async -> (payload: CapturePayload?, error: String?, region: LastOCRRegion?) {
        let screenFrame = screen.frame
        // The Action Bar goes beside this: next to the text as well as the stroke, which may be a line under it.
        let marked = map.view(pick.rects.reduce(StrokeClassifier.minimumUprightBoundingRect(for: stroke)) { $0.union($1) })
            .offsetBy(dx: screenFrame.minX, dy: screenFrame.minY)
        let sourceApp = sourceAppSnapshot
        let (payload, error) = await recognizeHighlight(
            fullImage: fullImage,
            imagePixelPoints: stroke,
            radiusPx: map.radius,
            scaleX: map.x,
            scaleY: map.y,
            strokeScreenRect: marked,
            screenFrame: screenFrame,
            sourceApp: sourceApp,
            exact: exact,
            known: readingError.map { .failure($0) } ?? .success(pick)
        )
        let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
        let region = displayID.map {
            LastOCRRegion(
                displayID: $0,
                screenFrame: screenFrame,
                imagePixelSize: CGSize(width: fullImage.width, height: fullImage.height),
                imagePixelPoints: stroke,
                radiusPx: map.radius,
                strokeScreenRect: marked,
                exact: exact,
                sourceApp: sourceApp
            )
        }
        return (payload, error, region)
    }

    // MARK: - Highlighter OCR (shared by a fresh stroke and 「再次识别上一区域」)

    /// `known`: the text the stroke means, when it has been worked out already.
    private func recognizeHighlight(
        fullImage: CGImage,
        imagePixelPoints: [CGPoint],
        radiusPx: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat,
        strokeScreenRect: CGRect,
        screenFrame: CGRect,
        sourceApp: (bundleID: String?, name: String?),
        exact: Bool,
        known: Result<StrokeTextPicker.Pick, Error>? = nil
    ) async -> (CapturePayload?, String?) {
        var builtPayload: CapturePayload?
        var errorToReport: String?
        let activeOCR = AppSettings.shared.activeOCRProvider
        let apiProviders = AppSettings.shared.apiProviders
        let activeAPIID = AppSettings.shared.activeAPIProviderID

        let options = Self.strokeTextOptions(of: activeOCR)
        let local = await Task.detached(priority: .userInitiated) {
            Result {
                try VisionOCRService.recognizeHighlightedText(
                    in: fullImage,
                    strokePointsInImagePixels: imagePixelPoints,
                    brushRadiusInPixels: radiusPx,
                    languages: options.languages,
                    accurate: options.accurate,
                    exact: exact,
                    known: known
                )
            }
        }.value
        var ocrOutcome = try? local.get()
        if activeOCR.kind == .appleVision {
            if case .failure(let error) = local {
                errorToReport = L("Text extraction failed: \(error.localizedDescription)", "文字提取失败：\(error.localizedDescription)")
            }
        } else {
            // The service gets the picked lines alone. Where nothing was found on the device, the surroundings of the stroke.
            let imageBounds = CGRect(x: 0, y: 0, width: fullImage.width, height: fullImage.height)
            let around = fullImage.cropping(to: StrokeClassifier.minimumUprightBoundingRect(
                for: imagePixelPoints, padding: max(radiusPx * 1.4, 24.0), clampTo: imageBounds
            ).integral)
            if let cropped = VisionOCRService.cutOut(ocrOutcome?.matchedRects ?? [], from: fullImage) ?? around {
                var text = ""
                do {
                    text = try await OCRServiceRouter.recognizeFullImage(
                        cgImage: cropped,
                        provider: activeOCR,
                        apiProviders: apiProviders,
                        activeAPIProviderID: activeAPIID
                    )
                } catch {
                    errorToReport = L("OCR provider \"\(activeOCR.displayName)\" failed: \(error.localizedDescription)", "OCR 服务「\(activeOCR.displayName)」识别失败：\(error.localizedDescription)")
                }
                ocrOutcome = HighlightedOCRResult(recognizedText: text, croppedROIImage: ocrOutcome?.croppedROIImage ?? cropped)
            }
        }

        if let ocrOutcome {
            let fallbackURL = await RecentCapturesStore.shared.saveCGImageInBackground(ocrOutcome.croppedROIImage, prefix: "ocr_roi")
            let fallbackSize = CGSize(
                width: CGFloat(ocrOutcome.croppedROIImage.width) / scaleX,
                height: CGFloat(ocrOutcome.croppedROIImage.height) / scaleY
            )
            if ocrOutcome.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if let imageURL = fallbackURL {
                    let qr = await Task.detached(priority: .utility) {
                        VisionOCRService.detectQRCode(in: ocrOutcome.croppedROIImage)
                    }.value
                    builtPayload = CapturePayload(
                        source: .brushLasso,
                        imageURL: imageURL,
                        imageSize: fallbackSize,
                        detectedQRCode: qr,
                        isEditable: false,
                        sourceBundleID: sourceApp.bundleID,
                        sourceAppName: sourceApp.name,
                        anchorRectOnScreen: strokeScreenRect,
                        screenFrame: screenFrame
                    )
                }
            } else {
                builtPayload = CapturePayload(
                    source: .brushOCR,
                    text: ocrOutcome.recognizedText,
                    fallbackImageURL: fallbackURL,
                    fallbackImageSize: fallbackSize,
                    isEditable: false,
                    sourceBundleID: sourceApp.bundleID,
                    sourceAppName: sourceApp.name,
                    anchorRectOnScreen: strokeScreenRect,
                    screenFrame: screenFrame
                )
            }
        } else if errorToReport == nil {
            errorToReport = L("Text extraction failed", "文字提取失败")
        }
        return (builtPayload, errorToReport)
    }

}

// MARK: - Full-Screen Overlay Window & AI Screen-Recognition Hardware Canvas

private final class BrushOverlayWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.setFrame(screen.frame, display: true)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.level = .screenSaver
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class BrushCanvasView: NSView {
    var onPenDown: (() -> Void)?
    var canBeginStroke: () -> Bool = { true }
    private var strokeInProgress = false
    var onPenCancelled: (() -> Void)?
    var onPenUpWithPoints: (([CGPoint]) -> Void)?
    var onSpacePressed: (() -> Void)?
    /// (rect in view coordinates, saved file prefix)
    var onRectPicked: ((CGRect, String) -> Void)?
    /// Adjust phase: the selection was resized/moved (view coordinates), or the user clicked outside it.
    var onAdjustFinished: ((CGRect) -> Void)?
    var onAdjustDismissed: (() -> Void)?
    var onAdjustNudged: ((CGRect) -> Void)?
    var onAdjustCopied: (() -> Void)?
    private var adjustDrag: (grip: BrushOverlayController.SelectionGrip, start: CGPoint, startRect: CGRect)?
    /// The stroke so far, each time it grows.
    var onPenMoved: (([CGPoint]) -> Void)?
    var penPoints: [CGPoint] { strokeOverlayView.points }
    /// Where the words the stroke would take are.
    var livePick: [CGRect] {
        get { strokeOverlayView.livePick }
        set { strokeOverlayView.livePick = newValue }
    }
    /// Everything marked right now, while drawing or after.
    var marks: [CGRect] { strokeOverlayView.points.isEmpty ? strokeOverlayView.ocrPreview ?? livePick : livePick }
    /// OCR adjust phase: an end of the marked text is dragged, then let go.
    var onHandleDragged: ((BrushOverlayController.StrokeEnd, CGPoint) -> Void)?
    var onHandleReleased: (() -> Void)?
    /// `offset`: from the pointer to the end of the text it holds.
    private var handleDrag: (end: BrushOverlayController.StrokeEnd, offset: CGVector)?
    /// Front-to-back window frames in view coordinates, snapshotted when the session starts.
    var windowRects: [CGRect] = []

    private let invocationMode: BrushInvocationMode
    private let shortcutLabel: String
    private let backingScale: CGFloat
    private let reduceMotion: Bool

    private let backdropLayer = CALayer()
    private let auroraGradientLayer = CAGradientLayer()
    private let auroraMaskLayer = CAShapeLayer()
    fileprivate let strokeOverlayView: BrushStrokeDrawingView
    private let fullScreenButton = NSButton(title: "", target: nil, action: nil)

    init(
        frame: CGRect,
        invocationMode: BrushInvocationMode,
        shortcutLabel: String,
        backingScale: CGFloat,
        reduceMotion: Bool
    ) {
        self.invocationMode = invocationMode
        self.shortcutLabel = shortcutLabel
        self.backingScale = backingScale
        self.reduceMotion = reduceMotion
        self.strokeOverlayView = BrushStrokeDrawingView(
            frame: CGRect(origin: .zero, size: frame.size),
            invocationMode: invocationMode,
            shortcutLabel: shortcutLabel,
            backingScale: backingScale,
            reduceMotion: reduceMotion
        )
        super.init(frame: frame)
        self.wantsLayer = true

        backdropLayer.frame = bounds
        backdropLayer.contentsGravity = .resize
        layer?.addSublayer(backdropLayer)

        setupPerimeterAuroraLayer()

        strokeOverlayView.autoresizingMask = [.width, .height]
        addSubview(strokeOverlayView)

        setupFullScreenButton()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { true }

    private func setupFullScreenButton() {
        let b = fullScreenButton
        b.target = self
        b.action = #selector(fullScreenButtonClicked)
        b.isBordered = false
        b.refusesFirstResponder = true // Space must toggle window pick, never "press" this button
        let symbol = NSImage(systemSymbolName: "display", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        symbol?.isTemplate = true
        b.image = symbol
        b.imagePosition = .imageLeading
        b.imageHugsTitle = true
        b.contentTintColor = .white
        b.attributedTitle = NSAttributedString(string: L("Capture Full Screen", "截取全屏"), attributes: [
            .foregroundColor: NSColor.white,
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
        ])
        b.wantsLayer = true
        b.layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.48, blue: 0.96, alpha: 0.95).cgColor
        b.layer?.cornerRadius = 16
        b.layer?.borderWidth = 1
        b.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        b.shadow = {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.3)
            s.shadowBlurRadius = 8
            s.shadowOffset = NSSize(width: 0, height: -2)
            return s
        }()
        let width = ceil(b.intrinsicContentSize.width) + 32
        b.frame = CGRect(x: bounds.midX - width / 2, y: 90, width: width, height: 32)
        b.autoresizingMask = [.minXMargin, .maxXMargin]
        addSubview(b)
    }

    private func hideFullScreenButton() {
        guard !fullScreenButton.isHidden, fullScreenButton.alphaValue == 1 else { return }
        NSAnimationContext.runAnimationGroup { [fullScreenButton] in
            $0.duration = reduceMotion ? 0 : PopMotion.leaveDuration
            fullScreenButton.animator().alphaValue = 0
        } completionHandler: { [fullScreenButton] in
            MainActor.assumeIsolated { fullScreenButton.isHidden = true }
        }
    }

    @objc private func fullScreenButtonClicked() {
        hideFullScreenButton()
        onRectPicked?(bounds, "screen")
    }

    func beginAdjusting(_ rect: CGRect) {
        hideFullScreenButton()
        strokeOverlayView.isWindowPickMode = false
        strokeOverlayView.pickedWindowRect = nil
        strokeOverlayView.reset()
        strokeOverlayView.adjustRect = rect
        strokeOverlayView.cursor = .arrow
    }

    /// Keeps the recognised text marked on screen, its ends draggable; a new stroke replaces it.
    func beginOCRAdjusting(rects: [CGRect]) {
        hideFullScreenButton()
        strokeOverlayView.invocationMode = .forceOCR
        strokeOverlayView.reset()
        strokeOverlayView.ocrPreview = rects
        strokeOverlayView.cursor = .crosshair
    }

    func showPick(_ rects: [CGRect]) {
        strokeOverlayView.ocrPreview = rects
    }

    func setCursor(_ cursor: NSCursor) {
        strokeOverlayView.cursor = cursor
    }

    func toggleWindowPickMode() {
        strokeOverlayView.isWindowPickMode.toggle()
        let pt = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        updateWindowHighlight(at: pt)
    }

    private func updateWindowHighlight(at pt: CGPoint) {
        guard strokeOverlayView.isWindowPickMode else {
            strokeOverlayView.pickedWindowRect = nil
            return
        }
        strokeOverlayView.pickedWindowRect = windowRects.first { $0.contains(pt) }
    }

    private func setupPerimeterAuroraLayer() {
        // Luminous AI Screen-Recognition perimeter glow (Sapphire -> Cyan -> Indigo-Violet -> Warm Amber)
        auroraGradientLayer.frame = bounds
        auroraGradientLayer.type = .axial
        auroraGradientLayer.colors = [
            NSColor(srgbRed: 0.28, green: 0.56, blue: 1.00, alpha: 0.88).cgColor,
            NSColor(srgbRed: 0.16, green: 0.85, blue: 0.96, alpha: 0.84).cgColor,
            NSColor(srgbRed: 0.56, green: 0.44, blue: 1.00, alpha: 0.86).cgColor,
            NSColor(srgbRed: 1.00, green: 0.76, blue: 0.32, alpha: 0.80).cgColor,
            NSColor(srgbRed: 0.28, green: 0.56, blue: 1.00, alpha: 0.88).cgColor
        ]
        auroraGradientLayer.locations = [0.0, 0.28, 0.55, 0.80, 1.0]
        auroraGradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        auroraGradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)

        let insetRect = bounds.insetBy(dx: 2.0, dy: 2.0)
        let borderPath = CGPath(roundedRect: insetRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        auroraMaskLayer.frame = bounds
        auroraMaskLayer.path = borderPath
        auroraMaskLayer.fillColor = nil
        auroraMaskLayer.strokeColor = NSColor.white.cgColor
        auroraMaskLayer.lineWidth = 4.0
        auroraMaskLayer.shadowColor = NSColor.white.cgColor
        auroraMaskLayer.shadowOpacity = 0.95
        auroraMaskLayer.shadowRadius = 11.0
        auroraMaskLayer.shadowOffset = .zero

        auroraGradientLayer.mask = auroraMaskLayer
        auroraGradientLayer.opacity = reduceMotion ? 0.55 : 0.0
        layer?.addSublayer(auroraGradientLayer)
    }

    func playEntranceAnimation() {
        strokeOverlayView.playEntranceAnimation()
        guard !reduceMotion else {
            auroraGradientLayer.opacity = 0.55
            return
        }
        fullScreenButton.layer?.playFade(appearing: true, from: CATransform3DMakeTranslation(0, -12, 0))

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0
        fade.toValue = 0.76
        fade.duration = 0.24
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        auroraGradientLayer.opacity = 0.76
        auroraGradientLayer.add(fade, forKey: "entranceFade")

        // Subtle breathing shimmer shift along the aurora perimeter while armed
        let shiftStart = CABasicAnimation(keyPath: "startPoint")
        shiftStart.fromValue = CGPoint(x: 0.0, y: 0.0)
        shiftStart.toValue = CGPoint(x: 0.35, y: 1.0)
        shiftStart.duration = 2.8
        shiftStart.autoreverses = true
        shiftStart.repeatCount = .infinity
        shiftStart.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        auroraGradientLayer.add(shiftStart, forKey: "auroraShiftStart")

        let shiftEnd = CABasicAnimation(keyPath: "endPoint")
        shiftEnd.fromValue = CGPoint(x: 1.0, y: 1.0)
        shiftEnd.toValue = CGPoint(x: 0.65, y: 0.0)
        shiftEnd.duration = 2.8
        shiftEnd.autoreverses = true
        shiftEnd.repeatCount = .infinity
        shiftEnd.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        auroraGradientLayer.add(shiftEnd, forKey: "auroraShiftEnd")
    }

    func playSettlementScanAnimation(
        gesture: RecognizedBrushGesture,
        targetRect: CGRect,
        duration: TimeInterval
    ) async {
        // Soften perimeter aura during target focus convergence
        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        auroraGradientLayer.opacity = 0.22
        CATransaction.commit()
        await strokeOverlayView.playSettlementScanAnimation(gesture: gesture, targetRect: targetRect, duration: duration)
    }

    /// Ends a scan sweep that is still running, because its result is ready.
    func finishSettlementScan() {
        strokeOverlayView.finishSettlementScan()
    }

    func stopAnimations() {
        auroraGradientLayer.removeAllAnimations()
        strokeOverlayView.stopAnimations()
    }

    func setFrozenBackdrop(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdropLayer.contents = image
        CATransaction.commit()
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        updateWindowHighlight(at: pt)
        updateHoverCursor(at: pt)
    }

    /// While a result can be adjusted, the cursor says what a drag at `pt` would do.
    private func updateHoverCursor(at pt: CGPoint) {
        guard canBeginStroke() else { return } // still reading: keep the arrow
        if let rect = strokeOverlayView.adjustRect {
            strokeOverlayView.cursor = Self.cursor(for: BrushOverlayController.selectionGrip(at: pt, in: rect))
        } else if strokeOverlayView.ocrPreview != nil {
            strokeOverlayView.cursor = strokeOverlayView.ocrHandle(at: pt) == nil ? .crosshair : .openHand
        }
    }

    private static func cursor(for grip: BrushOverlayController.SelectionGrip?) -> NSCursor {
        guard let grip else { return .arrow }
        if grip.isMove { return .openHand }
        let horizontal = grip.left || grip.right
        let vertical = grip.top || grip.bottom
        if horizontal && vertical { return .crosshair }
        return horizontal ? .resizeLeftRight : .resizeUpDown
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let rect = strokeOverlayView.adjustRect {
            if let grip = BrushOverlayController.selectionGrip(at: pt, in: rect) {
                adjustDrag = (grip, pt, rect)
            } else {
                onAdjustDismissed?()
            }
            return
        }
        if let (end, at) = strokeOverlayView.ocrHandle(at: pt) {
            guard canBeginStroke() else { return }
            handleDrag = (end, CGVector(dx: at.x - pt.x, dy: at.y - pt.y))
            strokeOverlayView.cursor = .closedHand
            return
        }
        guard !strokeOverlayView.isWindowPickMode, canBeginStroke() else { return }
        hideFullScreenButton()
        strokeInProgress = true
        strokeOverlayView.beginStroke(at: pt)
        onPenDown?()
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let drag = adjustDrag {
            let rect = BrushOverlayController.adjustedSelection(
                drag.startRect, grip: drag.grip, dx: pt.x - drag.start.x, dy: pt.y - drag.start.y, bounds: bounds
            )
            // Below ~12 pt the crop is rejected (and the card would silently keep the old image): stop shrinking there.
            if rect.width >= 12, rect.height >= 12 { strokeOverlayView.adjustRect = rect }
            return
        }
        if let handleDrag {
            onHandleDragged?(handleDrag.end, CGPoint(x: pt.x + handleDrag.offset.dx, y: pt.y + handleDrag.offset.dy))
            return
        }
        guard strokeInProgress, !strokeOverlayView.isWindowPickMode, strokeOverlayView.adjustRect == nil else { return }
        strokeOverlayView.appendPoint(pt)
        onPenMoved?(strokeOverlayView.points)
    }

    override func mouseUp(with event: NSEvent) {
        if strokeOverlayView.adjustRect != nil {
            if let drag = adjustDrag, let rect = strokeOverlayView.adjustRect, rect != drag.startRect {
                onAdjustFinished?(rect)
            }
            adjustDrag = nil
            return
        }
        if handleDrag != nil {
            handleDrag = nil
            strokeOverlayView.cursor = .openHand
            onHandleReleased?()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if strokeOverlayView.isWindowPickMode {
            if let rect = windowRects.first(where: { $0.contains(pt) }) {
                hideFullScreenButton()
                onRectPicked?(rect, "window")
            }
            return
        }
        guard strokeInProgress else { return }
        strokeInProgress = false
        let captured = strokeOverlayView.endStrokeForSettlement(at: pt)
        onPenUpWithPoints?(captured)
    }

    override func rightMouseDown(with event: NSEvent) {
        strokeOverlayView.reset()
        onPenCancelled?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            strokeOverlayView.reset()
            onPenCancelled?()
        } else if event.keyCode == 49 && !event.isARepeat {
            onSpacePressed?()
        } else if isAdjusting, event.keyCode == 36 || event.keyCode == 76 {
            onAdjustDismissed?()
        } else if let rect = strokeOverlayView.adjustRect, adjustDrag == nil, let step = Self.nudge(event.keyCode) {
            let points: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let moved = BrushOverlayController.adjustedSelection(rect, grip: .init(), dx: step.dx * points, dy: step.dy * points, bounds: bounds)
            strokeOverlayView.adjustRect = moved
            onAdjustNudged?(moved)
        }
    }

    private var isAdjusting: Bool { strokeOverlayView.adjustRect != nil || strokeOverlayView.ocrPreview != nil }

    private static func nudge(_ keyCode: UInt16) -> CGVector? {
        switch keyCode {
        case 123: return CGVector(dx: -1, dy: 0)
        case 124: return CGVector(dx: 1, dy: 0)
        case 125: return CGVector(dx: 0, dy: -1)
        case 126: return CGVector(dx: 0, dy: 1)
        default: return nil
        }
    }

    /// Before the main menu, whose Copy would find nothing to copy here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, isAdjusting, GlobalInputMonitor.isCopyChord(characters: event.charactersIgnoringModifiers, flags: event.modifierFlags) else {
            return super.performKeyEquivalent(with: event)
        }
        onAdjustCopied?()
        return true
    }
}

// MARK: - Smooth Bezier Luminous Ink + Stardust Particles + AI Scan Wave View

private final class BrushStrokeDrawingView: NSView {
    private struct SparkleParticle {
        var position: CGPoint
        var velocity: CGPoint
        var birthTime: TimeInterval
        var lifetime: TimeInterval
        var radius: CGFloat
        var hueTint: CGFloat
    }

    var invocationMode: BrushInvocationMode
    private let highlighterColor = NSColor(srgbRed: 1, green: 0.902, blue: 0, alpha: 1) // #FFE600
    private let shortcutLabel: String
    private let backingScale: CGFloat
    private let reduceMotion: Bool

    private(set) var points: [CGPoint] = []
    var livePick: [CGRect] = [] {
        didSet { if livePick != oldValue { changed() } }
    }
    // What is drawn follows what is meant (`goal…` below), a bit more with each frame, so that no phase starts with a jump.
    /// 0: ink as wide as the brush. 1: the words are known, so they are marked and the ink is a thin line.
    private var inkThinning: CGFloat = 0
    private var shownMarks: [CGRect] = []
    private var markAlpha: CGFloat = 0
    private var shownWindow: CGRect?
    /// How dark everything outside of what is taken is.
    private var dim: CGFloat = 0
    /// Handles and grips, once there is something to adjust.
    private var handles: CGFloat = 0
    private var lastFrame: TimeInterval?
    private var settledPoints: [CGPoint] = []
    private var liveGesture: RecognizedBrushGesture
    private var liveBoundingRect: CGRect = .zero
    private var lastClassifyTime: TimeInterval = 0

    // Animation state driven by ProMotion VSync CADisplayLink
    private var displayLink: CADisplayLink?
    private var entranceStartTime: TimeInterval = 0
    private var entranceProgress: CGFloat = 1.0

    private var sparkles: [SparkleParticle] = []
    private var lastSparkleSpawnPoint: CGPoint?

    // Settlement convergence & AI scan sweep state
    private var isPlayingSettlement = false
    private var settlementStartTime: TimeInterval = 0
    private var settlementDuration: TimeInterval = 0.25
    private var settlementProgress: CGFloat = 0.0
    private var settlementTargetRect: CGRect = .zero
    private var settlementContinuation: CheckedContinuation<Void, Never>?

    var isWindowPickMode = false {
        didSet { changed() }
    }
    var pickedWindowRect: CGRect? {
        didSet { if pickedWindowRect != oldValue { changed() } }
    }
    /// The delivered screenshot's selection, resizable until the user clicks outside it.
    var adjustRect: CGRect? {
        didSet { if adjustRect != oldValue { changed() } }
    }

    typealias StrokeEnd = BrushOverlayController.StrokeEnd

    /// A recognised highlighter result left on screen: where its text is, one rect per line in reading order.
    var ocrPreview: [CGRect]? {
        didSet { changed() }
    }

    /// Crosshair while drawing, the arrow while a stroke is read; the canvas swaps in adjust cursors on hover.
    var cursor: NSCursor = .crosshair {
        didSet {
            guard cursor != oldValue else { return }
            window?.invalidateCursorRects(for: self)
            cursor.set()
        }
    }

    /// The end of the marked text whose handle is under `pt`, and the middle of its bar.
    func ocrHandle(at pt: CGPoint) -> (StrokeEnd, CGPoint)? {
        guard let first = ocrPreview?.first, let last = ocrPreview?.last else { return nil }
        // The knob sticks out above the first line and below the last.
        func distance(_ x: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { hypot(pt.x - x, max(low - pt.y, pt.y - high, 0)) }
        let a = distance(first.minX, first.minY, first.maxY + Self.knobRadius * 2), b = distance(last.maxX, last.minY - Self.knobRadius * 2, last.maxY)
        guard min(a, b) <= 9 else { return nil }
        return a <= b ? (.start, CGPoint(x: first.minX, y: first.midY)) : (.end, CGPoint(x: last.maxX, y: last.midY))
    }

    private static let knobRadius: CGFloat = 5

    init(
        frame: CGRect,
        invocationMode: BrushInvocationMode,
        shortcutLabel: String,
        backingScale: CGFloat,
        reduceMotion: Bool
    ) {
        self.invocationMode = invocationMode
        self.shortcutLabel = shortcutLabel
        self.backingScale = backingScale
        self.reduceMotion = reduceMotion
        self.liveGesture = (invocationMode == .forceScreenshot) ? .lasso : .highlighter
        super.init(frame: frame)
        self.wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func playEntranceAnimation() {
        if reduceMotion {
            entranceProgress = 1.0
            needsDisplay = true
            return
        }
        entranceStartTime = ProcessInfo.processInfo.systemUptime
        entranceProgress = 0.0
        ensureDisplayLinkRunning()
        needsDisplay = true
    }

    func stopAnimations() {
        displayLink?.invalidate()
        displayLink = nil
        if let cont = settlementContinuation {
            settlementContinuation = nil
            cont.resume()
        }
    }

    func finishSettlementScan() {
        isPlayingSettlement = false
        if let cont = settlementContinuation {
            settlementContinuation = nil
            cont.resume()
        }
    }

    private func ensureDisplayLinkRunning() {
        guard displayLink == nil, !reduceMotion else { return }
        let link = self.displayLink(target: self, selector: #selector(stepAnimationFrame(_:)))
        link.add(to: .main, forMode: .common)
        self.displayLink = link
        lastFrame = nil
    }

    private func changed() {
        ensureDisplayLinkRunning()
        needsDisplay = true
    }

    // MARK: - What everything moves towards

    private var goalMarks: [CGRect] { points.isEmpty ? ocrPreview ?? livePick : livePick }

    private var goalDim: CGFloat {
        if adjustRect != nil { return 0.35 }
        if isPlayingSettlement { return liveGesture == .lasso ? 0.3 : 0.14 }
        if !points.isEmpty { return liveGesture == .lasso ? 0.26 : 0 }
        if ocrPreview != nil || isWindowPickMode && pickedWindowRect != nil { return 0.3 }
        return settledPoints.isEmpty ? 0 : 0.14
    }

    /// One step of `dt` seconds; false when everything has arrived. By time, not by frame: the same at 60 and 120 Hz.
    private func follow(_ dt: Double) -> Bool {
        var moving = false
        func move(_ value: inout CGFloat, to goal: CGFloat, within seconds: Double) {
            value = goal + (value - goal) * exp(-dt / seconds)
            if abs(value - goal) < 0.005 { value = goal } else { moving = true }
        }
        let marks = goalMarks
        move(&dim, to: goalDim, within: 0.05)
        move(&inkThinning, to: livePick.isEmpty ? 0 : 1, within: 0.04)
        move(&markAlpha, to: marks.isEmpty ? 0 : 1, within: 0.04)
        move(&handles, to: points.isEmpty && (adjustRect != nil || ocrPreview != nil) ? 1 : 0, within: 0.05)
        if !marks.isEmpty {
            shownMarks = BrushOverlayController.glide(shownMarks, to: marks, by: 1 - exp(-dt / 0.035))
            if shownMarks != marks { moving = true }
        } else if markAlpha == 0 {
            shownMarks = []
        }
        if let goal = pickedWindowRect {
            shownWindow = shownWindow.map { BrushOverlayController.glide($0, to: goal, by: 1 - exp(-dt / 0.04)) } ?? goal
            if shownWindow != goal { moving = true }
        } else if dim == 0 || !points.isEmpty {
            shownWindow = nil
        }
        return moving
    }

    @objc fileprivate func stepAnimationFrame(_ link: CADisplayLink?) {
        let now = ProcessInfo.processInfo.systemUptime
        // A frame that came late moves everything further; one after a pause counts as a single frame. Tests step without a link.
        let dt = link == nil ? 1.0 / 60 : min(max(now - (lastFrame ?? now - link!.duration), 0.001), 0.05)
        lastFrame = now
        var keepRunning = follow(dt)

        // 1. Entrance pill slide-up & fade
        if entranceProgress < 1.0 {
            let t = min(1.0, max(0.0, (now - entranceStartTime) / 0.22))
            // Cubic ease-out (0.16, 1, 0.3, 1) approximation: 1 - (1 - t)^3.4
            entranceProgress = CGFloat(1.0 - pow(1.0 - t, 3.4))
            if t < 1.0 { keepRunning = true }
        }

        // 2. Stardust particle decay
        if !sparkles.isEmpty {
            sparkles.removeAll { (now - $0.birthTime) >= $0.lifetime }
            for i in sparkles.indices {
                sparkles[i].position.x += sparkles[i].velocity.x * dt
                sparkles[i].position.y += sparkles[i].velocity.y * dt
            }
            if !sparkles.isEmpty {
                keepRunning = true
            }
        }

        // 3. Post-stroke convergence & AI scan wave
        if isPlayingSettlement {
            let rawT = min(1.0, max(0.0, (now - settlementStartTime) / max(settlementDuration, 0.05)))
            settlementProgress = CGFloat(rawT)
            if rawT >= 1.0 {
                finishSettlementScan()
            } else {
                keepRunning = true
            }
        }

        needsDisplay = true

        if !keepRunning { // a pen that rests costs nothing; the next point starts it again
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    func beginStroke(at pt: CGPoint) {
        guard !isPlayingSettlement else { return }
        points = [pt]
        livePick = []
        inkThinning = reduceMotion ? 0 : 1 // the ink swells from a thin line, like a pen being pressed down
        settledPoints.removeAll()
        liveBoundingRect = CGRect(origin: pt, size: CGSize(width: 1, height: 1))
        liveGesture = (invocationMode == .forceScreenshot) ? .lasso : .highlighter
        lastClassifyTime = 0
        lastSparkleSpawnPoint = pt
        spawnSparkles(at: pt, count: 3)
        ensureDisplayLinkRunning()
        needsDisplay = true
    }

    func appendPoint(_ pt: CGPoint) {
        guard !isPlayingSettlement else { return }
        if let last = points.last, hypot(pt.x - last.x, pt.y - last.y) < 2.0 {
            return
        }
        points.append(pt)
        let minX = min(liveBoundingRect.minX, pt.x)
        let minY = min(liveBoundingRect.minY, pt.y)
        let maxX = max(liveBoundingRect.maxX, pt.x)
        let maxY = max(liveBoundingRect.maxY, pt.y)
        liveBoundingRect = CGRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))

        if !reduceMotion {
            let distSinceSpawn = lastSparkleSpawnPoint.map { hypot(pt.x - $0.x, pt.y - $0.y) } ?? 999
            if distSinceSpawn >= 14.0 {
                lastSparkleSpawnPoint = pt
                spawnSparkles(at: pt, count: 2)
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        if invocationMode == .smart && (now - lastClassifyTime) >= 0.06 {
            lastClassifyTime = now
            liveGesture = StrokeClassifier.classify(points: points, invocationMode: .smart, brushWidth: 26.0).gesture
        }

        ensureDisplayLinkRunning()
        needsDisplay = true
    }

    private func spawnSparkles(at pt: CGPoint, count: Int) {
        guard !reduceMotion else { return }
        let now = ProcessInfo.processInfo.systemUptime
        for i in 0..<count {
            let angle = CGFloat((now * 17.0 + Double(i) * 2.1).truncatingRemainder(dividingBy: Double.pi * 2.0))
            let offsetR = CGFloat(3 + (i * 4) % 9)
            let p = SparkleParticle(
                position: CGPoint(x: pt.x + cos(angle) * offsetR, y: pt.y + sin(angle) * offsetR),
                velocity: CGPoint(x: cos(angle) * 14.0, y: sin(angle) * 16.0 + 8.0),
                birthTime: now,
                lifetime: 0.38,
                radius: CGFloat(1.6 + Double(i % 3) * 0.65),
                hueTint: CGFloat(i % 2)
            )
            sparkles.append(p)
        }
        if sparkles.count > 38 {
            sparkles.removeFirst(sparkles.count - 38)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: cursor)
    }

    func endStrokeForSettlement(at pt: CGPoint) -> [CGPoint] {
        points.append(pt)
        let captured = points
        settledPoints = points
        points.removeAll()
        needsDisplay = true
        return captured
    }

    func playSettlementScanAnimation(
        gesture: RecognizedBrushGesture,
        targetRect: CGRect,
        duration: TimeInterval
    ) async {
        guard !reduceMotion, targetRect.width >= 6, targetRect.height >= 6 else {
            return
        }
        self.liveGesture = gesture
        self.settlementTargetRect = targetRect
        self.settlementDuration = duration
        self.settlementStartTime = ProcessInfo.processInfo.systemUptime
        self.settlementProgress = 0.0
        self.isPlayingSettlement = true
        ensureDisplayLinkRunning()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            self.settlementContinuation = continuation
        }
    }

    func reset() {
        points.removeAll()
        settledPoints.removeAll()
        livePick = []
        sparkles.removeAll()
        isPlayingSettlement = false
        changed()
    }

    // MARK: - Smooth Quadratic Midpoint Bezier Curve Builder

    private func buildSmoothBezierPath(from pts: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.line(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let mid = CGPoint(
                x: (pts[i].x + pts[i + 1].x) * 0.5,
                y: (pts[i].y + pts[i + 1].y) * 0.5
            )
            path.curve(
                to: mid,
                controlPoint1: pts[i],
                controlPoint2: pts[i]
            )
        }
        if let last = pts.last {
            path.line(to: last)
        }
        return path
    }

    // MARK: - Custom CoreGraphics AI Screen-Recognition Renderer

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if reduceMotion { _ = follow(.infinity) }

        if let rect = adjustRect {
            drawAdjustableSelection(in: ctx, rect: rect)
            return
        }

        if isPlayingSettlement {
            drawSettlementConvergenceAndScan(in: ctx)
            return
        }

        if points.isEmpty {
            if ocrPreview != nil {
                drawOCRPreview(in: ctx, shownMarks)
                return
            }
            if let rect = shownWindow {
                drawDim(in: ctx, around: [rect])
                drawGlowingSelectionFrame(in: ctx, rect: rect, alpha: min(1, dim / 0.3))
            } else if !settledPoints.isEmpty {
                drawDim(in: ctx, around: shownMarks.map(Self.markBox))
            }
            // After pen-up the stroke moves to settledPoints; don't re-prompt "draw" while recognizing.
            if settledPoints.isEmpty { drawReadyHintPill(in: ctx) }
            drawMarkedText(shownMarks, alpha: markAlpha)
            return
        }
        // 1. Smoothly interpolated outer vignette spotlight when circling / lassoing
        if liveGesture == .highlighter, !shownMarks.isEmpty {
            drawDim(in: ctx, around: shownMarks.map(Self.markBox)) // what the last stroke took goes, together with its darkness
        } else if liveBoundingRect.width > 6 && liveBoundingRect.height > 6 {
            let spotlightRect = liveBoundingRect.insetBy(dx: -3, dy: -3)
            drawDim(in: ctx, around: [spotlightRect], radius: 12)
            drawGlowingSelectionFrame(in: ctx, rect: spotlightRect, alpha: min(1.0, dim * 3.4))
        }
        drawMarkedText(shownMarks, alpha: markAlpha)
        guard points.count >= 2 else { return }

        // 2. Multi-Layer Luminous AI Ink Trail
        let smoothPath = buildSmoothBezierPath(from: points)
        switch liveGesture {
        case .highlighter:
            ctx.saveGState()
            highlighterColor.withAlphaComponent(0.18 * (1 - inkThinning)).setStroke()
            smoothPath.lineWidth = 33.0
            smoothPath.stroke()

            // Once the words are marked, the ink only shows the way of the pen: a wide band would seem to take the next line too.
            highlighterColor.withAlphaComponent(0.42 + 0.3 * inkThinning).setStroke()
            smoothPath.lineWidth = 24.0 - 19.0 * inkThinning
            smoothPath.stroke()

            NSColor.white.withAlphaComponent(0.86).setStroke()
            smoothPath.lineWidth = 2.0
            smoothPath.stroke()
            ctx.restoreGState()

        case .lasso:
            ctx.saveGState()
            NSColor(srgbRed: 0.24, green: 0.72, blue: 1.0, alpha: 0.28).setStroke()
            smoothPath.lineWidth = 10.0
            smoothPath.stroke()

            NSColor(srgbRed: 0.42, green: 0.62, blue: 1.0, alpha: 0.85).setStroke()
            smoothPath.lineWidth = 3.2
            smoothPath.stroke()

            NSColor.white.withAlphaComponent(0.92).setStroke()
            smoothPath.lineWidth = 1.3
            smoothPath.stroke()
            ctx.restoreGState()
        }

        // 3. Stardust micro-sparkles & luminous pen-tip orb
        drawSparkles(in: ctx)
        if let tip = points.last {
            drawLuminousTipOrb(in: ctx, at: tip)
            drawModeAndDimensionBadge(at: tip)
        }
    }

    private func drawSettlementConvergenceAndScan(in ctx: CGContext) {
        let t = min(max(settlementProgress, 0), 1)
        // Quintic ease-out for stroke contraction into rounded target frame
        let morph = 1.0 - pow(1.0 - t, 4.0)
        let target = settlementTargetRect
        let cornerR: CGFloat = min(12.0, min(target.width, target.height) * 0.28)

        // 1. Soft spotlight dim around converged target region
        drawDim(in: ctx, around: [target], radius: cornerR)
        drawMarkedText(shownMarks, alpha: markAlpha)

        // 2. Morphing hand-drawn ink -> fading as it snaps onto the target perimeter
        if settledPoints.count >= 2 && morph < 0.96 {
            let center = CGPoint(x: target.midX, y: target.midY)
            let morphedPts: [CGPoint] = settledPoints.map { pt in
                // Project each stroke point smoothly toward nearest point on target rounded rect boundary
                let clampedX = min(max(pt.x, target.minX), target.maxX)
                let clampedY = min(max(pt.y, target.minY), target.maxY)
                let snapPt: CGPoint
                if liveGesture == .highlighter {
                    snapPt = CGPoint(x: clampedX, y: center.y + (pt.y - center.y) * 0.25)
                } else {
                    let dLeft = abs(pt.x - target.minX)
                    let dRight = abs(target.maxX - pt.x)
                    let dBottom = abs(pt.y - target.minY)
                    let dTop = abs(target.maxY - pt.y)
                    let m = min(min(dLeft, dRight), min(dBottom, dTop))
                    if m == dLeft { snapPt = CGPoint(x: target.minX, y: clampedY) }
                    else if m == dRight { snapPt = CGPoint(x: target.maxX, y: clampedY) }
                    else if m == dBottom { snapPt = CGPoint(x: clampedX, y: target.minY) }
                    else { snapPt = CGPoint(x: clampedX, y: target.maxY) }
                }
                return CGPoint(
                    x: pt.x + (snapPt.x - pt.x) * morph,
                    y: pt.y + (snapPt.y - pt.y) * morph
                )
            }
            let morphedPath = buildSmoothBezierPath(from: morphedPts)
            let trailAlpha = (1.0 - morph) * 0.65
            if liveGesture == .highlighter {
                highlighterColor.withAlphaComponent(trailAlpha * 0.55).setStroke()
                morphedPath.lineWidth = 22.0 * (1.0 - morph * 0.55)
                morphedPath.stroke()
            } else {
                NSColor(srgbRed: 0.30, green: 0.76, blue: 1.0, alpha: trailAlpha).setStroke()
                morphedPath.lineWidth = 4.0 * (1.0 - morph * 0.4)
                morphedPath.stroke()
            }
        }

        // 3. Luminous AI Scan Wave sweeping cleanly across targetRect
        ctx.saveGState()
        let clipPath = CGPath(roundedRect: target, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
        ctx.addPath(clipPath)
        ctx.clip()

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let isHorizontalScan = (liveGesture == .highlighter && target.width >= target.height * 1.6)
        let scanEase = t < 0.5 ? (2.0 * t * t) : (1.0 - pow(-2.0 * t + 2.0, 2.0) * 0.5)

        if isHorizontalScan {
            let beamX = target.minX - 30 + (target.width + 60) * scanEase
            let gradColors = [
                NSColor(srgbRed: 0.25, green: 0.78, blue: 1.0, alpha: 0.0).cgColor,
                NSColor(srgbRed: 0.35, green: 0.72, blue: 1.0, alpha: 0.26).cgColor,
                NSColor(srgbRed: 0.82, green: 0.96, blue: 1.0, alpha: 0.62).cgColor,
                NSColor(srgbRed: 0.25, green: 0.78, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 0.55, 0.88, 1.0]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: beamX - 64, y: target.midY),
                    end: CGPoint(x: beamX + 12, y: target.midY),
                    options: []
                )
            }
        } else {
            // Top-to-bottom sweep (in AppKit bottom-left coordinates: maxY -> minY)
            let beamY = target.maxY + 24 - (target.height + 48) * scanEase
            let gradColors = [
                NSColor(srgbRed: 0.25, green: 0.78, blue: 1.0, alpha: 0.0).cgColor,
                NSColor(srgbRed: 0.38, green: 0.68, blue: 1.0, alpha: 0.24).cgColor,
                NSColor(srgbRed: 0.85, green: 0.96, blue: 1.0, alpha: 0.58).cgColor,
                NSColor(srgbRed: 0.25, green: 0.78, blue: 1.0, alpha: 0.0).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 0.55, 0.88, 1.0]) {
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: target.midX, y: beamY + 56),
                    end: CGPoint(x: target.midX, y: beamY - 10),
                    options: []
                )
            }
        }
        ctx.restoreGState()

        // 4. Crisp glowing target frame
        drawGlowingSelectionFrame(in: ctx, rect: target, alpha: min(1.0, morph * 1.25))
        drawSparkles(in: ctx)
    }

    private func drawGlowingSelectionFrame(in ctx: CGContext, rect: CGRect, alpha: CGFloat) {
        let r = min(12.0, min(rect.width, rect.height) * 0.28)
        ctx.saveGState()
        let glowPath = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        NSColor(srgbRed: 0.32, green: 0.75, blue: 1.0, alpha: 0.34 * alpha).setStroke()
        glowPath.lineWidth = 5.0
        glowPath.stroke()

        NSColor.white.withAlphaComponent(0.92 * alpha).setStroke()
        glowPath.lineWidth = 1.6
        glowPath.stroke()
        ctx.restoreGState()
    }

    /// Darkens everything but `holes`, which may overlap.
    private func drawDim(in ctx: CGContext, around holes: [CGRect], radius: CGFloat = 0) {
        guard dim > 0 else { return }
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(dim).cgColor)
        ctx.fill(bounds)
        ctx.setBlendMode(.clear)
        for hole in holes {
            let r = min(radius, hole.width / 2, hole.height / 2)
            ctx.addPath(CGPath(roundedRect: hole, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    private func drawAdjustableSelection(in ctx: CGContext, rect: CGRect) {
        drawDim(in: ctx, around: [rect])
        ctx.saveGState()
        ctx.setStrokeColor(NSColor(srgbRed: 0.32, green: 0.75, blue: 1.0, alpha: 1).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(rect)

        // 8 grips: corners + edge midpoints
        let s: CGFloat = 7 * handles
        for x in [rect.minX, rect.midX, rect.maxX] {
            for y in [rect.minY, rect.midY, rect.maxY] where !(x == rect.midX && y == rect.midY) {
                let grip = CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fill(grip)
                ctx.stroke(grip)
            }
        }
        ctx.restoreGState()

        let label = L(
            "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))  ·  Drag or ←↑↓→ to adjust · ⌘C copies · ↩ finishes",
            "\(Int(rect.width.rounded())) × \(Int(rect.height.rounded()))  ·  拖动或方向键调整 · ⌘C 复制 · ↩ 完成"
        ) as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attrs)
        var pill = CGRect(x: rect.minX, y: rect.maxY + 6, width: size.width + 16, height: size.height + 6)
        if pill.maxY > bounds.maxY - 4 { pill.origin.y = rect.minY - pill.height - 6 }
        if pill.minY < bounds.minY + 4 { pill.origin.y = rect.maxY - pill.height - 6 }
        pill.origin.x = min(max(pill.minX, bounds.minX + 4), bounds.maxX - pill.width - 4)
        ctx.setAlpha(handles)
        NSColor(calibratedWhite: 0.09, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
        label.draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 3), withAttributes: attrs)
        ctx.setAlpha(1)
    }

    private static func markBox(_ rect: CGRect) -> CGRect { rect.insetBy(dx: -3, dy: -2) }

    /// Text marked like with a highlighter pen.
    private func drawMarkedText(_ rects: [CGRect], alpha: CGFloat) {
        guard alpha > 0 else { return }
        for rect in rects {
            let path = NSBezierPath(roundedRect: Self.markBox(rect), xRadius: 3, yRadius: 3)
            highlighterColor.withAlphaComponent(0.3 * alpha).setFill()
            path.fill()
            highlighterColor.withAlphaComponent(0.9 * alpha).setStroke()
            path.lineWidth = 1.2
            path.stroke()
        }
    }

    private func drawOCRPreview(in ctx: CGContext, _ rects: [CGRect]) {
        // 1. Dim everything except the text that was read.
        drawDim(in: ctx, around: rects.map(Self.markBox))
        drawMarkedText(rects, alpha: markAlpha)

        // 2. A bar with a knob at both ends, like a text selection.
        if let first = rects.first, let last = rects.last {
            let r = Self.knobRadius * handles
            let a = Self.markBox(first), b = Self.markBox(last)
            for (x, box, knobY) in [(a.minX, a, a.maxY + r), (b.maxX, b, b.minY - r)] {
                NSColor(srgbRed: 0.2, green: 0.55, blue: 1.0, alpha: 1).setFill()
                NSBezierPath(rect: CGRect(x: x - 1.25, y: box.minY, width: 2.5 * handles, height: box.height)).fill()
                let knob = NSBezierPath(ovalIn: CGRect(x: x - r, y: knobY - r, width: r * 2, height: r * 2))
                knob.fill()
                NSColor.white.setStroke()
                knob.lineWidth = 1.5
                knob.stroke()
            }
        }
        drawReadyHintPill(in: ctx)
    }

    private func drawSparkles(in ctx: CGContext) {
        guard !sparkles.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        ctx.saveGState()
        for sp in sparkles {
            let age = max(0, now - sp.birthTime)
            let progress = CGFloat(min(1.0, age / sp.lifetime))
            let alpha = (1.0 - progress) * (1.0 - progress) * 0.88
            let radius = sp.radius * (1.0 - progress * 0.45)
            let color = sp.hueTint < 0.5
                ? NSColor(srgbRed: 0.78, green: 0.94, blue: 1.0, alpha: alpha)
                : NSColor(srgbRed: 1.0, green: 0.93, blue: 0.72, alpha: alpha)
            ctx.setFillColor(color.cgColor)
            let dotRect = CGRect(x: sp.position.x - radius, y: sp.position.y - radius, width: radius * 2, height: radius * 2)
            ctx.fillEllipse(in: dotRect)
        }
        ctx.restoreGState()
    }

    private func drawLuminousTipOrb(in ctx: CGContext, at pt: CGPoint) {
        ctx.saveGState()
        let outerR: CGFloat = 11.0
        ctx.setFillColor(NSColor(srgbRed: 0.45, green: 0.84, blue: 1.0, alpha: 0.28).cgColor)
        ctx.fillEllipse(in: CGRect(x: pt.x - outerR, y: pt.y - outerR, width: outerR * 2, height: outerR * 2))

        let innerR: CGFloat = 3.8
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
        ctx.fillEllipse(in: CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2))
        ctx.restoreGState()
    }

    private func drawReadyHintPill(in ctx: CGContext) {
        let hint: String
        switch (isWindowPickMode, invocationMode) {
        case _ where ocrPreview != nil:
            hint = L(
                "✦ Drag either end to adjust  ·  Draw again to replace  ·  Click outside or Esc when done",
                "✦ 拖动两端逐字调整  ·  重新涂抹可替换  ·  点击空白处或按 Esc 完成"
            )
        case (true, _):
            hint = L(
                "✦ Click a window to capture  ·  Space for brush  ·  Esc to cancel",
                "✦ 点击窗口截图  ·  按空格切回画笔  ·  Esc 取消"
            )
        case (false, .smart):
            hint = L(
                "✦ Screen Brush  ·  Highlight text / Circle area / Space for window  ·  Press \(shortcutLabel) or Esc to cancel",
                "✦ 屏幕画笔  ·  涂抹取字 / 画圈截图 / 空格选窗口  ·  再按 \(shortcutLabel) 或 Esc 取消"
            )
        case (false, .forceScreenshot):
            hint = L(
                "✦ Circle an area to capture  ·  Space for window  ·  Right-click or Esc to cancel",
                "✦ 画圈截取区域  ·  空格选窗口  ·  右键或 Esc 取消"
            )
        case (false, .forceOCR):
            hint = L(
                "✦ Highlight text to extract (OCR)  ·  Space for window  ·  Right-click or Esc to cancel",
                "✦ 涂抹提取文字（OCR）  ·  空格选窗口  ·  右键或 Esc 取消"
            )
        }

        let p = ocrPreview != nil ? handles : entranceProgress
        let ySlide = (1.0 - p) * -12.0
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95 * p)
        ]
        let size = (hint as NSString).size(withAttributes: attrs)
        let pillRect = CGRect(
            x: bounds.midX - (size.width + 32) * 0.5,
            y: 44 + ySlide,
            width: size.width + 32,
            height: size.height + 16
        )

        ctx.saveGState()
        let bg = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height * 0.5, yRadius: pillRect.height * 0.5)
        NSColor(calibratedWhite: 0.08, alpha: 0.82 * p).setFill()
        bg.fill()
        NSColor(srgbRed: 0.42, green: 0.76, blue: 1.0, alpha: 0.36 * p).setStroke()
        bg.lineWidth = 1.0
        bg.stroke()
        (hint as NSString).draw(at: CGPoint(x: pillRect.minX + 16, y: pillRect.minY + 8), withAttributes: attrs)
        ctx.restoreGState()
    }

    private func computeModeBadgeLayout(at cursor: CGPoint) -> (rect: CGRect, label: String, attrs: [NSAttributedString.Key: Any]) {
        let label: String
        if liveGesture == .lasso {
            let pxW = Int(round(liveBoundingRect.width * backingScale))
            let pxH = Int(round(liveBoundingRect.height * backingScale))
            label = L("✦ Screenshot · \(pxW) × \(pxH)", "✦ 圈选截图 · \(pxW) × \(pxH)")
        } else {
            label = L("✦ Extract Text", "✦ 涂抹取字")
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = (label as NSString).size(withAttributes: attrs)
        var badgeRect = CGRect(
            x: cursor.x + 15,
            y: cursor.y - size.height - 17,
            width: size.width + 18,
            height: size.height + 9
        )
        if badgeRect.maxX > bounds.maxX - 10 {
            badgeRect.origin.x = cursor.x - badgeRect.width - 15
        }
        if badgeRect.minY < bounds.minY + 10 {
            badgeRect.origin.y = cursor.y + 15
        }
        return (badgeRect, label, attrs)
    }

    private func drawModeAndDimensionBadge(at cursor: CGPoint) {
        let layout = computeModeBadgeLayout(at: cursor)
        let badgeRect = layout.rect
        let bgColor = (liveGesture == .highlighter)
            ? NSColor(calibratedWhite: 0.09, alpha: 0.88)
            : NSColor(srgbRed: 0.16, green: 0.48, blue: 0.96, alpha: 0.92)
        let bgPath = NSBezierPath(roundedRect: badgeRect, xRadius: badgeRect.height * 0.5, yRadius: badgeRect.height * 0.5)
        bgColor.setFill()
        bgPath.fill()
        NSColor.white.withAlphaComponent(0.22).setStroke()
        bgPath.lineWidth = 0.8
        bgPath.stroke()
        (layout.label as NSString).draw(
            at: CGPoint(x: badgeRect.minX + 9, y: badgeRect.minY + 4.5),
            withAttributes: layout.attrs
        )
    }
}

/// Lets the first of two racing tasks resume a continuation.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

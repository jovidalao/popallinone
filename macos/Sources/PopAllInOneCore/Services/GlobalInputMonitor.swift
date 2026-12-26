import Foundation
import AppKit
import CoreGraphics
import os.log

public struct SelectionGestureEvent: Sendable {
    public let gestureID: UInt64
    public let downPoint: CGPoint
    public let upPoint: CGPoint
    public let dragDistance: CGFloat
    public let originPID: pid_t
    public let originBundleID: String?
    public let originAppName: String?
    public let windowFrameAtDown: CGRect?
    public let clickCount: Int
    public let isShiftSelection: Bool

    public init(
        gestureID: UInt64,
        downPoint: CGPoint,
        upPoint: CGPoint,
        dragDistance: CGFloat = 0,
        originPID: pid_t,
        originBundleID: String?,
        originAppName: String?,
        windowFrameAtDown: CGRect?,
        clickCount: Int,
        isShiftSelection: Bool = false
    ) {
        self.gestureID = gestureID
        self.downPoint = downPoint
        self.upPoint = upPoint
        self.dragDistance = dragDistance
        self.originPID = originPID
        self.originBundleID = originBundleID
        self.originAppName = originAppName
        self.windowFrameAtDown = windowFrameAtDown
        self.clickCount = clickCount
        self.isShiftSelection = isShiftSelection
    }
}

@MainActor
public final class GlobalInputMonitor {
    private static let logger = Logger(subsystem: "com.popallinone.app", category: "InputMonitor")

    public var onPotentialSelectionGesture: ((SelectionGestureEvent) -> Void)?
    public var onOutsideInteractionForTransientDismiss: ((_ appKitPoint: CGPoint?) -> Void)?
    public var isPointInsideIgnoredPopWindow: ((_ appKitPoint: CGPoint) -> Bool)?
    /// Ignored windows that are not floating panels themselves (Settings, History…): a click there never starts
    /// a selection, but it still closes the transient capsule, e.g. the one opened by Settings' 「在桌面预览」.
    public var isPointInsideOwnAppWindow: ((_ appKitPoint: CGPoint) -> Bool)?
    /// Set true while a keyboard-summoned capsule owns local keyboard focus so global keyDown dismissal never races with navigation.
    public var suppressKeyDownDismiss: Bool = false
    /// Second ⌘C within `doubleCopyInterval` in another app. Passes the clipboard change count seen at the first ⌘C,
    /// so the handler can wait for the second copy to land instead of trusting stale clipboard content.
    public var onDoubleCopy: ((_ changeCountAtFirstCopy: Int) -> Void)?
    nonisolated static let doubleCopyInterval: TimeInterval = 0.4
    private var lastCopyKey: (timestamp: TimeInterval, changeCount: Int)?

    private static let windowSnapshotQueue = DispatchQueue(label: "com.popallinone.input.windowsnapshot", qos: .userInteractive)

    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?

    private var nextGestureID: UInt64 = 0
    private var activeGestureID: UInt64 = 0
    private var mouseDownPoint: CGPoint?
    private var lastDraggedPoint: CGPoint?
    private var mouseDownTimestamp: TimeInterval = 0
    private var lastMouseUpTimestamp: TimeInterval = -10
    private var maxDragDistance: CGFloat = 0
    /// Shortest drag that counts as a selection.
    private let minimumDragDistance: CGFloat = 3.0
    private var cumulativeDragArcLength: CGFloat = 0
    private var lastClickCount: Int = 1
    private var mouseDownHadShift: Bool = false
    private var suppressTriggeredDuringGesture: Bool = false
    /// Every drag-and-drop writes the drag pasteboard when it starts, so a new count at mouse-up means the user moved a
    /// file, picture or piece of text and selected nothing.
    var dragPasteboardCount: () -> Int = { NSPasteboard(name: .drag).changeCount }
    private var dragCountAtDown = 0
    private var originPIDAtDown: pid_t = 0
    private var originBundleIDAtDown: String?
    private var originAppNameAtDown: String?
    private var windowFrameAtDown: CGRect?

    // Trackpad / Magic Mouse micro-scroll & momentum guard state
    private var accumulatedScrollDistance: CGFloat = 0
    private var lastScrollEventTimestamp: TimeInterval = -10

    public var isMonitoringActive: Bool {
        globalMouseMonitor != nil && localMouseMonitor != nil
    }

    public init() {}

    private static func screenLocation(for event: NSEvent) -> CGPoint {
        if let win = event.window {
            return win.convertPoint(toScreen: event.locationInWindow)
        }
        let loc = event.locationInWindow
        if loc.x.isFinite && loc.y.isFinite && (loc != .zero || NSEvent.mouseLocation == .zero) {
            return loc
        }
        return NSEvent.mouseLocation
    }

    private static func effectiveScrollDelta(for event: NSEvent) -> CGPoint {
        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        return CGPoint(x: event.scrollingDeltaX * scale, y: event.scrollingDeltaY * scale)
    }

    public func start() {
        stop()

        let mouseMask: NSEvent.EventTypeMask = [
            .leftMouseDown,
            .leftMouseDragged,
            .leftMouseUp,
            .rightMouseDown,
            .otherMouseDown,
            .scrollWheel
        ]

        // AppKit NSEvent global mouse monitors do NOT require Input Monitoring TCC and never get disabled by WindowServer.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMask) { [weak self] event in
            // Capture exact event-time coordinates, modifiers, clickCount, scroll phase, and timestamp synchronously!
            let point = Self.screenLocation(for: event)
            let type = event.type
            let modifiers = event.modifierFlags
            let timestamp = event.timestamp
            let clicks: Int
            switch type {
            case .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown:
                clicks = event.clickCount
            default:
                clicks = 1
            }
            let scrollDelta = (type == .scrollWheel) ? Self.effectiveScrollDelta(for: event) : .zero
            let isMomentum = (type == .scrollWheel) ? !event.momentumPhase.isEmpty : false

            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.processSyntheticGestureStep(
                        type: type,
                        screenPoint: point,
                        clickCount: clicks,
                        modifierFlags: modifiers,
                        eventTimestamp: timestamp,
                        scrollDelta: scrollDelta,
                        isMomentumScroll: isMomentum
                    )
                }
            } else {
                Task { @MainActor in
                    self?.processSyntheticGestureStep(
                        type: type,
                        screenPoint: point,
                        clickCount: clicks,
                        modifierFlags: modifiers,
                        eventTimestamp: timestamp,
                        scrollDelta: scrollDelta,
                        isMomentumScroll: isMomentum
                    )
                }
            }
        }

        // Local monitor allows practicing text selection inside OnboardingWindow's test field while ignoring floating panels.
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask) { [weak self] event in
            let point = Self.screenLocation(for: event)
            let clicks: Int
            switch event.type {
            case .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown:
                clicks = event.clickCount
            default:
                clicks = 1
            }
            let scrollDelta = (event.type == .scrollWheel) ? Self.effectiveScrollDelta(for: event) : .zero
            let isMomentum = (event.type == .scrollWheel) ? !event.momentumPhase.isEmpty : false
            self?.processSyntheticGestureStep(
                type: event.type,
                screenPoint: point,
                clickCount: clicks,
                modifierFlags: event.modifierFlags,
                eventTimestamp: event.timestamp,
                scrollDelta: scrollDelta,
                isMomentumScroll: isMomentum
            )
            return event
        }

        refreshKeyMonitorIfTrusted()
        Self.logger.info("GlobalInputMonitor started (globalMouse=\(self.globalMouseMonitor != nil), localMouse=\(self.localMouseMonitor != nil))")
    }

    /// Re-installs global keyDown dismissal monitor once Accessibility permission is granted.
    public func refreshKeyMonitorIfTrusted() {
        guard globalKeyMonitor == nil, AXIsProcessTrusted() else { return }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Check ⌘ first: plain typing then skips the keyboard-layout lookup behind charactersIgnoringModifiers.
            let isCopy = !event.isARepeat && event.modifierFlags.contains(.command)
                && Self.isCopyChord(characters: event.charactersIgnoringModifiers, flags: event.modifierFlags)
            let timestamp = event.timestamp
            let sourcePID = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0
            // Every keystroke system-wide lands here: handle it inline on the main thread instead of spawning a Task.
            let handle: @MainActor () -> Void = {
                self?.handleGlobalKeyDown(sourcePID: sourcePID, isCopy: isCopy, timestamp: timestamp)
            }
            if Thread.isMainThread {
                MainActor.assumeIsolated(handle)
            } else {
                Task { @MainActor in handle() }
            }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if let self, !self.suppressKeyDownDismiss, event.keyCode == 53 { // Escape dismisses transient selection bar
                self.invalidateActiveGesture()
                self.onOutsideInteractionForTransientDismiss?(nil)
            }
            return event
        }
        Self.logger.info("Global keyDown dismissal monitor activated after Accessibility trust")
    }

    /// Our own synthetic keys (the ⌘C copy fallback, ⌘V / Delete write-backs) reach this global monitor too. Taken as
    /// typing, the ⌘C cancels the very extraction that sent it, so apps read only through that fallback (Gemini's
    /// SwiftUI text exposes no AXSelectedText) never pop; it would also count as the first press of a double ⌘C.
    func handleGlobalKeyDown(sourcePID: Int64, isCopy: Bool, timestamp: TimeInterval) {
        guard sourcePID != Int64(getpid()) else { return }
        if !suppressKeyDownDismiss, NSApp.keyWindow == nil {
            invalidateActiveGesture()
            onOutsideInteractionForTransientDismiss?(nil)
        }
        if isCopy { registerCopyKey(at: timestamp) }
    }

    nonisolated static func isCopyChord(characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
        characters?.lowercased() == "c" && flags.intersection([.command, .option, .control, .shift]) == .command
    }

    private func registerCopyKey(at timestamp: TimeInterval) {
        if let last = lastCopyKey, timestamp - last.timestamp <= Self.doubleCopyInterval {
            lastCopyKey = nil
            onDoubleCopy?(last.changeCount)
        } else {
            lastCopyKey = (timestamp, NSPasteboard.general.changeCount)
        }
    }

    public func stop() {
        invalidateActiveGesture()

        if let globalMouseMonitor { NSEvent.removeMonitor(globalMouseMonitor) }
        if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
        if let globalKeyMonitor { NSEvent.removeMonitor(globalKeyMonitor) }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }

        globalMouseMonitor = nil
        localMouseMonitor = nil
        globalKeyMonitor = nil
        localKeyMonitor = nil
    }

    public func invalidateActiveGesture() {
        nextGestureID &+= 1
        activeGestureID = nextGestureID
        mouseDownPoint = nil
        lastDraggedPoint = nil
        maxDragDistance = 0
        cumulativeDragArcLength = 0
        suppressTriggeredDuringGesture = false
        windowFrameAtDown = nil
    }

    /// Exposed deterministic gesture handler for both live NSEvents and automated regression tests.
    public func processSyntheticGestureStep(
        type: NSEvent.EventType,
        screenPoint: CGPoint,
        clickCount: Int = 1,
        modifierFlags: NSEvent.ModifierFlags = [],
        eventTimestamp: TimeInterval? = nil,
        scrollDelta: CGPoint = CGPoint(x: 0, y: -28),
        isMomentumScroll: Bool = false,
        debounceNanoseconds: UInt64 = 0
    ) {
        let now = eventTimestamp ?? ProcessInfo.processInfo.systemUptime
        let suppressMod = AppSettings.shared.suppressModifier

        switch type {
        case .leftMouseDown:
            if isPointInsideIgnoredPopWindow?(screenPoint) == true {
                mouseDownPoint = nil
                lastDraggedPoint = nil
                if isPointInsideOwnAppWindow?(screenPoint) == true {
                    onOutsideInteractionForTransientDismiss?(screenPoint)
                }
                return
            }
            invalidateActiveGesture()
            accumulatedScrollDistance = 0
            onOutsideInteractionForTransientDismiss?(screenPoint)

            let front = NSWorkspace.shared.frontmostApplication
            mouseDownPoint = screenPoint
            lastDraggedPoint = screenPoint
            mouseDownTimestamp = now
            dragCountAtDown = dragPasteboardCount()
            maxDragDistance = 0
            cumulativeDragArcLength = 0
            lastClickCount = max(1, clickCount)
            mouseDownHadShift = modifierFlags.contains(.shift)
            suppressTriggeredDuringGesture = suppressMod.isPressed(in: modifierFlags)
            originPIDAtDown = front?.processIdentifier ?? 0
            originBundleIDAtDown = front?.bundleIdentifier
            originAppNameAtDown = front?.localizedName

            // Snapshot the frontmost window frame for the window-drag guard. The WindowServer list costs ~1.7 ms and
            // runs on every click system-wide, so it stays off the main thread; a selection drag takes far longer.
            windowFrameAtDown = nil
            let pid = originPIDAtDown
            if pid > 0 {
                let gestureID = activeGestureID
                Self.windowSnapshotQueue.async { [weak self] in
                    let frame = AXService.captureTopWindowFrameFast(pid: pid, nearAppKitPoint: screenPoint)
                    Task { @MainActor in
                        guard let self, self.activeGestureID == gestureID, self.mouseDownPoint != nil else { return }
                        self.windowFrameAtDown = frame
                    }
                }
            }

        case .leftMouseDragged:
            guard let start = mouseDownPoint else { return }
            if suppressMod.isPressed(in: modifierFlags) {
                suppressTriggeredDuringGesture = true
            }
            let dist = hypot(screenPoint.x - start.x, screenPoint.y - start.y)
            if dist > maxDragDistance {
                maxDragDistance = dist
            }
            if let prev = lastDraggedPoint {
                cumulativeDragArcLength += hypot(screenPoint.x - prev.x, screenPoint.y - prev.y)
            }
            lastDraggedPoint = screenPoint

        case .leftMouseUp:
            guard let start = mouseDownPoint else { return }
            let gestureID = activeGestureID
            let capturedDownPID = originPIDAtDown
            let capturedBundleID = originBundleIDAtDown
            let capturedAppName = originAppNameAtDown
            let capturedDownWindowFrame = windowFrameAtDown
            let wasSuppressed = suppressTriggeredDuringGesture || suppressMod.isPressed(in: modifierFlags)
            let hadShift = mouseDownHadShift || modifierFlags.contains(.shift)
            let prevDragPoint = lastDraggedPoint ?? start

            mouseDownPoint = nil
            lastDraggedPoint = nil
            suppressTriggeredDuringGesture = false
            lastMouseUpTimestamp = now
            accumulatedScrollDistance = 0

            if isPointInsideIgnoredPopWindow?(screenPoint) == true {
                return
            }

            if wasSuppressed {
                Self.logger.debug("Selection popup suppressed by modifier key")
                return
            }

            guard dragPasteboardCount() == dragCountAtDown else {
                Self.logger.debug("Ignored drag-and-drop")
                return
            }

            let end = screenPoint
            let totalArc = cumulativeDragArcLength + hypot(end.x - prevDragPoint.x, end.y - prevDragPoint.y)
            let finalDist = max(maxDragDistance, hypot(end.x - start.x, end.y - start.y), min(totalArc, 12.0))
            let elapsed = max(0, now - mouseDownTimestamp)
            let resolvedClicks = max(lastClickCount, clickCount)

            // Mature PopClip / Easydict gesture rules:
            // 1) Drag >= 3.0pt (supports single narrow glyph & fast <20ms flicks as well as long multi-paragraph drags up to 60s)
            // 2) Multi-click (double-click word, triple-click paragraph, AND double-click + drag word-by-word of any distance)
            // 3) Shift+Click / Shift+Drag range extension
            let isDragSelection = (finalDist >= minimumDragDistance && elapsed < 60.0)
            let isMultiClickSelection = (resolvedClicks >= 2)
            let isShiftExtendSelection = hadShift

            guard isDragSelection || isMultiClickSelection || isShiftExtendSelection else {
                return
            }

            let currentFront = NSWorkspace.shared.frontmostApplication
            let pid = currentFront?.processIdentifier ?? capturedDownPID
            let gesture = SelectionGestureEvent(
                gestureID: gestureID,
                downPoint: start,
                upPoint: end,
                dragDistance: finalDist,
                originPID: pid,
                originBundleID: currentFront?.bundleIdentifier ?? capturedBundleID,
                originAppName: currentFront?.localizedName ?? capturedAppName,
                windowFrameAtDown: pid == capturedDownPID ? capturedDownWindowFrame : nil,
                clickCount: resolvedClicks,
                isShiftSelection: hadShift
            )

            if debounceNanoseconds > 0 {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: debounceNanoseconds)
                    guard let self, self.activeGestureID == gestureID else { return }
                    self.onPotentialSelectionGesture?(gesture)
                }
            } else {
                onPotentialSelectionGesture?(gesture)
            }

        case .scrollWheel:
            // 1. Do not abort an active mouse-drag text selection when the user scrolls the document while dragging!
            if mouseDownPoint != nil {
                break
            }
            // 2. Ignore trackpad inertial/momentum scroll coasting so scrolling -> selecting never gets silently killed!
            if isMomentumScroll {
                break
            }
            // 3. Guard against Magic Mouse / trackpad finger-lift micro-scroll jitter right after mouseUp
            if (now - lastScrollEventTimestamp) > 0.45 {
                accumulatedScrollDistance = 0
            }
            lastScrollEventTimestamp = now
            accumulatedScrollDistance += hypot(scrollDelta.x, scrollDelta.y)

            let inPostMouseUpGrace = (now - lastMouseUpTimestamp) >= 0 && (now - lastMouseUpTimestamp) < 0.22
            let requiredScrollThreshold: CGFloat = inPostMouseUpGrace ? 26.0 : 10.0
            guard accumulatedScrollDistance >= requiredScrollThreshold else {
                break
            }
            accumulatedScrollDistance = 0
            // Window hit test only once the threshold is crossed: scroll events arrive at up to 120 Hz system-wide.
            if isPointInsideIgnoredPopWindow?(screenPoint) == true {
                break
            }
            invalidateActiveGesture()
            onOutsideInteractionForTransientDismiss?(screenPoint)

        case .rightMouseDown, .otherMouseDown:
            if isPointInsideIgnoredPopWindow?(screenPoint) != true {
                invalidateActiveGesture()
                onOutsideInteractionForTransientDismiss?(screenPoint)
            }

        default:
            break
        }
    }
}

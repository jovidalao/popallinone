import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

@MainActor
public final class PermissionManager: ObservableObject {
    public static let shared = PermissionManager()

    @Published public private(set) var isAccessibilityGranted: Bool = false
    @Published public private(set) var isScreenRecordingGranted: Bool = false

    /// macOS 27.3 moved apps that use the Accessibility API to a list of their own, where each one is added with + and
    /// a warning is confirmed line by line. Access granted before stays on.
    nonisolated static let usesOverrideList = isOverrideList(ProcessInfo.processInfo.operatingSystemVersion)

    nonisolated static func isOverrideList(_ v: OperatingSystemVersion) -> Bool {
        (v.majorVersion, v.minorVersion) >= (27, 3)
    }

    /// What System Settings calls the list that `Privacy_Accessibility` opens.
    nonisolated static func accessibilityName(_ v: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        if isOverrideList(v) { return L("System & App Protection Override", "系统与App保护覆盖") }
        if v.majorVersion >= 27 { return L("Device Control and Data Access", "设备控制和数据访问") }
        return L("Accessibility", "辅助功能")
    }

    private var pollingTimer: Timer?

    private var didPromptAccessibility = false

    public init() {
        refreshPermissions()
    }

    public func refreshPermissions() {
        isAccessibilityGranted = AXIsProcessTrusted()
        isScreenRecordingGranted = CGPreflightScreenCaptureAccess()
    }

    /// Progressive permission 1: Only requests Accessibility on first launch so text selection works right away.
    public func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isAccessibilityGranted = AXIsProcessTrustedWithOptions(options)
        // First press: the system prompt (which has its own "Open System Settings" button) is enough; opening the
        // pane too stacks two windows. Later presses get no prompt from macOS, so go straight to the pane.
        if !isAccessibilityGranted && didPromptAccessibility {
            openSystemSettings(pane: "Privacy_Accessibility")
        }
        didPromptAccessibility = true
        startTemporaryPolling()
    }

    /// Progressive permission 2: Only called when user invokes the Brush shortcut or clicks Screen Recording setup.
    @discardableResult
    public func requestScreenRecordingPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            isScreenRecordingGranted = true
            return true
        }
        let granted = CGRequestScreenCaptureAccess()
        isScreenRecordingGranted = granted
        if !granted {
            openSystemSettings(pane: "Privacy_ScreenCapture")
        }
        startTemporaryPolling()
        return granted
    }

    public func openSystemSettings(pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    public func startTemporaryPolling() {
        pollingTimer?.invalidate()
        var ticks = 0
        pollingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.refreshPermissions()
                ticks += 1
                // 10 min: Touch ID / password and reading the pane can take well over a minute.
                if (self.isAccessibilityGranted && self.isScreenRecordingGranted) || ticks > 600 {
                    timer.invalidate()
                    self.pollingTimer = nil
                }
            }
        }
    }
}

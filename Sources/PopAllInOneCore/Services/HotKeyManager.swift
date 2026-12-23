import Foundation
import Carbon
import AppKit
import os.log

/// Registers every bound `AppShortcutAction` as a Carbon global hotkey and reports per-action conflicts.
@MainActor
public final class HotKeyManager: ObservableObject {
    private static let logger = Logger(subsystem: "com.popallinone.app", category: "HotKeyManager")
    public static let shared = HotKeyManager()

    public var onPressed: ((AppShortcutAction) -> Void)?
    public var onReleased: ((AppShortcutAction) -> Void)?

    /// Why an action's shortcut is not active (duplicate, invalid, taken by macOS or another app).
    @Published public private(set) var conflicts: [AppShortcutAction: String] = [:]
    @Published public private(set) var isSuspended = false
    /// The one shortcut recorder allowed to listen; starting another recorder cancels this one.
    @Published public var recordingAction: AppShortcutAction?

    /// While set, Esc belongs to us in every app and the app in front does not see it: there it could close a dialog,
    /// discard a draft or open the completion list. Only for something short that Esc must stop.
    public var onEscape: (() -> Void)? {
        didSet {
            if let ref = escapeRef { UnregisterEventHotKey(ref) }
            escapeRef = nil
            guard onEscape != nil else { return }
            installHandlerIfNeeded()
            RegisterEventHotKey(UInt32(kVK_Escape), 0, EventHotKeyID(signature: Self.signature, id: Self.escapeID), GetEventDispatcherTarget(), 0, &escapeRef)
        }
    }
    private var escapeRef: EventHotKeyRef?
    private static let escapeID: UInt32 = 1000

    private var eventHandlerRef: EventHandlerRef?
    private var registeredRefs: [UInt32: EventHotKeyRef] = [:]
    private static let signature: OSType = 0x5041494F // 'PAIO'

    public init() {}

    public func installAndRegister(from settings: AppSettings) {
        installHandlerIfNeeded()
        unregisterAll()
        isSuspended = false
        let systemTaken = Self.enabledSystemShortcuts()
        let plan = Self.registrationPlan(
            bindings: AppShortcutAction.allCases.map { ($0, settings.shortcut(for: $0)) },
            systemTaken: systemTaken
        )
        var newConflicts = plan.conflicts

        for (action, shortcut) in plan.toRegister {
            let id = Self.hotKeyID(for: action)
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode,
                shortcut.carbonModifiers,
                EventHotKeyID(signature: Self.signature, id: id),
                GetEventDispatcherTarget(),
                0,
                &ref
            )
            if status == noErr, let ref {
                registeredRefs[id] = ref
                Self.logger.info("Registered \(action.rawValue, privacy: .public) = \(shortcut.displayString, privacy: .public)")
            } else if status == OSStatus(eventHotKeyExistsErr) {
                newConflicts[action] = L(
                    "\(shortcut.displayString) is already used by another app",
                    "\(shortcut.displayString) 已被其他软件占用，未生效"
                )
            } else {
                newConflicts[action] = L(
                    "\(shortcut.displayString) could not be registered (OSStatus \(status))",
                    "\(shortcut.displayString) 注册失败（OSStatus \(status)）"
                )
            }
        }
        conflicts = newConflicts
    }

    /// Releases all hotkeys so a shortcut recorder can capture combos we currently own (e.g. re-recording ⌥S).
    public func suspend() {
        unregisterAll()
        isSuspended = true
    }

    public func unregisterAll() {
        for (_, ref) in registeredRefs {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
    }

    // MARK: - Pure Planning (unit-tested)

    /// Decides which bindings get registered: invalid combos, in-app duplicates and enabled macOS
    /// system shortcuts are rejected with a reason; the first action in declaration order wins a duplicate.
    nonisolated static func registrationPlan(
        bindings: [(AppShortcutAction, HotKeyShortcut?)],
        systemTaken: Set<HotKeyShortcut>
    ) -> (toRegister: [(AppShortcutAction, HotKeyShortcut)], conflicts: [AppShortcutAction: String]) {
        var owners: [HotKeyShortcut: AppShortcutAction] = [:]
        var toRegister: [(AppShortcutAction, HotKeyShortcut)] = []
        var conflicts: [AppShortcutAction: String] = [:]
        let colon = PopLocalization.isChinese ? "：" : ": "
        for (action, shortcut) in bindings {
            guard let shortcut else { continue }
            if let error = shortcut.validationError {
                conflicts[action] = "\(shortcut.displayString)\(colon)\(error)"
                continue
            }
            if let owner = owners[shortcut] {
                conflicts[action] = L(
                    "\(shortcut.displayString) duplicates \"\(owner.title)\"",
                    "\(shortcut.displayString) 与「\(owner.title)」重复，未生效"
                )
                continue
            }
            owners[shortcut] = action
            if systemTaken.contains(shortcut) {
                conflicts[action] = L(
                    "\(shortcut.displayString) is reserved by a macOS system shortcut",
                    "\(shortcut.displayString) 已是 macOS 系统快捷键，未生效"
                )
                continue
            }
            toRegister.append((action, shortcut))
        }
        return (toRegister, conflicts)
    }

    /// Enabled shortcuts from System Settings › Keyboard › Shortcuts (Spotlight, screenshots, Mission Control…).
    nonisolated static func enabledSystemShortcuts() -> Set<HotKeyShortcut> {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let entries = unmanaged?.takeRetainedValue() as? [[String: Any]] else {
            return []
        }
        let modifierMask = UInt32(cmdKey | optionKey | shiftKey | controlKey)
        var result: Set<HotKeyShortcut> = []
        for entry in entries {
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = (entry[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value,
                  let mods = (entry[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value,
                  code != 0xFFFF else { continue }
            result.insert(HotKeyShortcut(keyCode: code, carbonModifiers: mods & modifierMask))
        }
        return result
    }

    private static func hotKeyID(for action: AppShortcutAction) -> UInt32 {
        UInt32(AppShortcutAction.allCases.firstIndex(of: action)! + 1)
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let userData = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetEventDispatcherTarget(),
            carbonHotKeyCallback,
            eventTypes.count,
            &eventTypes,
            userData,
            &eventHandlerRef
        )
    }

    fileprivate func handleCarbonEvent(_ event: EventRef) {
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        if status == noErr, hotKeyID.signature == Self.signature, hotKeyID.id == Self.escapeID {
            if GetEventKind(event) == UInt32(kEventHotKeyPressed) { onEscape?() }
            return
        }
        let actions = AppShortcutAction.allCases
        guard status == noErr,
              hotKeyID.signature == Self.signature,
              hotKeyID.id >= 1, Int(hotKeyID.id) <= actions.count else {
            return
        }
        let action = actions[Int(hotKeyID.id) - 1]
        switch GetEventKind(event) {
        case UInt32(kEventHotKeyPressed):
            onPressed?(action)
        case UInt32(kEventHotKeyReleased):
            onReleased?(action)
        default:
            break
        }
    }
}

private func carbonHotKeyCallback(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }
    let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
    MainActor.assumeIsolated {
        manager.handleCarbonEvent(event)
    }
    return noErr
}

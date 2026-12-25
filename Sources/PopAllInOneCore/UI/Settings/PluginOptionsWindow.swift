import AppKit
import SwiftUI

// MARK: - Options (`option.<key>:` in a plugin file)

/// Asks for a plugin's options: from its row in Settings, before a test, or when a required one is still empty.
@MainActor
final class PluginOptionsWindowController: NSObject, NSWindowDelegate {
    static let shared = PluginOptionsWindowController()
    private var window: NSWindow?

    /// `save` replaces the store for a draft, whose values stay in the window that tests it.
    func present(_ plugin: PluginDefinition, values: [String: String]? = nil, save: (([String: String]) -> Void)? = nil, onSaved: @escaping () -> Void = {}) {
        window?.close()
        let win = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isReleasedWhenClosed = false
        win.delegate = self
        let host = NSHostingController(rootView: PluginOptionsView(
            plugin: plugin,
            values: values ?? PluginStore.shared.inputs(for: plugin).options,
            onSave: { [weak self] values in
                do {
                    if let save { save(values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }) } else { try PluginStore.shared.saveOptions(values, for: plugin) }
                    self?.window?.close()
                    onSaved()
                } catch {
                    ToastHUDController.shared.show(message: L("Failed to save: \(error.localizedDescription)", "保存失败：\(error.localizedDescription)"), symbol: "xmark.octagon", tint: .red)
                }
            },
            onCancel: { [weak self] in self?.window?.close() }
        ))
        host.safeAreaRegions = [] // or the title bar pushes the buttons to the edge
        win.contentViewController = host
        win.setContentSize(host.view.fittingSize) // still zero here, and then `center` puts a corner in the middle
        win.center()
        window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window { window = nil }
    }
}

struct PluginOptionsView: View {
    @Environment(\.colorScheme) private var scheme
    let plugin: PluginDefinition
    @State var values: [String: String]
    let onSave: ([String: String]) -> Void
    let onCancel: () -> Void

    private func value(_ option: PluginInput) -> Binding<String> {
        Binding(get: { values[option.key] ?? "" }, set: { values[option.key] = $0 })
    }

    private var isComplete: Bool {
        plugin.options.allSatisfy { !$0.isRequired || !(values[$0.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                PopActionIconView(plugin.actionIcon, size: 17, color: palette.primaryText)
                    .frame(width: 32, height: 32)
                    .background(palette.elevatedSurface, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                Text(L("Options for \(plugin.name)", "「\(plugin.name)」的选项"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(plugin.options) { option in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(option.isOptional ? L("\(option.label) (optional)", "\(option.label)（选填）") : option.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.primaryText)
                        switch option.kind {
                        case .text:
                            TextField(option.defaultValue, text: value(option)).textFieldStyle(.pop).font(.system(size: 13))
                                .accessibilityLabel(option.label)
                        case .secret:
                            SecureField("", text: value(option)).textFieldStyle(.pop).font(.system(size: 13))
                                .accessibilityLabel(option.label)
                            Text(L("Stored in your Keychain on this Mac. The plugin's script can read it.", "保存在本机钥匙串中，插件的脚本可以读取。"))
                                .font(.system(size: 11))
                                .foregroundStyle(palette.mutedText)
                        case .choice:
                            PopMenuPicker(selection: value(option), options: option.choices.map(\.value), width: 356) { picked in
                                option.choices.first { $0.value == picked }?.label ?? picked
                            }
                            .accessibilityLabel(option.label)
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Spacer()
                Button(L("Cancel", "取消"), action: onCancel)
                    .buttonStyle(PopSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(L("Save", "保存")) { onSave(values) }
                    .buttonStyle(PopPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isComplete)
            }
        }
        .padding(22)
        .padding(.top, 16) // the close button
        .frame(width: 400)
        .background(palette.windowCanvas)
    }
}

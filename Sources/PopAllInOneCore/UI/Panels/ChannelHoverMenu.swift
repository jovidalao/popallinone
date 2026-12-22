import AppKit
import SwiftUI

/// One nonactivating child panel across all channel buttons. The source app keeps its selection.
@MainActor
final class ChannelHoverMenu: NSObject {
    static let shared = ChannelHoverMenu()
    private weak var owner: NSView?
    private var panel: NSPanel?
    private var watcher: Timer?
    private var outsideSince: TimeInterval?

    func prepareHover(from view: NSView) -> Bool {
        if owner === view { return false }
        if view.window !== panel { hide() }
        return true
    }

    func contains(_ point: CGPoint) -> Bool {
        guard let panel, panel.isVisible else { return false }
        return panel.frame.contains(point)
    }

    static func placement(size: CGSize, anchor: CGRect, visible: CGRect) -> CGRect? {
        let gap: CGFloat = 5
        guard size.width <= visible.width else { return nil }
        let below = anchor.minY - gap - size.height
        let above = anchor.maxY + gap
        guard below >= visible.minY || above + size.height <= visible.maxY else { return nil }
        return CGRect(x: anchor.midX - size.width / 2, y: below >= visible.minY ? below : above,
                      width: size.width, height: size.height).shifted(into: visible)
    }

    func show(_ entries: [NativeFloatingMenuHelper.MenuEntry], from view: NSView, appearance: AppearancePreset) {
        guard let window = view.window, let screen = window.screen, window.isVisible else { return }
        let anchor = window.convertToScreen(view.convert(view.bounds, to: nil))
        guard anchor.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 else { return }
        hide()
        HoverTipController.shared.hide()
        let content = NSHostingView(rootView: ChannelMenuContent(entries: entries, appearance: appearance))
        // Let AppKit provide scrolling and full keyboard navigation for long menus and VoiceOver.
        guard !NSWorkspace.shared.isVoiceOverEnabled,
              let frame = Self.placement(size: content.fittingSize, anchor: anchor, visible: screen.visibleFrame) else {
            NativeFloatingMenuHelper.shared.presentEntries(entries, below: view)
            return
        }

        let menu = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        menu.isOpaque = false
        menu.backgroundColor = .clear
        menu.hasShadow = true
        menu.isMovable = false
        menu.appearance = window.effectiveAppearance
        menu.level = window.level
        menu.animationBehavior = .none
        menu.contentView = content
        menu.alphaValue = 0
        let offset: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : (frame.minY > anchor.maxY ? -5 : 5)
        menu.setFrame(frame.offsetBy(dx: 0, dy: offset), display: false)
        owner = view
        panel = menu
        window.addChildWindow(menu, ordered: .above)
        menu.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            menu.animator().alphaValue = 1
            menu.animator().setFrame(frame, display: true)
        }
        watcher = Timer.scheduledTimer(timeInterval: 0.05, target: self, selector: #selector(checkPointer), userInfo: nil, repeats: true)
    }

    @objc private func checkPointer() {
        guard let owner, let window = owner.window, window.isVisible, let panel, panel.isVisible else {
            hide()
            return
        }
        let anchor = window.convertToScreen(owner.convert(owner.bounds, to: nil))
        let point = NSEvent.mouseLocation
        if anchor.insetBy(dx: 0, dy: -6).contains(point) || contains(point) {
            outsideSince = nil
        } else {
            // Allow a diagonal crossing to the first or last item.
            let now = ProcessInfo.processInfo.systemUptime
            if let outsideSince {
                if now - outsideSince >= 0.12 { hide() }
            } else {
                outsideSince = now
            }
        }
    }

    func hide(from view: NSView? = nil) {
        if let view, view !== owner { return }
        watcher?.invalidate()
        watcher = nil
        outsideSince = nil
        owner = nil
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.panel = nil
        }
    }
}

private struct ChannelMenuContent: View {
    let entries: [NativeFloatingMenuHelper.MenuEntry]
    let appearance: AppearancePreset

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(entries.indices, id: \.self) { index in
                let entry = entries[index]
                if entry.isSeparator {
                    Divider().padding(.vertical, 3)
                } else if entry.isHeader {
                    Text(entry.title).font(.caption.weight(.medium)).opacity(0.65)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                } else {
                    Button {
                        ChannelHoverMenu.shared.hide()
                        if entry.children.isEmpty {
                            entry.action()
                        } else {
                            NativeFloatingMenuHelper.shared.presentEntries(entry.children)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            PopIconView(entry.symbol ?? "circle", size: 14, color: popForegroundColor(for: appearance))
                            Text(entry.title)
                            Spacer(minLength: 8)
                            if let subtitle = entry.subtitle { Text(subtitle).font(.caption).opacity(0.65) }
                            if !entry.children.isEmpty { Image(systemName: "chevron.right").font(.caption) }
                        }
                        .padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(PopTactileButtonStyle())
                    .overlay {
                        if !entry.children.isEmpty {
                            ChannelHoverAnchor { anchor in
                                NativeFloatingMenuHelper.shared.presentEntries(entry.children, below: anchor)
                                ChannelHoverMenu.shared.hide()
                            }
                        }
                    }
                }
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(popForegroundColor(for: appearance))
        .frame(minWidth: 156)
        .fixedSize()
        .padding(5)
        .popNativeSurface(preset: appearance, shape: .roundedCard(12))
    }
}

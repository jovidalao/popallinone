import AppKit
import SwiftUI

/// The strip shown while an external AI waits for the user to circle something: who asks, why, and 发送 / 不发送.
@MainActor
final class AgentCapturePrompt: ObservableObject {
    enum Decision { case send, cancel }

    let client: String
    let reason: String
    /// The history record the stroke produced; 发送 stays disabled until there is one.
    @Published private(set) var capturedID: UUID?
    @Published var decision: Decision?
    private var panel: FloatingTransientPanel?
    private var visible = CGRect.zero

    init(client: String, reason: String) {
        self.client = client
        self.reason = reason
    }

    var windowID: CGWindowID? { panel.map { CGWindowID($0.windowNumber) } }
    func contains(_ point: CGPoint) -> Bool { panel.map { $0.isVisible && NSMouseInRect(point, $0.frame, false) } ?? false }

    func show() {
        let hosting = FirstMouseHostingView(rootView: AgentCapturePromptView(prompt: self))
        let screen = AXService.screenContaining(appKitPoint: NSEvent.mouseLocation) ?? NSScreen.main
        let panel = FloatingTransientPanel(contentRect: .zero)
        // The brush overlay sits at .screenSaver; the buttons must stay reachable above it.
        panel.level = NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1)
        panel.onCloseRequest = { [weak self] in self?.decision = .cancel }
        panel.contentView = hosting
        visible = screen?.visibleFrame ?? .zero
        panel.setFrame(frame(size: hosting.fittingSize, atTop: true), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func captured(_ id: UUID, avoiding cards: [CGRect]) {
        capturedID = id
        guard let panel else { return }
        let top = frame(size: panel.frame.size, atTop: true)
        panel.setFrame(cards.contains { $0.intersects(top) } ? frame(size: top.size, atTop: false) : top, display: true)
        panel.orderFrontRegardless()
    }

    /// Top by default: the bottom centre holds the brush's own 截取全屏 button and hint, and the toasts. The lower place is above those.
    private func frame(size: CGSize, atTop: Bool) -> CGRect {
        CGRect(x: visible.midX - size.width / 2, y: atTop ? visible.maxY - size.height - 12 : visible.minY + 130, width: size.width, height: size.height)
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private struct AgentCapturePromptView: View {
    @ObservedObject var prompt: AgentCapturePrompt

    var body: some View {
        HStack(spacing: 14) {
            PopIconView("bot", size: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    prompt.capturedID == nil
                        ? L("\(prompt.client) asks you to circle something on screen", "\(prompt.client) 请你圈出屏幕上的内容")
                        : L("Send to \(prompt.client)?", "发给 \(prompt.client)？")
                )
                    .font(.system(size: 13, weight: .semibold))
                Text(prompt.reason)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(width: 300, alignment: .leading)
            Button(L("Don't Send", "不发送")) { prompt.decision = .cancel }
                .buttonStyle(PopSecondaryButtonStyle())
            Button(L("Send", "发送")) { prompt.decision = .send }
                .buttonStyle(PopPrimaryButtonStyle())
                .disabled(prompt.capturedID == nil)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .popNativeSurface(preset: AppSettings.shared.appearancePreset, shape: .roundedCard(PopRadius.lg))
        .padding(10)
    }
}

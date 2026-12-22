import Foundation
import AppKit
import SwiftUI

@MainActor
public final class PinnedImageManager {
    public static let shared = PinnedImageManager()

    private var windows: [UUID: PinnedImagePanel] = [:]

    public var activeWindowIDs: Set<CGWindowID> {
        Set(windows.values.filter(\.isVisible).map { CGWindowID($0.windowNumber) })
    }

    public func containsPoint(_ pt: CGPoint) -> Bool {
        windows.values.contains { $0.isVisible && NSMouseInRect(pt, $0.frame, false) }
    }

    private init() {}

    public func pinImage(at imageURL: URL, initialScreenPoint: CGPoint?) {
        guard let nsImage = RecentCapturesStore.shared.loadNSImage(at: imageURL) ?? CaptureImageCodec.readNSImage(at: imageURL) else { return }
        RecentCapturesStore.shared.markPinned(imageURL)

        let id = UUID()
        let baseSize = Self.initialDisplaySize(for: nsImage.size)
        let screen = initialScreenPoint.flatMap { AXService.screenContaining(appKitPoint: $0) }
            ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 100, y: 100, width: 1200, height: 800)

        let originX = min(max(initialScreenPoint?.x ?? (visible.midX - baseSize.width * 0.5), visible.minX + 16), visible.maxX - baseSize.width - 16)
        let originY = min(max(initialScreenPoint?.y ?? (visible.maxY - baseSize.height - 60), visible.minY + 16), visible.maxY - baseSize.height - 16)

        present(id: id, imageURL: imageURL, nsImage: nsImage, frame: CGRect(origin: CGPoint(x: originX, y: originY), size: baseSize))
    }

    /// After a redaction is applied, pins of the original show the redacted image in place, so the desktop never keeps
    /// (or copies) the unredacted pixels. Call before the original file is released.
    public func replaceImage(at oldURL: URL, with newURL: URL) {
        let stale = windows.filter { $0.value.imageURL == oldURL }
        guard !stale.isEmpty else { return }
        let newImage = RecentCapturesStore.shared.loadNSImage(at: newURL) ?? CaptureImageCodec.readNSImage(at: newURL)
        for (id, panel) in stale {
            let frame = panel.frame
            panel.orderOut(nil)
            windows.removeValue(forKey: id)
            RecentCapturesStore.shared.unmarkPinned(oldURL)
            guard let newImage else { continue } // could not load the redacted copy: close the pin rather than keep the original
            RecentCapturesStore.shared.markPinned(newURL)
            present(id: UUID(), imageURL: newURL, nsImage: newImage, frame: frame)
        }
    }

    private func present(id: UUID, imageURL: URL, nsImage: NSImage, frame: CGRect) {
        let panel = PinnedImagePanel(id: id, imageURL: imageURL, nsImage: nsImage, frame: frame)
        panel.onRequestClose = { [weak self] closedID, url in
            self?.windows[closedID]?.orderOut(nil)
            self?.windows.removeValue(forKey: closedID)
            RecentCapturesStore.shared.unmarkPinned(url)
        }
        windows[id] = panel
        panel.orderFrontRegardless()
    }

    public func closeAll() {
        for (_, panel) in windows {
            panel.orderOut(nil)
        }
        windows.removeAll()
    }

    private static func initialDisplaySize(for raw: CGSize) -> CGSize {
        let maxW: CGFloat = 380
        let maxH: CGFloat = 320
        let minDim: CGFloat = 110
        guard raw.width > 0 && raw.height > 0 else {
            return CGSize(width: 240, height: 180)
        }
        let ratio = min(1.0, min(maxW / raw.width, maxH / raw.height))
        return CGSize(
            width: max(raw.width * ratio, minDim),
            height: max(raw.height * ratio, minDim)
        )
    }
}

private final class PinnedImagePanel: CommandWClosablePanel {
    let pinID: UUID
    let imageURL: URL
    var onRequestClose: ((UUID, URL) -> Void)?
    private let baseSize: CGSize
    private var zoomScale: CGFloat = 1.0

    init(id: UUID, imageURL: URL, nsImage: NSImage, frame: CGRect) {
        self.pinID = id
        self.imageURL = imageURL
        self.baseSize = frame.size
        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.level = .floating
        self.isMovableByWindowBackground = true
        self.allowsToolTipsWhenApplicationIsInactive = true // non-activating: `.help` stays hidden otherwise
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false

        let rootView = PinnedImageContentView(
            nsImage: nsImage,
            imageURL: imageURL,
            onToggleTranslucent: { [weak self] isDimmed in
                self?.alphaValue = isDimmed ? 0.52 : 1.0
            },
            onClose: { [weak self] in
                guard let self else { return }
                self.onRequestClose?(self.pinID, self.imageURL)
            }
        )
        onCloseRequest = { [weak self] in // ⌘W = the pin's ✕
            guard let self else { return }
            self.onRequestClose?(self.pinID, self.imageURL)
        }
        self.contentView = NSHostingView(rootView: rootView)
    }

    override var canBecomeKey: Bool { true }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard abs(delta) > 0.1 else { return }
        let factor: CGFloat = delta > 0 ? 1.06 : 0.94
        zoomScale = min(3.2, max(0.35, zoomScale * factor))
        let newW = baseSize.width * zoomScale
        let newH = baseSize.height * zoomScale
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let newFrame = CGRect(x: center.x - newW * 0.5, y: center.y - newH * 0.5, width: newW, height: newH)
        setFrame(newFrame, display: true)
    }
}

private struct PinnedImageContentView: View {
    let nsImage: NSImage
    let imageURL: URL
    let onToggleTranslucent: (Bool) -> Void
    let onClose: () -> Void

    @State private var isHovering = false
    @State private var isTranslucent = false
    @State private var copiedFeedback = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                )
                .overlay(WindowDragArea()) // NSHostingView eats mouseDown, so isMovableByWindowBackground alone never drags

            if isHovering {
                HStack(spacing: 5) {
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.writeObjects([nsImage])
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            copiedFeedback = false
                        }
                    } label: {
                        PopIconView(copiedFeedback ? "check" : "copy", size: 13, color: .white)
                            .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(L("Copy Image", "复制图片"))
                    .help(L("Copy Image", "复制图片"))

                    Button {
                        isTranslucent.toggle()
                        onToggleTranslucent(isTranslucent)
                    } label: {
                        PopIconView("contrast", size: 13, color: isTranslucent ? .accentColor : .white)
                            .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(isTranslucent ? L("Make Opaque", "恢复不透明") : L("Translucent", "半透明"))
                    .help(
                        isTranslucent
                            ? L("Make Opaque", "恢复不透明")
                            : L("Translucent: see through the pinned image to compare content underneath", "半透明：透过贴图对照下面的内容")
                    )

                    Button(action: onClose) {
                        PopIconView("x", size: 13, color: .white)
                            .frame(width: 22, height: 22)
                    }
                    .accessibilityLabel(L("Close Pin", "关闭贴图"))
                    .help(L("Close Pin (⌘W)", "关闭贴图（⌘W）"))
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                .environment(\.colorScheme, .dark)
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.68), in: Capsule())
                .padding(7)
                .transition(.opacity)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
    }
}

struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

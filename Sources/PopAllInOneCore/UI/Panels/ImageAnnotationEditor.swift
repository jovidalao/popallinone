import SwiftUI
import AppKit

/// What is being drawn on one screenshot. The original stays locked (no export, no drag) until `onClose`.
@MainActor
final class ImageAnnotationEditorModel: ObservableObject {
    let image: NSImage
    let pixelSize: CGSize
    @Published var tool: ImageAnnotationTool {
        didSet {
            commitTyping()
            UserDefaults.standard.set(tool.rawValue, forKey: "annotation.tool")
        }
    }
    @Published private(set) var marks: [NormalizedImageAnnotation] = []
    /// Text being typed, at its place on the image (0...1).
    @Published var typing: (at: CGPoint, text: String)?
    /// nil while the image is still being scanned.
    @Published private(set) var detectedCount: Int?
    @Published private(set) var scanFailed = false
    private(set) lazy var mosaic: NSImage? = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        .flatMap(ImageAnnotationRenderer.pixellated).map { NSImage(cgImage: $0, size: image.size) }

    private var history: [[NormalizedImageAnnotation]] = []
    private var detectedMarkIDs: Set<UUID> = []
    /// `nil`: nothing to change. Returns false when the picture could not be saved, and the editor stays open.
    private let onClose: (_ rendered: CGImage?, _ copies: Bool) -> Bool

    init(image: NSImage, detected: [DetectedSensitiveRegion]?, onClose: @escaping (CGImage?, Bool) -> Bool) {
        self.image = image
        self.onClose = onClose
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        pixelSize = cg.map { CGSize(width: $0.width, height: $0.height) } ?? image.size
        // Someone who comes in through "3 found · Redact" is here to cover things.
        tool = detected?.isEmpty == false ? .opaqueMask
            : UserDefaults.standard.string(forKey: "annotation.tool").flatMap(ImageAnnotationTool.init) ?? .highlightBox
        if let detected { cover(detected) }
    }

    var canUndo: Bool { !history.isEmpty && typing == nil }
    private var hasOwnMarks: Bool { marks.contains { !detectedMarkIDs.contains($0.id) } }

    func scanIfNeeded() async {
        guard detectedCount == nil else { return }
        let regions = await SensitiveImageDetector.scan(image)
        scanFailed = regions == nil
        cover(regions ?? [])
    }

    /// One step for ⌘Z, so that they can all be taken off at once.
    private func cover(_ regions: [DetectedSensitiveRegion]) {
        detectedCount = regions.count
        guard !regions.isEmpty else { return }
        let masks = regions.map { NormalizedImageAnnotation(tool: .opaqueMask, normalizedRect: $0.normalizedRect) }
        detectedMarkIDs = Set(masks.map(\.id))
        change { $0 += masks }
    }

    func change(_ edit: (inout [NormalizedImageAnnotation]) -> Void) {
        history.append(marks)
        edit(&marks)
    }

    func undo() {
        if let last = history.popLast() { marks = last }
    }

    func commitTyping() {
        guard let typed = typing else { return }
        typing = nil
        let text = typed.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { change { $0.append(.init(tool: .text, from: typed.at, to: typed.at, text: text)) } }
    }

    // MARK: Pointer (all in the coordinates of the image as shown)

    private func unit(in size: CGSize) -> CGFloat { ImageAnnotationRenderer.unit(for: pixelSize) * size.width / max(pixelSize.width, 1) }

    /// A label or number under the pointer: those can be dragged to another place.
    func movableMark(at p: CGPoint, in size: CGSize) -> NormalizedImageAnnotation? {
        marks.last { $0.tool.isPlacedByClick && ImageAnnotationRenderer.hits($0, at: p, size: size, unit: unit(in: size)) }
    }

    func click(at p: CGPoint, in size: CGSize) {
        guard typing == nil else { return commitTyping() }
        let place = CGPoint(x: p.x / size.width, y: p.y / size.height)
        if tool.isPlacedByClick {
            if let hit = movableMark(at: p, in: size) {
                change { $0.removeAll { $0.id == hit.id } }
                if hit.tool == .text, tool == .text { typing = (hit.from, hit.text) } // a click on a label edits it
            } else if tool == .number {
                change { $0.append(.init(tool: .number, from: place, to: place)) }
            } else {
                typing = (place, "")
            }
        } else if let hit = ImageAnnotationRenderer.inDrawingOrder(marks).last(where: { ImageAnnotationRenderer.hits($0, at: p, size: size, unit: unit(in: size)) }) {
            change { $0.removeAll { $0.id == hit.id } }
        }
    }

    /// The mark a drag draws; nil when it is too short to be one.
    func drawn(from a: CGPoint, to b: CGPoint, in size: CGSize) -> NormalizedImageAnnotation? {
        guard !tool.isPlacedByClick else { return nil }
        func inside(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x / size.width, 0), 1), y: min(max(p.y / size.height, 0), 1)) }
        let mark = NormalizedImageAnnotation(tool: tool, from: inside(a), to: inside(b))
        let w = mark.normalizedRect.width * size.width, h = mark.normalizedRect.height * size.height
        return (tool == .arrow ? hypot(w, h) >= 12 : w >= 8 && h >= 8) ? mark : nil
    }

    // MARK: Leaving

    func finish(copies: Bool = false) {
        commitTyping()
        do {
            let rendered = marks.isEmpty ? nil : try ImageAnnotationRenderer.render(baseImage: image, annotations: marks)
            guard onClose(rendered, copies) else {
                ToastHUDController.shared.show(
                    message: L("Couldn't save the edited image. Still editing, so the original can't leak", "图片保存失败，仍停留在编辑状态，以防泄露原图"),
                    symbol: "xmark.shield.fill", tint: .red, duration: 3.8
                )
                return
            }
        } catch {
            ToastHUDController.shared.show(message: error.localizedDescription, symbol: "xmark.shield.fill", tint: .red, duration: 3.6)
        }
    }

    func cancel() { _ = onClose(nil, false) }

    func handleKey(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        if typing != nil {
            guard event.keyCode == 53 else { return false }
            typing = nil
            return true
        }
        switch (event.keyCode, event.charactersIgnoringModifiers?.lowercased()) {
        case (53, _):
            if hasOwnMarks {
                ToastHUDController.shared.show(message: L("You have marks here. Click Cancel to discard them", "还有未保存的标注，要放弃请点「取消」"), symbol: "pencil")
            } else {
                cancel()
            }
        case (36, _), (76, _): finish()
        case (_, "z") where command: undo()
        case (_, "c") where command: finish(copies: true)
        default: return false
        }
        return true
    }
}

extension SensitiveImageDetector {
    /// Off the main thread; nil when the image could not be checked.
    @MainActor
    static func scan(_ image: NSImage) async -> [DetectedSensitiveRegion]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await Task.detached(priority: .utility) { try? detectSensitiveRegions(in: cg) }.value
    }
}

struct ImageAnnotationEditorView: View {
    @ObservedObject var model: ImageAnnotationEditorModel
    @ObservedObject var settings: AppSettings
    let imageSize: CGSize

    static let minWidth: CGFloat = 600

    @State private var dragged: NormalizedImageAnnotation?
    @State private var moving: NormalizedImageAnnotation?
    @FocusState private var isTyping: Bool

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                if model.detectedCount == nil { ProgressView().controlSize(.mini) }
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(model.scanFailed ? Color.orange : fg.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 34)
            .padding(.horizontal, 14)
            .overlay(WindowDragArea())

            canvas
                .frame(width: imageSize.width, height: imageSize.height)
                .clipShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                .padding(.horizontal, 12)
                .frame(minWidth: Self.minWidth)

            HStack(spacing: 2) {
                ForEach(ImageAnnotationTool.allCases) { tool in
                    if tool == .mosaic { Rectangle().fill(fg.opacity(0.14)).frame(width: 0.7, height: 16).padding(.horizontal, 4) }
                    toolButton(tool, fg: fg)
                }
                Button { model.undo() } label: {
                    PopIconView("undo-2", size: 14, color: fg.opacity(0.8)).frame(width: 30, height: 28)
                }
                .buttonStyle(PopTactileButtonStyle())
                .disabled(!model.canUndo)
                .help(L("Undo (⌘Z)", "撤销（⌘Z）"))
                .accessibilityLabel(L("Undo", "撤销"))

                Spacer(minLength: 12)

                Button(L("Cancel", "取消")) { model.cancel() }
                    .buttonStyle(PopSecondaryButtonStyle())
                Button(L("Done", "完成")) { model.finish() }
                    .buttonStyle(PopPrimaryButtonStyle())
                    .help(L("Done (↩). ⌘C finishes and copies the image", "完成（↩）。按 ⌘C 完成并复制图片"))
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .fixedSize()
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.xl))
        .padding(16)
        .environment(\.locale, settings.effectiveLocale)
        .task { await model.scanIfNeeded() }
    }

    private var hint: String {
        guard let count = model.detectedCount else { return L("Looking for sensitive info on this Mac…", "正在本机查找敏感信息…") }
        if count > 0, !model.marks.isEmpty {
            return L("\(count) covered (names not included) · click one to uncover it, ⌘Z for all", "已遮盖 \(count) 处（不含姓名）· 点一下去掉，⌘Z 全部去掉")
        }
        if model.scanFailed { return L("Couldn't check for sensitive info; cover it by hand", "没能自动查找敏感信息，请手动遮盖") }
        switch model.tool {
        case .text: return L("Click where the text goes · drag it to move", "点一下输入文字 · 拖动可移位")
        case .number: return L("Click to place the next number · drag it to move", "点一下放下一个序号 · 拖动可移位")
        default: return L("Drag to draw · click a mark to remove it", "拖动画出 · 点一下标注可去掉")
        }
    }

    private func toolButton(_ tool: ImageAnnotationTool, fg: Color) -> some View {
        let isOn = model.tool == tool
        return Button { model.tool = tool } label: {
            HStack(spacing: 4) {
                Image(systemName: tool.symbol).font(.system(size: 12, weight: .medium))
                    .environment(\.locale, Locale(identifier: "en")) // "Aa"; in Chinese the symbol is the word 格式
                Text(tool.shortTitle).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isOn ? Color.accentColor : fg.opacity(0.8))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isOn ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
        }
        .buttonStyle(PopTactileButtonStyle())
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var canvas: some View {
        let shown = model.marks.filter { $0.id != moving?.id } + [moving, dragged].compactMap { $0 }
        let unit = ImageAnnotationRenderer.unit(for: model.pixelSize) * imageSize.width / max(model.pixelSize.width, 1)
        return ZStack(alignment: .topLeading) {
            Image(nsImage: model.image).resizable().interpolation(.high)
            if shown.contains(where: { $0.tool == .mosaic }) {
                Group {
                    if let mosaic = model.mosaic { Image(nsImage: mosaic).resizable() } else { Color.black }
                }
                .mask {
                    Path { path in
                        for mark in shown where mark.tool == .mosaic { path.addRect(mark.rect(in: imageSize)) }
                    }
                }
            }
            Canvas { context, size in
                context.withCGContext { cg in
                    ImageAnnotationRenderer.drawMasks(shown, in: cg, size: size, isPreview: true)
                    ImageAnnotationRenderer.drawMarks(shown, in: cg, size: size, unit: unit)
                }
            }
            if let typing = model.typing {
                TextField(L("Text", "文字"), text: Binding(get: { model.typing?.text ?? "" }, set: { model.typing?.text = $0 }))
                    .textFieldStyle(.plain)
                    .font(.system(size: unit * ImageAnnotationRenderer.fontUnits, weight: .semibold))
                    .foregroundStyle(.white)
                    .focused($isTyping)
                    .onSubmit { model.commitTyping() }
                    .fixedSize()
                    .padding(.horizontal, unit * 1.6)
                    .padding(.vertical, unit * 0.8)
                    .background(Color(nsColor: ImageAnnotationRenderer.red), in: RoundedRectangle(cornerRadius: unit * 1.4, style: .continuous))
                    .alignmentGuide(VerticalAlignment.top) { $0.height / 2 }
                    .offset(x: typing.at.x * imageSize.width, y: typing.at.y * imageSize.height)
                    .onAppear { isTyping = true }
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    guard hypot(drag.translation.width, drag.translation.height) >= 3, model.typing == nil else { return }
                    if let mark = moving.flatMap({ m in model.marks.first { $0.id == m.id } }) ?? (dragged == nil ? model.movableMark(at: drag.startLocation, in: imageSize) : nil) {
                        moving = mark.moved(by: CGSize(width: drag.translation.width / imageSize.width, height: drag.translation.height / imageSize.height))
                    } else {
                        dragged = model.drawn(from: drag.startLocation, to: drag.location, in: imageSize)
                    }
                }
                .onEnded { drag in
                    if let moving {
                        model.change { marks in
                            if let i = marks.firstIndex(where: { $0.id == moving.id }) { marks[i] = moving }
                        }
                    } else if let dragged {
                        model.change { $0.append(dragged) }
                    } else if model.tool.isPlacedByClick || hypot(drag.translation.width, drag.translation.height) < 3 {
                        model.click(at: drag.startLocation, in: imageSize)
                    }
                    moving = nil
                    dragged = nil
                }
        )
        .accessibilityLabel(L("Screenshot, \(model.marks.count) marks", "截图，\(model.marks.count) 处标注"))
    }
}

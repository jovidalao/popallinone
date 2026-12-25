import Foundation
import AppKit
import SwiftUI

public struct StreamingConversationTurn: Identifiable, Equatable {
    public let id: UUID
    public let role: String // "user" or "assistant"
    public var text: String
    public let isInitialSystemPromptHidden: Bool

    public init(id: UUID = UUID(), role: String, text: String, isInitialSystemPromptHidden: Bool = false) {
        self.id = id
        self.role = role
        self.text = text
        self.isInitialSystemPromptHidden = isInitialSystemPromptHidden
    }
}

@MainActor
public final class StreamingSessionViewModel: ObservableObject {
    @Published public var channelTitle: String
    @Published public var trustBadge: AITrustBadge
    @Published public private(set) var turns: [StreamingConversationTurn] = []
    @Published public var isStreaming: Bool = false
    @Published public var errorMessage: String?
    /// The latest reply was stopped or failed midway: still readable and copyable, but not written back over the original.
    @Published public var latestReplyIncomplete = false
    @Published public var isPinned: Bool = false
    @Published public var followUpInput: String = ""
    @Published public var statusBanner: String?
    @Published var showsRewriteDiff = false
    /// What a running script says it is doing (`pop status`).
    @Published var activity = ""
    /// The question the user typed, shown above the first reply. (The prompt with the whole selection in it stays hidden.)
    var question: String?
    /// Who is being waited for, and since when.
    var answerer = ""
    private(set) var askedAt = Date()
    /// Other AIs that can take the conversation over.
    var otherRoutes: [AIRouteMenuItem] = []
    var onSwitchRoute: ((AIRouteMenuItem) -> Void)?
    /// A reply ended, complete or with an error; not called after a stop.
    var onFinish: (() -> Void)?

    public let payload: CapturePayload
    public var activeTask: Task<Void, Never>?
    private var activeGenerationID: UUID?
    public var runnerClosure: ((_ messages: [(role: String, text: String)], _ onChunk: @escaping @Sendable (String) -> Void) async throws -> Void)?

    public init(channelTitle: String, trustBadge: AITrustBadge, payload: CapturePayload) {
        self.channelTitle = channelTitle
        self.trustBadge = trustBadge
        self.payload = payload
    }

    /// A script answers once; it has no conversation to continue.
    var isOneShot = false

    public var supportsFollowUp: Bool {
        runnerClosure != nil && !isOneShot
    }

    public var latestAssistantResponse: String {
        turns.last(where: { $0.role == "assistant" })?.text ?? ""
    }

    public var fullConversationTranscript: String {
        turns.compactMap { turn in
            if turn.isInitialSystemPromptHidden { return nil }
            let prefix = turn.role == "user" ? L("Q:", "问：") : L("A:", "答：")
            return "\(prefix)\n\(turn.text)"
        }.joined(separator: "\n\n---\n\n")
    }

    public var visibleTurns: [StreamingConversationTurn] {
        turns.filter { !$0.isInitialSystemPromptHidden }
    }

    public func setStaticResult(_ text: String) {
        turns = [StreamingConversationTurn(role: "assistant", text: text)]
        isStreaming = false
        errorMessage = nil
    }

    public func startInitialPrompt(_ initialPrompt: String) {
        turns = [
            StreamingConversationTurn(role: "user", text: initialPrompt, isInitialSystemPromptHidden: true),
            StreamingConversationTurn(role: "assistant", text: "")
        ]
        runCurrentConversation()
    }

    public func sendFollowUp(_ text: String) {
        followUpInput = text
        sendFollowUp()
    }

    public func sendFollowUp() {
        let trimmed = followUpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming, supportsFollowUp else { return }
        followUpInput = ""
        turns.append(StreamingConversationTurn(role: "user", text: trimmed))
        turns.append(StreamingConversationTurn(role: "assistant", text: ""))
        runCurrentConversation()
    }

    /// Asks for the last reply again, after an error or because it was not good enough.
    public func regenerate() {
        guard !isStreaming, supportsFollowUp, turns.last?.role == "assistant" else { return }
        turns[turns.count - 1] = StreamingConversationTurn(role: "assistant", text: "")
        runCurrentConversation()
    }

    public func stopStreaming() {
        if isStreaming { latestReplyIncomplete = true }
        activeGenerationID = nil
        activeTask?.cancel()
        activeTask = nil
        isStreaming = false
    }

    private func runCurrentConversation() {
        guard let runnerClosure else { return }
        activeTask?.cancel()

        let generationID = UUID()
        activeGenerationID = generationID
        askedAt = Date()
        isStreaming = true
        errorMessage = nil
        latestReplyIncomplete = false
        statusBanner = nil
        activity = ""

        // Send all completed turns up to the latest user prompt (excluding the empty assistant placeholder)
        let messagesToSend: [(role: String, text: String)] = turns.dropLast().map { ($0.role, $0.text) }
        let targetAssistantTurnID = turns.last?.id

        // Ordered FIFO chunk coalescer: guarantees strict arrival order, ~30 Hz UI updates (no quadratic Markdown stutter),
        // and final flush BEFORE `isStreaming = false`!
        let chunkBuffer = OrderedStreamChunkBuffer()

        activeTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let flushPending: @MainActor () -> Void = { [weak self] in
                guard let self,
                      self.activeGenerationID == generationID,
                      let targetID = targetAssistantTurnID,
                      let idx = self.turns.firstIndex(where: { $0.id == targetID }) else {
                    return
                }
                let drained = chunkBuffer.drain()
                if !drained.isEmpty {
                    self.turns[idx].text += drained
                }
            }

            let flusherTask = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 33_000_000) // ~30 Hz smooth streaming cadence
                    flushPending()
                }
            }
            defer {
                flusherTask.cancel()
            }

            do {
                try await runnerClosure(messagesToSend) { chunk in
                    chunkBuffer.append(chunk)
                }
                flusherTask.cancel()
                flushPending()
                if self.activeGenerationID == generationID {
                    self.isStreaming = false
                    self.onFinish?()
                }
            } catch is CancellationError {
                flusherTask.cancel()
                if self.activeGenerationID == generationID {
                    self.isStreaming = false
                    self.activeGenerationID = nil
                }
            } catch {
                flusherTask.cancel()
                flushPending()
                if self.activeGenerationID == generationID {
                    self.isStreaming = false
                    self.latestReplyIncomplete = true
                    self.errorMessage = error.localizedDescription
                    self.onFinish?()
                }
            }
        }
    }
}

private final class OrderedStreamChunkBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [String] = []

    func append(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        lock.withLock {
            chunks.append(chunk)
        }
    }

    func drain() -> String {
        lock.withLock {
            guard !chunks.isEmpty else { return "" }
            let combined = chunks.joined()
            chunks.removeAll(keepingCapacity: true)
            return combined
        }
    }
}

/// How long an answer has been awaited, once that is long enough to wonder about.
struct WaitedSeconds: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            let seconds = Int(context.date.timeIntervalSince(since) + 0.5)
            if seconds >= 3 {
                Text(L("\(seconds) s", "\(seconds) 秒")).monospacedDigit()
            }
        }
    }
}

public struct StreamingResultPopoverView: View {
    @ObservedObject public var vm: StreamingSessionViewModel
    @ObservedObject public var settings: AppSettings
    public let onRequestKeyWindow: () -> Void
    public let onClose: () -> Void

    @State private var copiedLatest = false
    @State private var followAutoScroll = true

    /// Rewrite review only makes sense when the reply may replace an editable original.
    private var reviewableOriginal: String? {
        guard canReplaceOriginal, let text = vm.payload.text, !text.isEmpty else { return nil }
        return text
    }

    private var canReplaceOriginal: Bool {
        vm.payload.isEditable && vm.payload.originToken != nil
    }

    private func replaceOriginal(with text: String) {
        let textToApply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !textToApply.isEmpty else { return }
        Task { @MainActor in
            let outcome = await AXService.shared.safelyReplaceOriginalSelection(token: vm.payload.originToken, with: textToApply)
            switch outcome {
            case .replacedInPlace:
                ToastHUDController.shared.show(message: L("Replaced selected text in original field", "已安全替换原输入框中的选中文本"))
                if !vm.isPinned { onClose() }
            case .copiedBecauseContextChanged(let reason):
                vm.statusBanner = reason
                ToastHUDController.shared.show(message: reason, symbol: "shield.lefthalf.filled")
            }
        }
    }

    private func channelName(_ fg: Color) -> some View {
        Text(vm.channelTitle)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(fg)
            .lineLimit(1)
    }

    private func userBubble(_ text: String, _ fg: Color) -> some View {
        HStack {
            Spacer(minLength: 28)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(fg)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
        }
    }

    private func iconButton(_ symbol: String, help: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PopIconView(symbol, size: 16, color: active ? .popAccent : Color.secondary)
                .frame(width: 28, height: 28)
                .background(active ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))))
        .help(help)
        .accessibilityLabel(help)
    }

    public var body: some View {
        let _ = settings.appLanguage
        let fg = popForegroundColor(for: settings.appearancePreset)

        VStack(alignment: .leading, spacing: 12) {
            // Header: who answers. With other AIs at hand the name opens the list to switch to one.
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.popAccent)
                if vm.supportsFollowUp, !vm.otherRoutes.isEmpty, let onSwitch = vm.onSwitchRoute {
                    Button {
                        NativeFloatingMenuHelper.shared.presentEntries(
                            [.header(L("Ask another AI instead", "换一个 AI 回答"))] + vm.otherRoutes.map { route in
                                .init(title: route.title, subtitle: route.subtitle, symbol: route.symbolName) { onSwitch(route) }
                            }
                        )
                    } label: {
                        HStack(spacing: 4) {
                            channelName(fg)
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(fg.opacity(0.5))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PopTactileButtonStyle())
                    .help(L("Ask Another AI", "换一个 AI 回答"))
                } else {
                    channelName(fg)
                }
                PopStatusPill(vm.trustBadge.label, tone: trustTone, showDot: true)
                    .help(vm.trustBadge.detailNote)
                Spacer(minLength: 8)
                if vm.isStreaming {
                    ProgressView().controlSize(.small)
                }
                Button { vm.isPinned.toggle() } label: {
                    PopIconView("pin", size: 13, color: vm.isPinned ? .popAccent : fg.opacity(0.55))
                        .frame(width: 24, height: 24)
                        .background(vm.isPinned ? Color.accentColor.opacity(0.14) : Color.clear, in: Circle())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                .help(vm.isPinned ? L("Unpin", "取消固定") : L("Pin Panel: stays open when clicking elsewhere", "固定回复窗：点击别处不收起"))
                .accessibilityLabel(vm.isPinned ? L("Unpin", "取消固定") : L("Pin Panel", "固定回复窗"))
                // Always shown: click-away and Esc are invisible, and a pinned card has no other way out.
                PopCloseButton(label: L("Close Panel (⌘W)", "关闭回复窗（⌘W）")) {
                    vm.stopStreaming()
                    onClose()
                }
                .help(L("Close Panel (⌘W)", "关闭回复窗（⌘W）"))
            }

            // Markdown Conversation Scroll Area
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 12) {
                            if let question = vm.question { userBubble(question, fg) }
                            ForEach(vm.visibleTurns) { turn in
                                if turn.role == "user" {
                                    userBubble(turn.text, fg)
                                } else if !turn.text.isEmpty {
                                    MarkdownBlockView(text: turn.text, foregroundColor: fg)
                                        .equatable()
                                }
                            }
                            if vm.isStreaming, vm.latestAssistantResponse.isEmpty || !vm.activity.isEmpty {
                                HStack(spacing: 6) {
                                    Text(!vm.activity.isEmpty ? vm.activity
                                        : vm.answerer.isEmpty ? L("Waiting for the reply…", "正在等待回复…") : L("Waiting for \(vm.answerer)…", "正在等 \(vm.answerer) 回答…"))
                                    WaitedSeconds(since: vm.askedAt)
                                }
                                .font(.system(size: 13))
                                .foregroundStyle(fg.opacity(0.55))
                                .padding(.vertical, 6)
                            }

                            if let err = vm.errorMessage {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.orange)
                                        .padding(.top, 1)
                                    Text(err)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.orange)
                                        .textSelection(.enabled)
                                    if vm.supportsFollowUp {
                                        Spacer(minLength: 8)
                                        Button(L("Retry", "重试")) { vm.regenerate() }
                                            .buttonStyle(PopSecondaryButtonStyle())
                                            .controlSize(.small)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: PopRadius.sm))
                            }

                            Color.clear.frame(height: 2).id("STREAM_BOTTOM")
                        }
                        .padding(.trailing, 4)
                    }
                    .frame(maxHeight: 340)
                    .fixedSize(horizontal: false, vertical: true) // as tall as the answer, then scrolls
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 4).onChanged { _ in
                            followAutoScroll = false
                        }
                    )
                    .onChange(of: vm.latestAssistantResponse) { _, _ in
                        if followAutoScroll {
                            proxy.scrollTo("STREAM_BOTTOM", anchor: .bottom)
                        }
                    }

                    if !followAutoScroll && vm.isStreaming {
                        Button {
                            followAutoScroll = true
                            proxy.scrollTo("STREAM_BOTTOM", anchor: .bottom)
                        } label: {
                            Label(L("Jump to Bottom", "回到底部"), kubai: "arrow-down", size: 14)
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
                        .padding(6)
                    }
                }
            }

            if vm.showsRewriteDiff, let original = reviewableOriginal, !vm.isStreaming, !vm.latestAssistantResponse.isEmpty {
                rewriteDiffView(old: original, new: vm.latestAssistantResponse, fg: fg)
            }

            if let banner = vm.statusBanner {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                    Text(banner)
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.popAccent)
            }

            // Follow-up Input (Only rendered when session supports interactive runner!)
            if vm.supportsFollowUp {
                HStack(spacing: 8) {
                    TextField("", text: $vm.followUpInput, prompt: Text(L("Ask a follow-up, press Return to send…", "继续追问，按回车发送…")).foregroundStyle(fg.opacity(0.55)))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(fg)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                        )
                        .onTapGesture {
                            onRequestKeyWindow()
                        }
                        .onSubmit {
                            followAutoScroll = true
                            vm.sendFollowUp()
                        }

                    Button {
                        followAutoScroll = true
                        vm.sendFollowUp()
                    } label: {
                        PopIconView("circle-arrow-up", size: 22, color: .popAccent)
                    }
                    .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                    .disabled(!canSendFollowUp)
                    .help(L("Send Follow-Up (↩)", "发送追问（↩）"))
                    .accessibilityLabel(L("Send Follow-Up", "发送追问"))
                }
            }

            // The single action row.
            HStack(spacing: 6) {
                if reviewableOriginal != nil {
                    iconButton(
                        "diff",
                        help: L("Compare with Original: highlights word diffs and changes to amounts, dates, links, or numbers", "对比原文：逐词标出增删，并提醒金额、日期、链接和数字的变化"),
                        active: vm.showsRewriteDiff
                    ) {
                        vm.showsRewriteDiff.toggle()
                    }
                    .disabled(vm.latestAssistantResponse.isEmpty || vm.isStreaming)
                }
                if vm.supportsFollowUp, !vm.isStreaming, vm.errorMessage == nil {
                    iconButton("arrow.clockwise", help: L("Answer Again", "重新回答")) { vm.regenerate() }
                }
                Spacer(minLength: 8)

                if vm.isStreaming {
                    Button {
                        vm.stopStreaming()
                    } label: {
                        Label(L("Stop", "停止"), kubai: "circle-stop", size: 16)
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                } else {
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(vm.latestAssistantResponse, forType: .string)
                        copiedLatest = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            copiedLatest = false
                        }
                    } label: {
                        Label(copiedLatest ? L("Copied", "已复制") : L("Copy", "复制"), kubai: copiedLatest ? "check" : "copy", size: 16)
                    }
                    .buttonStyle(PopSecondaryButtonStyle())
                    .disabled(vm.latestAssistantResponse.isEmpty)
                }

                if canReplaceOriginal {
                    Button {
                        replaceOriginal(with: vm.latestAssistantResponse)
                    } label: {
                        Label(L("Replace", "替换原文"), kubai: "replace", size: 16, color: .white)
                    }
                    .buttonStyle(PopPrimaryButtonStyle())
                    .disabled(vm.latestAssistantResponse.isEmpty || vm.isStreaming || vm.latestReplyIncomplete)
                    .help(vm.latestReplyIncomplete
                          ? L("Reply is incomplete (stopped or errored) and cannot replace original text directly; copy and paste manually if needed", "回复未完成（已停止或出错），不能直接替换原文；可复制后自行粘贴")
                          : L("Replace Original: verifies source app, field, and selection have not changed before replacing", "替换原文：先核对原应用、输入框和选中文字都没变，防止写错地方"))
                }
            }
            .labelStyle(.titleAndIcon)
        }
        .padding(16)
        .frame(width: 480)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.xl))
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
    }

    private func rewriteDiffView(old: String, new: String, fg: Color) -> some View {
        let facts = RewriteReview.factChanges(old: old, new: new)
        let sep = L(", ", "、")
        return VStack(alignment: .leading, spacing: 6) {
            if !facts.missing.isEmpty || !facts.added.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        if !facts.missing.isEmpty {
                            Text(L("In original, missing in reply: ", "原文有、新版没有：") + facts.missing.joined(separator: sep))
                        }
                        if !facts.added.isEmpty {
                            Text(L("Added in reply: ", "新版新增：") + facts.added.joined(separator: sep))
                        }
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.orange)
                .textSelection(.enabled)
            }
            ScrollView(.vertical, showsIndicators: true) {
                Text(diffAttributed(old: old, new: new, fg: fg))
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 200)
        }
        .padding(9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
    }

    private func diffAttributed(old: String, new: String, fg: Color) -> AttributedString {
        guard let segments = RewriteReview.segments(old: old, new: new) else {
            return AttributedString(L("Text is too long for word-by-word diff", "文本较长，未显示逐词差异"))
        }
        var out = AttributedString()
        for segment in segments {
            var piece = AttributedString(segment.text)
            switch segment.kind {
            case .same:
                piece.foregroundColor = fg.opacity(0.8)
            case .inserted:
                piece.foregroundColor = fg
                piece.backgroundColor = Color.green.opacity(0.26)
            case .deleted:
                piece.foregroundColor = Color.red.opacity(0.85)
                piece.strikethroughStyle = .single
            }
            out += piece
        }
        return out
    }

    private var canSendFollowUp: Bool {
        !vm.followUpInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.isStreaming
    }

    private var trustTone: PopStatusPill.Tone {
        switch vm.trustBadge {
        case .isolatedPureQA: return .success
        case .restrictedAgent: return .warning
        case .externalApp, .plugin: return .accent
        }
    }
}

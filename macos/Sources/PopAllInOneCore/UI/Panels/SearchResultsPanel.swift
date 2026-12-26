import AppKit
import SwiftUI

extension SearchResultItem {
    var destination: URL? {
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return isHTTPURLString(value) ? URL(string: value) : nil
    }
}

@MainActor
final class SearchSession: ObservableObject {
    @Published var query: String { didSet { selected = nil } }
    @Published var isPinned = false
    @Published private(set) var engine: SearchEngineConfig
    @Published private(set) var selected: Int?
    private(set) var revision = 0
    @Published private(set) var result: Result<SearchAPIResponse, Error>?
    private var request: Task<Void, Never>?

    init(query: String, engine: SearchEngineConfig) {
        self.query = query
        self.engine = engine
    }

    var response: SearchAPIResponse? { try? result?.get() }
    var selectedURL: URL? { selected.flatMap { response?.items[$0].destination } }

    func move(_ step: Int) {
        guard let items = response?.items else { return }
        let links = items.indices.filter { items[$0].destination != nil }
        if step > 0 {
            selected = links.first { $0 > (selected ?? -1) } ?? links.last
        } else {
            selected = links.last { $0 < (selected ?? items.count) } ?? links.first
        }
    }

    func cancel() {
        request?.cancel()
        request = nil
    }

    @discardableResult
    func submit(using newEngine: SearchEngineConfig? = nil,
                search: @escaping @Sendable (String, SearchEngineConfig) async throws -> SearchAPIResponse = { try await SearchServiceRouter.search(query: $0, engine: $1) }) -> Task<Void, Never>? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        cancel()
        if let newEngine { engine = newEngine }
        selected = nil
        revision += 1
        result = nil
        let task = Task { [weak self, engine] in
            guard !Task.isCancelled else { return }
            let outcome: Result<SearchAPIResponse, Error>
            do { outcome = .success(try await search(text, engine)) }
            catch { outcome = .failure(error) }
            guard !Task.isCancelled else { return }
            self?.result = outcome
        }
        request = task
        return task
    }
}

struct SearchResultsPanel: View {
    @ObservedObject var session: SearchSession
    @ObservedObject var settings: AppSettings
    let available: CGSize
    let open: (URL) -> Void
    let close: () -> Void
    @FocusState private var editing: Bool
    @State private var engines: [SearchEngineConfig] = []
    private var fg: Color { popForegroundColor(for: settings.appearancePreset) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(fg.opacity(0.65))
                TextField(L("Search", "搜索"), text: $session.query)
                    .textFieldStyle(.plain).font(.system(size: 15))
                    .focused($editing)
                    .onSubmit { session.submit() }
                if engines.count > 1 {
                    Menu(session.engine.displayName) {
                        ForEach(engines) { engine in
                            Button(engine.displayName) { session.submit(using: engine) }
                        }
                    }
                    .menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 140)
                    .disabled(session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Text(session.engine.displayName).font(.system(size: 12)).foregroundStyle(fg.opacity(0.7))
                }
                if let response = session.response, !response.items.isEmpty || response.summaryAnswer != nil {
                    icon("copy", L("Copy All as Markdown", "复制全部为 Markdown")) { copy(response.markdownDocument) }
                }
                icon("pin", session.isPinned ? L("Unpin", "取消固定") : L("Pin", "固定"), active: session.isPinned) {
                    session.isPinned.toggle()
                }
                PopCloseButton(label: L("Close Panel (⌘W)", "关闭浮窗（⌘W）"), action: close)
                    .help(L("Close Panel (⌘W)", "关闭浮窗（⌘W）"))
            }
            .lineLimit(1)
            Divider()
            Group {
                switch session.result {
                case nil:
                    ProgressView(L("Searching…", "正在搜索…")).controlSize(.small)
                case .failure(let error):
                    VStack(spacing: 10) {
                        Text(error.localizedDescription).lineLimit(5).textSelection(.enabled)
                        Button(L("Retry", "重试")) { session.submit() }.buttonStyle(PopSecondaryButtonStyle())
                    }
                case .success(let response):
                    results(response).id(session.revision)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(fg)
        .padding(16)
        // Leave room for the outer shadow and screen-edge margins on the anchor display.
        .frame(width: min(660, max(0, available.width - 40)),
               height: min(580, max(0, available.height - 44)))
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.xl))
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
        .onAppear { editing = true }
        .onChange(of: settings.searchEngines, initial: true) { _, values in
            if !values.contains(session.engine) { close(); return }
            engines = values.filter { $0.isAPI && $0.isUsable }
        }
    }

    @ViewBuilder private func results(_ response: SearchAPIResponse) -> some View {
        let answer = response.summaryAnswer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if answer.isEmpty && response.items.isEmpty {
            Text(L("No results for “\(response.query)”", "没有找到与「\(response.query)」相关的结果")).lineLimit(3)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        if !answer.isEmpty {
                            SearchExcerpt(text: answer, lines: response.items.isEmpty ? nil : 4, summary: true)
                                .padding(8)
                                .contextMenu { Button(L("Copy Summary", "复制摘要")) { copy(answer) } }
                            if !response.items.isEmpty { Divider() }
                        }
                        ForEach(response.items.indices, id: \.self) { index in
                            SearchRow(item: response.items[index], selected: session.selected == index, open: open)
                                .id(index)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Keep the entire row hit area clear of the expanded overlay scroller.
                    .padding(.trailing, NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay) + 2)
                }
                .onChange(of: session.selected) { _, index in
                    if let index { proxy.scrollTo(index) }
                }
            }
        }
    }
}

private struct SearchRow: View {
    let item: SearchResultItem
    let selected: Bool
    let open: (URL) -> Void
    @State private var hovered = false

    var body: some View {
        let url = item.destination
        let title = item.title.isEmpty ? item.url : item.title
        VStack(alignment: .leading, spacing: 4) {
            if let host = url?.host {
                Label(host, systemImage: "globe").font(.system(size: 11)).opacity(0.75).lineLimit(1)
                    .padding(.trailing, 30)
            }
            Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
            if !item.snippet.isEmpty { SearchExcerpt(text: item.snippet, lines: 2, summary: false) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(hovered ? 0.055 : 0),
                    in: RoundedRectangle(cornerRadius: PopRadius.sm))
        .contentShape(Rectangle())
        .onTapGesture { if let url { open(url) } }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text(L("Open Link", "打开链接"))) { if let url { open(url) } }
        .overlay(alignment: .topTrailing) {
            if let url, hovered || selected {
                icon("copy", L("Copy Link", "复制链接")) { copy(url.absoluteString) }
            }
        }
        .onHover { hovered = $0 }
        .contextMenu {
            if let url { Button(L("Copy Link", "复制链接")) { copy(url.absoluteString) } }
            Button(L("Copy Title", "复制标题")) { copy(title) }
            if !item.snippet.isEmpty { Button(L("Copy Snippet", "复制片段")) { copy(item.snippet) } }
        }
    }
}

private struct SearchExcerpt: View {
    let text: String
    let lines: Int?
    let summary: Bool
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var visibleHeight: CGFloat = 0

    var body: some View {
        let content = Text(text).font(.system(size: summary ? 14 : 13)).opacity(summary ? 1 : 0.76)
        if let lines {
            VStack(alignment: .leading, spacing: 3) {
                content.lineLimit(expanded ? nil : lines)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
                    .background {
                        content.fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                            .hidden()
                    }
                if expanded || fullHeight > visibleHeight + 0.5 {
                    Button(expanded ? L("Show Less", "收起") : L("Show More", "展开")) { expanded.toggle() }
                        .buttonStyle(PopInlineButtonStyle(tint: .popAccent, hInset: 0, vInset: 0))
                        .font(.system(size: 12))
                }
            }
        } else {
            content.textSelection(.enabled)
        }
    }
}

@MainActor private func icon(_ name: String, _ label: String, active: Bool = false,
                             action: @escaping () -> Void) -> some View {
    Button(action: action) {
        PopIconView(name, size: 16, color: active ? .popAccent : .secondary)
            .frame(width: 28, height: 28)
            .background(active ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: PopRadius.xs))
    }
    .buttonStyle(PopTactileButtonStyle()).help(label).accessibilityLabel(label)
}

@MainActor private func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    ToastHUDController.shared.show(message: L("Copied", "已复制"), symbol: "checkmark.circle.fill")
}

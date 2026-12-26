import SwiftUI

/// What goes to an AI, before it goes: the instruction of an action or the user's own question, open for editing.
@MainActor
final class AskQuestionSession: ObservableObject {
    @Published var question: String
    /// Whose instruction is in the field; nil for the user's own question.
    @Published private(set) var action: CustomPromptAction?
    /// Who answers; nil when a plugin asks and goes on by itself.
    @Published var route: AIRouteMenuItem?
    let routes: [AIRouteMenuItem]
    /// What the user can switch to, best first.
    let actions: [CustomPromptAction]
    /// The beginning of the selected text, which goes along.
    let excerpt: String
    let hint: String
    /// The question of a plugin that can also go without an answer.
    private let canBeEmpty: Bool
    /// What was in the field for each action, so that looking at another one loses nothing.
    private var drafts: [String: String] = [:]

    init(question: String = "", action: CustomPromptAction? = nil, actions: [CustomPromptAction] = [],
         route: AIRouteMenuItem? = nil, routes: [AIRouteMenuItem] = [], about payload: CapturePayload? = nil, hint: String? = nil, canBeEmpty: Bool = false) {
        self.question = action.map { Self.instruction(of: $0.promptTemplate) } ?? question
        self.action = action
        self.actions = actions
        self.route = route
        self.routes = routes
        excerpt = String((payload?.text ?? "").prefix(200)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.canBeEmpty = canBeEmpty
        self.hint = hint ?? L("What do you want to know?", "想问什么？")
    }

    /// The part of a template to show: the selection it ends with is shown as going along.
    static func instruction(of template: String) -> String {
        let whole = template.trimmingCharacters(in: .whitespacesAndNewlines)
        for placeholder in ["{{input}}", "{{text}}"] where whole.hasSuffix(placeholder) {
            let start = whole.dropLast(placeholder.count)
            if !start.contains("{{input}}"), !start.contains("{{text}}") { return start.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return whole
    }

    /// An empty field sends the bare selection.
    var template: String { trimmedQuestion.isEmpty ? "{{input}}" : trimmedQuestion }
    var trimmedQuestion: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The user wrote or changed what is in the field, so it is not thrown away by a click elsewhere.
    var isOwnWording: Bool { trimmedQuestion != (action.map { Self.instruction(of: $0.promptTemplate) } ?? "") }
    /// Without an instruction the content is only put into the AI app, for the user to go on there.
    var onlyFillsIn: Bool { trimmedQuestion.isEmpty && route?.id.hasPrefix("route.app.") == true }
    var canSend: Bool {
        !trimmedQuestion.isEmpty || canBeEmpty || onlyFillsIn || action.map { Self.instruction(of: $0.promptTemplate).isEmpty } == true
    }

    /// The first four, with the chosen one always among them.
    var visibleActions: [CustomPromptAction] {
        let first = Array(actions.prefix(4))
        guard let action, actions.contains(where: { $0.id == action.id }), !first.contains(where: { $0.id == action.id }) else { return first }
        return first.dropLast() + [action]
    }

    func pick(_ next: CustomPromptAction) {
        drafts[action?.id ?? ""] = question
        action = next
        question = drafts[next.id] ?? Self.instruction(of: next.promptTemplate)
    }
}

/// The last look before something goes to an AI: what is asked, what goes along, and who answers. The answer opens
/// where that AI answers, in its own app or in the reply window.
struct AskQuestionPanel: View {
    @ObservedObject var session: AskQuestionSession
    @ObservedObject var settings: AppSettings
    let onPickRoute: (AIRouteMenuItem) -> Void
    let onSend: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        VStack(alignment: .leading, spacing: 8) {
            if !session.actions.isEmpty { actionRow(fg) }
            TextField("", text: $session.question, prompt: Text(session.hint).foregroundStyle(fg.opacity(0.5)), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...8)
                .fixedSize(horizontal: false, vertical: true)
                .focused($isFocused)
                .accessibilityLabel(session.route == nil ? session.hint : L("What to Ask", "要问的内容"))
                .padding(.horizontal, 6)
                .padding(.top, 4)

            if let current = session.route, !current.material.isEmpty {
                HStack(spacing: 6) {
                    PopIconView(session.excerpt.isEmpty ? "image" : "text-quote", size: 12, color: fg.opacity(0.55))
                    Text(current.material).layoutPriority(1)
                    if !session.excerpt.isEmpty { Text(session.excerpt).truncationMode(.tail).opacity(0.8) }
                }
                .font(.system(size: 11))
                .foregroundStyle(fg.opacity(0.65))
                .lineLimit(1)
                .padding(.horizontal, 6)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(L("Goes along: \(current.material)", "一起发送：\(current.material)"))
            }

            HStack(spacing: 6) {
                if let current = session.route {
                    Button {
                        NativeFloatingMenuHelper.shared.presentEntries(session.routes.map { route in
                            .init(title: route.title, subtitle: route.subtitle, symbol: route.symbolName) { onPickRoute(route) }
                        })
                    } label: {
                        HStack(spacing: 4) {
                            PopIconView(current.symbolName, size: 12, color: fg.opacity(0.7))
                            Text(current.title).lineLimit(1)
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).opacity(0.6)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
                    .help(current.subtitle)
                    .accessibilityLabel(L("Send to \(current.title)", "发给 \(current.title)"))
                }

                Spacer(minLength: 8)
                if session.onlyFillsIn, let current = session.route {
                    Text(L("Only fills in \(current.title)", "只填入 \(current.title)，不发送"))
                        .font(.system(size: 11))
                        .foregroundStyle(fg.opacity(0.65))
                        .lineLimit(1)
                }
                Button(action: onSend) {
                    PopIconView("circle-arrow-up", size: 22, color: .popAccent)
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                .disabled(!session.canSend)
                .opacity(session.canSend ? 1 : 0.4)
                .help(L("Send (↩)", "发送（↩）"))
                .accessibilityLabel(L("Send", "发送"))
            }
        }
        .padding(8)
        .frame(width: 400)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.lg))
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
        .onAppear { isFocused = true }
    }

    private func actionRow(_ fg: Color) -> some View {
        HStack(spacing: 4) {
            ForEach(session.visibleActions) { action in
                let isChosen = session.action?.id == action.id
                Button { session.pick(action); isFocused = true } label: {
                    Text(action.displayTitle)
                        .font(.system(size: 12, weight: isChosen ? .semibold : .medium))
                        .foregroundStyle(isChosen ? Color.popAccent : fg.opacity(0.75))
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(isChosen ? Color.popAccent.opacity(0.14) : fg.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
            let rest = session.actions.filter { action in !session.visibleActions.contains { $0.id == action.id } }
            if !rest.isEmpty {
                Button {
                    NativeFloatingMenuHelper.shared.presentEntries(rest.map { action in
                        .init(title: action.displayTitle, symbol: action.symbolName) { session.pick(action); isFocused = true }
                    })
                } label: {
                    PopIconView("more-horizontal", size: 13, color: fg.opacity(0.7)).frame(width: 26, height: 24).contentShape(Capsule())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
                .help(L("More AI Actions", "更多 AI 动作"))
                .accessibilityLabel(L("More AI Actions", "更多 AI 动作"))
            }
            Spacer(minLength: 0)
        }
    }
}

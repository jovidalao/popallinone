import SwiftUI

@MainActor
final class AskQuestionSession: ObservableObject {
    @Published var question: String
    @Published var route: AIRouteMenuItem
    let routes: [AIRouteMenuItem]

    init(question: String, route: AIRouteMenuItem, routes: [AIRouteMenuItem]) {
        self.question = question
        self.route = route
        self.routes = routes
    }

    var trimmedQuestion: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// The user's own question about what they selected: one field, and who answers. The answer opens where that AI
/// answers, in its own app or in the reply window.
struct AskQuestionPanel: View {
    @ObservedObject var session: AskQuestionSession
    @ObservedObject var settings: AppSettings
    let onPickRoute: (AIRouteMenuItem) -> Void
    let onSend: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        VStack(alignment: .leading, spacing: 8) {
            TextField("", text: $session.question, prompt: Text(L("What do you want to know?", "想问什么？")).foregroundStyle(fg.opacity(0.5)), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...5)
                .focused($isFocused)
                .accessibilityLabel(L("Your Question", "你的问题"))
                .padding(.horizontal, 6)
                .padding(.top, 4)

            HStack(spacing: 6) {
                Button {
                    NativeFloatingMenuHelper.shared.presentEntries(session.routes.map { route in
                        .init(title: route.title, subtitle: route.subtitle, symbol: route.symbolName) { onPickRoute(route) }
                    })
                } label: {
                    HStack(spacing: 4) {
                        PopIconView(session.route.symbolName, size: 12, color: fg.opacity(0.7))
                        Text(session.route.title).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).opacity(0.6)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .contentShape(Capsule())
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
                .help(session.route.subtitle)
                .accessibilityLabel(L("Send to \(session.route.title)", "发给 \(session.route.title)"))

                Spacer(minLength: 8)
                Text(session.route.material)
                    .font(.system(size: 11))
                    .foregroundStyle(fg.opacity(0.55))
                    .lineLimit(1)
                Button(action: onSend) {
                    PopIconView("circle-arrow-up", size: 22, color: .accentColor)
                }
                .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
                .disabled(session.trimmedQuestion.isEmpty)
                .opacity(session.trimmedQuestion.isEmpty ? 0.4 : 1)
                .help(L("Send (↩)", "发送（↩）"))
                .accessibilityLabel(L("Send", "发送"))
            }
        }
        .padding(8)
        .frame(width: 380)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .roundedCard(PopRadius.lg))
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
        .onAppear { isFocused = true }
    }
}

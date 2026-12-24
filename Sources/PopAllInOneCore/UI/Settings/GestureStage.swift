import SwiftUI

/// The gesture itself, at the top of the page about it: a selection with the user's own action bar under it,
/// or Screen Brush over a picture. Decoration; the page subtitle says the same in words.
struct GestureStage: View {
    enum Gesture { case selection, brush }

    let gesture: Gesture
    @ObservedObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        Color.clear
            .frame(height: gesture == .selection ? 132 : 176)
            .overlay {
                switch gesture {
                case .selection: selection
                case .brush: GeometryReader { brush($0.size) }
                }
            }
            .background(palette.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous).strokeBorder(palette.hairlineBorder))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var selection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(L("We’re moving the launch to", "发布改到"))
                PopMarkedText(L("Thursday afternoon", "周四下午三点"), mark: .selection)
                Text(L("so the team can finish.", "，先通知客服。"))
            }
            .font(.system(size: 17, weight: .medium))
            .lineLimit(1)
            CapsuleActionBarView(
                actions: AppCoordinator.shared.buildOrderedActions(for: CapturePayload(
                    source: .mouseSelection, text: L("Thursday afternoon", "周四下午三点"), anchorRectOnScreen: .zero, screenFrame: .zero), using: settings),
                maxPrimaryCount: settings.maxPrimaryActions, appearance: settings.appearancePreset.solid(in: scheme), tooltipPlacement: .bottom,
                aiRoutes: [], searchEngines: settings.searchEngines, noteTargets: settings.noteTargets,
                activeNoteTargetName: settings.activeNoteTarget.displayName, wordCountBadge: nil,
                onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }, onTriggerSearchEngine: { _ in },
                onTriggerTextTransform: { _ in }, onCopyWordCountStats: {}
            )
        }
    }

    /// Positions are parts of the poster: the line "MOTOR CARAVANS", and the smoke over the volcano.
    private func brush(_ card: CGSize) -> some View {
        let poster = OnboardingFlowView.poster
        let size = CGSize(width: card.width, height: card.width * poster.size.height / max(poster.size.width, 1))
        let words = Path { p in
            p.move(to: CGPoint(x: size.width * 0.685, y: size.height * 0.444))
            p.addQuadCurve(to: CGPoint(x: size.width * 0.912, y: size.height * 0.436), control: CGPoint(x: size.width * 0.8, y: size.height * 0.426))
        }
        let loop = Path(ellipseIn: CGRect(x: size.width * 0.07, y: size.height * 0.30, width: size.width * 0.44, height: size.height * 0.30))
            .rotation(.degrees(-4)).trim(from: 0, to: drawn)
        let line = StrokeStyle(lineWidth: size.height * 0.052, lineCap: .round)
        return ZStack(alignment: .topLeading) {
            Image(nsImage: poster).resizable()
            words.trim(from: 0, to: drawn).stroke(PopMarkedText.highlighter.opacity(0.55), style: line)
            loop.stroke(Color(red: 0.24, green: 0.72, blue: 1).opacity(0.4), lineWidth: 9)
            loop.stroke(Color(red: 0.42, green: 0.62, blue: 1), lineWidth: 3.6)
            loop.stroke(Color.white.opacity(0.92), lineWidth: 1.4)
        }
        .frame(width: size.width, height: size.height)
        .offset(y: -size.height * 0.27)
        .onAppear { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8).delay(0.15)) { drawn = 1 } }
    }
}

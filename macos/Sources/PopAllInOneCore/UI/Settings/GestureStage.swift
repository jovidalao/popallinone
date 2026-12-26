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

    private func brush(_ card: CGSize) -> some View {
        let poster = BrushMarks.poster
        let size = CGSize(width: card.width, height: card.width * poster.size.height / max(poster.size.width, 1))
        return ZStack(alignment: .topLeading) {
            Image(nsImage: poster).resizable()
            BrushMarks(size: size, words: drawn, loop: drawn)
        }
        .frame(width: size.width, height: size.height)
        .offset(y: -size.height * 0.27)
        .onAppear { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8).delay(0.15)) { drawn = 1 } }
    }
}

import SwiftUI
import AppKit

// The welcome guide's demos. Everything in one is a function of the time in its loop, so any moment can be drawn alone.

/// Plays one demo while its page is up, from the start each time the page is turned to.
struct DemoLoop<Content: View>: View {
    /// Shows every demo with something in it: what Reduce Motion and pictures of the guide get.
    static var best: Double { 3 }

    let duration: Double
    let playing: Bool
    /// Stops the demo at this moment.
    let moment: Double?
    @ViewBuilder let content: (Double) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    var body: some View {
        let still = moment ?? (reduceMotion ? Self.best : nil)
        TimelineView(.animation(paused: !playing || still != nil)) { context in
            content(still ?? max(0, context.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: duration))
        }
        .onChange(of: playing) { if playing { start = .now } }
        .transaction { $0.animation = nil } // or turning the page would also animate the jump back to the start
        .geometryGroup() // the page still slides: its movement is animated out here
        .allowsHitTesting(false)
    }
}

enum DemoTime {
    /// 0 before `from`, 1 after `to`, eased in between.
    static func ramp(_ t: Double, _ from: Double, _ to: Double) -> CGFloat {
        let x = min(max((t - from) / (to - from), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// There from `from` until `to`, fading at both ends.
    static func shown(_ t: Double, _ from: Double, _ to: Double) -> CGFloat {
        min(ramp(t, from, from + 0.22), 1 - ramp(t, to - 0.18, to))
    }

    /// Where the pointer is after the moves begun so far.
    static func pointer(_ t: Double, from start: CGPoint, _ moves: [(from: Double, to: Double, point: CGPoint)]) -> CGPoint {
        moves.reduce(start) { p, move in
            let done = ramp(t, move.from, move.to)
            return CGPoint(x: p.x + (move.point.x - p.x) * done, y: p.y + (move.point.y - p.y) * done)
        }
    }
}

/// The system's own arrow with its tip at `tip`.
private struct DemoPointer: View {
    let tip: CGPoint
    var pressed: CGFloat = 0

    var body: some View {
        let arrow = NSCursor.arrow
        let size = arrow.image.size, spot = arrow.hotSpot
        Image(nsImage: arrow.image)
            .scaleEffect(1.35 - pressed * 0.2, anchor: UnitPoint(x: spot.x / size.width, y: spot.y / size.height))
            .position(x: tip.x + size.width / 2 - spot.x, y: tip.y + size.height / 2 - spot.y)
    }
}

/// The real action bar with the buttons everybody starts with. Its only input is the highlight, so SwiftUI does not
/// build it again with every frame.
private struct DemoBar: View {
    var highlighted: Int?
    @Environment(\.colorScheme) private var scheme

    static let height = CapsuleActionBarView.buttonHeight + 2 * CapsuleActionBarView.barInset
    private static let iconButton = CapsuleActionBarView.iconSize + 2 * CapsuleActionBarView.buttonHPadding

    /// The middle of Translate and of Explain, from the bar's left edge.
    static var translate: CGFloat { CapsuleActionBarView.barInset + iconButton * 1.5 + 2 }
    static var ask: CGFloat {
        let label = (ActionDescriptor.standardBuiltinActions[2].title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
        return CapsuleActionBarView.barInset + (iconButton + 2) * 2 + (iconButton + 5 + label) / 2
    }

    var body: some View {
        CapsuleActionBarView(
            actions: Array(ActionDescriptor.standardBuiltinActions.prefix(5)), maxPrimaryCount: 5,
            appearance: scheme == .dark ? .dark : .light, aiRoutes: [], highlightedIndex: highlighted,
            onTriggerAction: { _ in }, onTriggerAIRoute: { _ in }
        )
        .fixedSize()
    }
}

private extension View {
    func demoPaper(_ radius: CGFloat = PopRadius.lg) -> some View {
        background(.white, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 30, y: 16)
            .environment(\.colorScheme, .light)
    }

    /// Comes up out of its top edge, the way the app's panels do.
    func demoShown(_ amount: CGFloat) -> some View {
        scaleEffect(0.94 + 0.06 * amount, anchor: .top).opacity(amount)
    }
}

// MARK: - Select, translate, ask

struct SelectDemo: View {
    static let duration = 11.0

    let playing: Bool
    let moment: Double?
    /// The AI that would answer, when it does so right here.
    let ai: String?
    @Environment(\.colorScheme) private var scheme

    private static let font = NSFont.systemFont(ofSize: 20, weight: .semibold)
    private static let paper = CGRect(x: 45, y: 74, width: 440, height: 412)
    private static let line = CGPoint(x: paper.minX + 32, y: 176) // left end, middle
    private static let barOrigin = CGPoint(x: 176, y: 204)
    private static let rest = CGPoint(x: 400, y: 420)

    static var sentence: String { L("発売は木曜日に延期になりました。", "We’re moving the launch to Thursday.") }
    static var width: CGFloat { (sentence as NSString).size(withAttributes: [.font: font]).width }

    static func pointer(_ t: Double, width: CGFloat) -> CGPoint {
        let y = barOrigin.y + DemoBar.height / 2 + 4
        return DemoTime.pointer(t, from: rest, [
            (0.7, 1.3, line),
            (1.4, 2.2, CGPoint(x: line.x + width, y: line.y + 4)),
            (2.6, 3.2, CGPoint(x: barOrigin.x + DemoBar.translate, y: y)),
            (5.8, 6.3, CGPoint(x: barOrigin.x + DemoBar.ask, y: y)),
            (10.2, 10.9, rest)
        ])
    }

    var body: some View {
        let width = Self.width
        let translation = L("The launch has moved to Thursday.", "我们把发布改到周四。")
        let answer = L("The launch moved to Thursday. Reschedule the announcement and let support know today.", "发布改到周四了。记得顺延公告，今天就通知客服。")
        DemoLoop(duration: Self.duration, playing: playing, moment: moment) { t in
            let there = 1 - DemoTime.ramp(t, 10.1, 10.4)
            let tip = Self.pointer(t, width: width)
            ZStack(alignment: .topLeading) {
                page(selected: (t < 2.2 ? max(0, tip.x - Self.line.x) * (t < 1.4 ? 0 : 1) : width), of: width, opacity: there)
                DemoBar(highlighted: (3.1..<4).contains(t) ? 1 : (6.2..<7).contains(t) ? 2 : nil)
                    .demoShown(max(DemoTime.shown(t, 2.3, 3.6), DemoTime.shown(t, 5.5, 6.7)))
                    .offset(x: Self.barOrigin.x, y: Self.barOrigin.y)
                card(L("Translate", "翻译"), "character.bubble", translation, written: 1)
                    .demoShown(DemoTime.shown(t, 3.55, 5.5))
                card(ai.map { L("Explain · \($0)", "解释 · \($0)") } ?? L("Explain", "解释"), "sparkles", answer, written: min(max((t - 6.95) / 1.3, 0), 1))
                    .demoShown(DemoTime.shown(t, 6.65, 10.3))
                DemoPointer(tip: tip, pressed: max(DemoTime.shown(t, 1.25, 2.3), DemoTime.shown(t, 3.2, 3.65), DemoTime.shown(t, 6.3, 6.75)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Demo: a sentence is selected, the action bar appears, Translate and then Explain show their answers in place",
                              "演示：选中一句话，动作栏弹出，点翻译和解释后就地显示结果"))
    }

    /// A message with one real sentence; the rest of it is only lines.
    private func page(selected: CGFloat, of width: CGFloat, opacity: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            HStack(spacing: 10) {
                Circle().fill(.black.opacity(0.09)).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 6) { bar(92); bar(58) }
            }
            .offset(x: 32, y: 28)
            Rectangle().fill(Color.accentColor.opacity(0.2))
                .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor).frame(width: 2) }
                .overlay(alignment: .trailing) { Rectangle().fill(Color.accentColor).frame(width: 2) }
                .frame(width: selected, height: 30)
                .opacity(selected > 0 ? opacity : 0)
                .offset(x: 32, y: Self.line.y - Self.paper.minY - 15)
            Text(Self.sentence).font(.system(size: 20, weight: .semibold)).foregroundStyle(.black.opacity(0.88))
                .fixedSize()
                .frame(height: 30)
                .offset(x: 32, y: Self.line.y - Self.paper.minY - 15)
            VStack(alignment: .leading, spacing: 18) { bar(352); bar(320); bar(338); bar(176); Color.clear.frame(height: 2); bar(330); bar(204) }
                .offset(x: 32, y: 146)
        }
        .frame(width: Self.paper.width, height: Self.paper.height)
        .demoPaper()
        .offset(x: Self.paper.minX, y: Self.paper.minY)
    }

    private func bar(_ width: CGFloat) -> some View {
        Capsule().fill(.black.opacity(0.08)).frame(width: width, height: 9)
    }

    private func card(_ title: String, _ icon: String, _ text: String, written: Double) -> some View {
        let palette = PopPalette(colorScheme: scheme)
        let shape = RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { PopIconView(icon, size: 13, color: palette.secondaryText); Text(title) }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(palette.secondaryText)
            // All of it takes its room from the start, so that the card does not grow while the answer is written.
            Text(text).hidden()
                .overlay(alignment: .topLeading) { Text(text.prefix(Int(written * Double(text.count)))) }
                .font(.system(size: 16)).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(palette.primaryText)
        .padding(18)
        .frame(width: 330, alignment: .leading)
        .background(scheme == .dark ? palette.windowCanvas : .white, in: shape)
        .overlay(shape.strokeBorder(palette.hairlineBorder))
        .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
        .offset(x: 124, y: Self.barOrigin.y)
    }
}

// MARK: - Screen Brush

/// Both strokes of Screen Brush on the poster: the highlighter on "MOTOR CARAVANS", the lasso around `target`.
/// A real poster (WPA, 1938, public domain): words that a mouse cannot select, and something worth circling.
struct BrushMarks: View {
    static let poster = Bundle.module.url(forResource: "guide-poster", withExtension: "webp").flatMap(NSImage.init(contentsOf:)) ?? NSImage()

    /// What is circled, in parts of the poster.
    static let smoke = CGRect(x: 0.07, y: 0.30, width: 0.44, height: 0.30)
    static let volcano = CGRect(x: 0.12, y: 0.655, width: 0.49, height: 0.31)

    let size: CGSize
    var words: CGFloat
    var loop: CGFloat
    var target = BrushMarks.smoke

    static func wordsPath(in size: CGSize) -> Path {
        Path { p in
            p.move(to: CGPoint(x: size.width * 0.685, y: size.height * 0.444))
            p.addQuadCurve(to: CGPoint(x: size.width * 0.912, y: size.height * 0.436), control: CGPoint(x: size.width * 0.8, y: size.height * 0.426))
        }
    }

    static func loopPath(around target: CGRect, in size: CGSize) -> Path {
        let box = target.applying(CGAffineTransform(scaleX: size.width, y: size.height))
        return Path(ellipseIn: box).applying(CGAffineTransform(translationX: box.midX, y: box.midY).rotated(by: -.pi / 45).translatedBy(x: -box.midX, y: -box.midY))
    }

    var body: some View {
        let lasso = Self.loopPath(around: target, in: size).trim(from: 0, to: loop)
        ZStack(alignment: .topLeading) {
            Self.wordsPath(in: size).trim(from: 0, to: words)
                .stroke(PopMarkedText.highlighter.opacity(0.55), style: StrokeStyle(lineWidth: size.height * 0.052, lineCap: .round))
            lasso.stroke(Color(red: 0.24, green: 0.72, blue: 1).opacity(0.4), lineWidth: 9)
            lasso.stroke(Color(red: 0.42, green: 0.62, blue: 1), lineWidth: 3.6)
            lasso.stroke(Color.white.opacity(0.92), lineWidth: 1.4)
        }
        .frame(width: size.width, height: size.height)
    }
}

struct BrushDemo: View {
    static let duration = 10.6

    let playing: Bool
    let moment: Double?
    /// The shortcut, one keycap each.
    let keys: [String]
    @Environment(\.colorScheme) private var scheme

    private static let poster = CGRect(x: 30, y: 62, width: 470, height: 348)
    private static let rest = CGPoint(x: 330, y: 452)

    /// While a stroke is drawn, the pointer is at its end.
    static func pointer(_ t: Double) -> CGPoint {
        func end(_ path: Path, _ amount: CGFloat) -> CGPoint {
            let p = path.trimmedPath(from: 0, to: max(amount, 0.001)).currentPoint ?? .zero
            return CGPoint(x: p.x + poster.minX, y: p.y + poster.minY)
        }
        return DemoTime.pointer(t, from: rest, [
            (1.1, 1.6, end(BrushMarks.wordsPath(in: poster.size), words(t))),
            (4.9, 5.6, end(BrushMarks.loopPath(around: BrushMarks.volcano, in: poster.size), loop(t))),
            (7.6, 8.4, rest)
        ])
    }

    private static func words(_ t: Double) -> CGFloat { DemoTime.ramp(t, 1.7, 2.4) }
    private static func loop(_ t: Double) -> CGFloat { DemoTime.ramp(t, 5.7, 6.9) }

    var body: some View {
        DemoLoop(duration: Self.duration, playing: playing, moment: moment) { t in
            ZStack(alignment: .topLeading) {
                Image(nsImage: BrushMarks.poster).resizable()
                    .overlay {
                        BrushMarks(size: Self.poster.size, words: Self.words(t), loop: 0).opacity(1 - DemoTime.ramp(t, 4.5, 4.8))
                        BrushMarks(size: Self.poster.size, words: 0, loop: Self.loop(t), target: BrushMarks.volcano).opacity(1 - DemoTime.ramp(t, 7.0, 7.3))
                    }
                    .frame(width: Self.poster.width, height: Self.poster.height)
                    .clipShape(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
                    .shadow(color: .black.opacity(0.36), radius: 30, y: 16)
                    .offset(x: Self.poster.minX, y: Self.poster.minY)
                words.demoShown(DemoTime.shown(t, 2.55, 4.7))
                cutout(lifted: DemoTime.ramp(t, 7.0, 7.5), opacity: DemoTime.shown(t, 6.95, 10.2))
                keycaps(pressed: max(DemoTime.shown(t, 0.6, 1.1), DemoTime.shown(t, 4.7, 5.2)))
                DemoPointer(tip: Self.pointer(t), pressed: max(DemoTime.shown(t, 1.6, 2.5), DemoTime.shown(t, 5.6, 7)))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Demo on a poster: a highlighter stroke takes the words “MOTOR CARAVANS” out, and a circle keeps the volcano as a screenshot",
                              "海报上的演示：涂抹取出文字「MOTOR CARAVANS」，圈选把火山留成截图"))
    }

    /// What the highlighter took, over the same action bar.
    private var words: some View {
        let palette = PopPalette(colorScheme: scheme)
        let shape = RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "MOTOR CARAVANS").font(.system(size: 16, weight: .medium)).foregroundStyle(palette.primaryText)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(scheme == .dark ? palette.windowCanvas : .white, in: shape)
                .overlay(shape.strokeBorder(palette.hairlineBorder))
            DemoBar()
        }
        .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
        .offset(x: 262, y: Self.poster.minY + Self.poster.height * 0.5)
    }

    /// The circled part rises off the poster and stays.
    private func cutout(lifted: CGFloat, opacity: CGFloat) -> some View {
        let whole = Self.poster.size, part = Self.loopBox
        let shape = RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
        return Image(nsImage: BrushMarks.poster).resizable()
            .frame(width: whole.width, height: whole.height)
            .offset(x: -part.minX, y: -part.minY)
            .frame(width: part.width, height: part.height, alignment: .topLeading)
            .clipShape(shape)
            .padding(5)
            .background(.white, in: RoundedRectangle(cornerRadius: PopRadius.sm + 5, style: .continuous))
            .shadow(color: .black.opacity(0.4 * lifted), radius: 24, y: 14)
            .scaleEffect(1 + 0.14 * lifted)
            .opacity(opacity)
            .offset(x: Self.poster.minX + part.minX - 5 + 58 * lifted, y: Self.poster.minY + part.minY - 5 - 78 * lifted)
    }

    private static let loopBox = BrushMarks.loopPath(around: BrushMarks.volcano, in: poster.size).boundingRect.insetBy(dx: -8, dy: -8)

    private func keycaps(pressed: CGFloat) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key).font(.system(size: 22, weight: .semibold)).foregroundStyle(.black.opacity(0.85))
                    .frame(minWidth: 52, minHeight: 52)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous)
                        shape.fill(Color(white: 0.76)).offset(y: 4 - 4 * pressed)
                        shape.fill(.white)
                        shape.fill(Color.accentColor.opacity(0.18 * pressed))
                    }
                    .offset(y: 4 * pressed)
            }
        }
        .shadow(color: .black.opacity(0.24), radius: 14, y: 8)
        .frame(width: OnboardingFlowView.stageSize.width)
        .offset(y: 446)
    }
}

// MARK: - Access

/// The list in System Settings, and what to do in it.
struct AccessDemo: View {
    let playing: Bool
    let moment: Double?
    let granted: Bool
    var overrideList = PermissionManager.usesOverrideList

    var body: some View {
        DemoLoop(duration: 6, playing: playing && !granted, moment: granted ? DemoLoop<EmptyView>.best : moment) { t in
            let on = granted ? 1 : DemoTime.shown(t, 1.6, 5)
            let away = granted ? 1 : 1 - DemoTime.ramp(t, 0.7, 1.4) + DemoTime.ramp(t, 2.4, 3.2)
            let pointer = DemoPointer(tip: CGPoint(x: 10 + 90 * away, y: 10 + 130 * away), pressed: DemoTime.shown(t, 1.4, 1.9)).opacity(granted ? 0 : 1)
            list(on: on, pointer: pointer)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Picture of the \(PermissionManager.accessibilityName()) list in System Settings with PopAllInOne in it", "示意图：系统设置的「\(PermissionManager.accessibilityName())」列表，其中有 PopAllInOne"))
    }

    private func list(on: CGFloat, pointer: some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PermissionManager.accessibilityName()).font(.system(size: 16, weight: .semibold)).padding(.bottom, 4)
            Text(overrideList
                ? L("Apps that override system and app protections can fully control your Mac and apps.", "覆盖系统和App保护的App可完全控制Mac和App。")
                : L("Allow the applications below to control your computer.", "允许下面的应用程序控制你的电脑。"))
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).foregroundStyle(.black.opacity(0.55)).padding(.bottom, 16)
            VStack(spacing: 0) {
                blankRow(on: true)
                Divider()
                blankRow(on: false)
                Divider()
                if overrideList {
                    appRow { Image(systemName: "info.circle").font(.system(size: 14)).foregroundStyle(.black.opacity(0.45)) }
                        .opacity(on).offset(y: 10 - 10 * on)
                    Divider()
                    HStack(spacing: 14) {
                        Image(systemName: "plus").frame(width: 20, height: 20).overlay { pointer }
                        Image(systemName: "minus").opacity(0.4)
                        Spacer()
                    }
                    .font(.system(size: 13, weight: .medium)).padding(.horizontal, 11).frame(height: 32)
                    .zIndex(1)
                } else {
                    appRow { toggle(on).overlay { pointer } }.zIndex(1)
                }
            }
            .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
        }
        .padding(24)
        .frame(width: 400)
        .foregroundStyle(.black.opacity(0.88))
        .demoPaper()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func appRow(@ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 12) {
            PopAppIcon()
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "PopAllInOne").font(.system(size: 14, weight: .medium))
                if overrideList {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                        Text(L("Control your entire Mac and all apps", "控制整台Mac和所有App")).foregroundStyle(.black.opacity(0.55))
                    }
                    .font(.system(size: 11))
                }
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(Color.accentColor.opacity(0.12))
    }

    private func blankRow(on: Bool) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous).fill(.black.opacity(0.09)).frame(width: 28, height: 28)
            Capsule().fill(.black.opacity(0.09)).frame(width: on ? 96 : 72, height: 9)
            Spacer()
            if overrideList {
                Image(systemName: "info.circle").font(.system(size: 14)).foregroundStyle(.black.opacity(0.2))
            } else {
                toggle(on ? 1 : 0).opacity(0.45)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
    }

    private func toggle(_ on: CGFloat) -> some View {
        Capsule().fill(.black.opacity(0.14))
            .overlay { Capsule().fill(Color(red: 0.2, green: 0.78, blue: 0.35)).opacity(on) }
            .frame(width: 38, height: 22)
            .overlay(alignment: .leading) { Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.2), radius: 1, y: 1).offset(x: 16 * on) }
    }
}

// MARK: - Menu bar

struct MenuBarDemo: View {
    let playing: Bool
    let moment: Double?

    var body: some View {
        DemoLoop(duration: 2.6, playing: playing, moment: moment) { t in
            let ring = DemoTime.ramp(t, 0.8, 2)
            HStack(spacing: 18) {
                Spacer()
                Image(nsImage: .popStatusIcon()).renderingMode(.template).foregroundStyle(.black)
                    .frame(width: 34, height: 26)
                    .background(.white, in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
                    .background {
                        RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous).stroke(.white, lineWidth: 2)
                            .scaleEffect(1 + 0.7 * ring).opacity(ring > 0 ? 1 - ring : 0)
                    }
                Image(systemName: "wifi").font(.system(size: 14, weight: .medium))
                Image(systemName: "battery.75percent").font(.system(size: 16))
                Text(Date.now, format: .dateTime.weekday().hour().minute()).font(.system(size: 14, weight: .medium)).monospacedDigit()
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.34))
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Picture of the menu bar with the PopAllInOne icon highlighted", "示意图：菜单栏里高亮的 PopAllInOne 图标"))
    }
}

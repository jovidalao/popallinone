import SwiftUI

/// The layered look: `.color`, or `.soft` (fills lifted toward white, outlines a step deeper,
/// white marks turned deep).
public enum KubaiIconVariant: String, CaseIterable, Sendable {
    case color, soft
}

extension Color {
    /// The layered set's reference blue, #5393FF.
    public static let kubaiBlue = Color(.sRGB, red: 83 / 255, green: 147 / 255, blue: 255 / 255)
}

/// A layered Kubai icon (the default style), drawn natively, that plays its motion.
///
///     KubaiIcon(.folder)                              // plays while the pointer is over it
///     KubaiIcon(.folder, isActive: dropTarget)        // runs in while true, back when false
///     KubaiIcon(.bell, trigger: unreadCount)          // plays in and back once per change
///     KubaiIcon(.bookmark, isOn: saved)               // tap icons: the saved state
///     KubaiIcon(.folderPlus, color: .green, variant: .soft, badge: .semantic)
///     KubaiIcon(.folder, progress: 0.5)               // a still, halfway into its motion
///
/// The motion runs the icon's own definition in JavaScriptCore, so it is the web's to the
/// frame; on watchOS, which has no JavaScriptCore, icons are drawn at rest. The icon is 24
/// points square unless `size` says otherwise; its drop shadow reaches a little outside.
public struct KubaiIcon: View {
    private enum Mode: Equatable {
        case hover
        case controlled(Bool)
        case trigger(AnyHashable)
        case still(Double)
    }

    private let icon: LayeredIcon?
    private let mode: Mode
    private let isOn: Bool?
    private let size: CGFloat?
    private let color: Color
    private let variant: KubaiIconVariant
    private let badge: KubaiBadgeColor
    private let label: String?

    @State private var box = Box()
    @State private var hovered = false
    @State private var tapped = false
    @State private var run = 0
    @State private var animating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var env

    /// An icon that plays while the pointer is over it (Mac, iPad with a pointer), or, given
    /// `isActive`, runs in while it is true and back when it turns false. `isOn` sets the
    /// state of an icon a tap toggles (the bookmarks); without it a tap toggles it.
    public init(_ name: KubaiIconName, isActive: Bool? = nil, isOn: Bool? = nil, size: CGFloat? = 24, color: Color = .kubaiBlue,
                variant: KubaiIconVariant = .color, badge: KubaiBadgeColor = .primary, label: String? = nil) {
        self.init(name, mode: isActive.map(Mode.controlled) ?? .hover, isOn: isOn, size: size, color: color, variant: variant, badge: badge, label: label)
    }

    /// An icon that plays its motion in and back once each time `trigger` changes.
    public init<T: Hashable>(_ name: KubaiIconName, trigger: T, isOn: Bool? = nil, size: CGFloat? = 24, color: Color = .kubaiBlue,
                             variant: KubaiIconVariant = .color, badge: KubaiBadgeColor = .primary, label: String? = nil) {
        self.init(name, mode: .trigger(AnyHashable(trigger)), isOn: isOn, size: size, color: color, variant: variant, badge: badge, label: label)
    }

    /// The icon held still `progress` of the way into its motion (0 at rest, 1 fully in).
    public init(_ name: KubaiIconName, progress: Double, isOn: Bool? = nil, size: CGFloat? = 24, color: Color = .kubaiBlue,
                variant: KubaiIconVariant = .color, badge: KubaiBadgeColor = .primary, label: String? = nil) {
        self.init(name, mode: .still(progress), isOn: isOn, size: size, color: color, variant: variant, badge: badge, label: label)
    }

    private init(_ name: KubaiIconName, mode: Mode, isOn: Bool?, size: CGFloat?, color: Color, variant: KubaiIconVariant, badge: KubaiBadgeColor, label: String?) {
        icon = LayeredCatalog.icon(name.rawValue)
        self.mode = mode; self.isOn = isOn; self.size = size
        self.color = color; self.variant = variant; self.badge = badge; self.label = label
    }

    /// The drawing's box in icon units: the 31-unit canvas and room round it for the shadow.
    static let box = CGRect(x: -2.5, y: -5.5, width: 36, height: 36)
    private static func now() -> Double { Date().timeIntervalSinceReferenceDate * 1000 }

    /// Holds the drawn icon across redraws; made again when the icon or its colours change.
    @MainActor final class Box {
        var key: String?
        var instance: LayeredInstance?
        deinit {
            let i = instance
            Task { @MainActor in i?.release() }
        }
    }

    private var active: Bool {
        switch mode {
        case .hover: return hovered
        case .controlled(let on): return on
        case .trigger, .still: return false
        }
    }
    private var on: Bool { isOn ?? tapped }

    private func colors() -> LayeredColors {
        let c = color.resolve(in: env)
        let rgb = [Double(c.red), Double(c.green), Double(c.blue)].map { min(255, max(0, $0 * 255)) }
        var ink: LayeredColors.RGB?
        switch badge {
        case .primary: ink = nil
        case .semantic: ink = icon?.tone.map(LayeredColors.rgb)
        case .custom(let b):
            let r = b.resolve(in: env)
            ink = [Double(r.red), Double(r.green), Double(r.blue)].map { min(255, max(0, $0 * 255)) }
        }
        return LayeredColors(accent: rgb, soft: variant == .soft, badge: ink)
    }

    /// The drawn icon, made on first use or when the icon or its colours change.
    private func instance() -> LayeredInstance? {
        guard let icon else { return nil }
        let colors = colors()
        let key = "\(icon.name)|\(colors.c)|\(colors.e)|\(colors.deep)|\(String(describing: colors.badge))"
        if box.key != key || box.instance == nil {
            box.instance?.release()
            let i = LayeredInstance(icon: icon, colors: colors, active: on)
            // Made again (new colours) while active: start where it was.
            if active { i.hover(true, at: 0, reduceMotion: true) }
            box.key = key
            box.instance = i
        }
        return box.instance
    }

    public var body: some View {
        let inst = instance()
        if case .still(let q) = mode { inst?.still(q) }
        let canvas = TimelineView(.animation(paused: !animating)) { tl in
            Canvas { ctx, size in
                MainActor.assumeIsolated {
                    guard let inst else { return }
                    inst.frame(tl.date.timeIntervalSinceReferenceDate * 1000)
                    inst.renderer.draw(in: ctx, box: Self.box, size: size)
                }
            }
        }
        return Group {
            if let size {
                Color.clear.frame(width: size, height: size)
                    .overlay(canvas.frame(width: size * 36 / 31, height: size * 36 / 31).allowsHitTesting(false))
            } else {
                // Fills the frame as a sized icon would; the shadow reaches outside it.
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay(GeometryReader { g in
                        let side = min(g.size.width, g.size.height) * 36 / 31
                        canvas.frame(width: side, height: side).position(x: g.size.width / 2, y: g.size.height / 2)
                    }.allowsHitTesting(false))
            }
        }
        .contentShape(Rectangle())
        .modifier(IconAccessibility(label: label))
        .modifier(PointerHover { h in if case .hover = mode { hovered = h } })
        .modifier(TapToggle(enabled: icon?.tap == true && isOn == nil) { tapped.toggle() })
        .onChange(of: active) { _, on in
            box.instance?.hover(on, at: Self.now(), reduceMotion: reduceMotion)
            run += 1
        }
        .onChange(of: on) { _, value in
            box.instance?.setActive(value, at: Self.now(), reduceMotion: reduceMotion)
            run += 1
        }
        .onChange(of: mode) { old, new in
            guard case .trigger = new, old != new else { return }
            box.instance?.hover(true, at: Self.now(), reduceMotion: reduceMotion)
            run += 1
            // Hold as a touch tap does on the web (the motion in, then 240ms), then go back.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                box.instance?.hover(false, at: Self.now(), reduceMotion: reduceMotion)
                run += 1
            }
        }
        // Keeps the timeline running while the motion does.
        .task(id: run) {
            guard run > 0 else { return }
            animating = true
            while !Task.isCancelled, box.instance?.running == true {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(34))
                animating = false
            }
        }
    }
}

/// A tap that toggles an icon's state, attached only where it is used, so an icon inside a
/// Button leaves the button's taps alone.
private struct TapToggle: ViewModifier {
    let enabled: Bool
    let action: () -> Void
    func body(content: Content) -> some View {
        if enabled { content.onTapGesture(perform: action) } else { content }
    }
}

extension KubaiIconName {
    /// The icon's category on icons.kubai.design.
    public var category: String { LayeredCatalog.icon(rawValue)?.category ?? "" }
    /// English search words.
    public var tags: [String] { LayeredCatalog.icon(rawValue)?.tags ?? [] }
}

#Preview("Layered: hover or tap") {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 20) {
            ForEach(KubaiIconName.allCases.prefix(300), id: \.self) { name in
                KubaiIcon(name, size: 36)
            }
        }.padding()
    }
}

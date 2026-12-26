import SwiftUI

/// The colour of a badge drawn in an icon's main colour (the plus on `folderPlus`).
public enum KubaiBadgeColor: Sendable, Equatable {
    /// The icon's colour.
    case primary
    /// The badge's own meaning: green for plus and check, red for minus and x, violet for sparkle.
    case semantic
    case custom(Color)
}

/// A two-tone Kubai icon, drawn natively, that plays its motion.
///
///     KubaiDuotoneIcon(.bell)                          // plays while the pointer is over it
///     KubaiDuotoneIcon(.bell, isActive: selected)      // runs in while true, back when false
///     KubaiDuotoneIcon(.bell, trigger: unreadCount)    // plays in and back once per change
///     KubaiDuotoneIcon(.bell, progress: 0.5)           // a still, halfway into the motion
///
/// The icon is 24 points square unless `size` says otherwise; pass `size: nil` to fill the
/// frame you give it. The light tone is derived from `color` as on the web (40% over white).
/// It follows the system's Reduce Motion setting by jumping straight to each pose.
public struct KubaiDuotoneIcon: View {
    private enum Mode: Equatable {
        case hover
        case controlled(Bool)
        case trigger(AnyHashable)
        case still(Double)
    }

    private let icon: DuoIcon?
    private let mode: Mode
    private let size: CGFloat?
    private let color: Color
    private let light: Color?
    private let badge: KubaiBadgeColor
    private let label: String?

    @State private var motion: DuoMotion?
    @State private var hovered = false
    @State private var run = 0
    @State private var animating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.self) private var env

    /// An icon that plays while the pointer is over it (Mac, iPad with a pointer), or, given
    /// `isActive`, runs in while it is true and back when it turns false.
    public init(_ name: KubaiDuotoneName, isActive: Bool? = nil, size: CGFloat? = 24, color: Color = .kubaiPrimary,
                light: Color? = nil, badge: KubaiBadgeColor = .primary, label: String? = nil) {
        self.init(name, mode: isActive.map(Mode.controlled) ?? .hover, size: size, color: color, light: light, badge: badge, label: label)
    }

    /// An icon that plays its motion in and back once each time `trigger` changes.
    public init<T: Hashable>(_ name: KubaiDuotoneName, trigger: T, size: CGFloat? = 24, color: Color = .kubaiPrimary,
                             light: Color? = nil, badge: KubaiBadgeColor = .primary, label: String? = nil) {
        self.init(name, mode: .trigger(AnyHashable(trigger)), size: size, color: color, light: light, badge: badge, label: label)
    }

    /// The icon held still `progress` of the way into its motion (0 at rest, 1 fully in).
    public init(_ name: KubaiDuotoneName, progress: Double, size: CGFloat? = 24, color: Color = .kubaiPrimary,
                light: Color? = nil, badge: KubaiBadgeColor = .primary, label: String? = nil) {
        self.init(name, mode: .still(progress), size: size, color: color, light: light, badge: badge, label: label)
    }

    private init(_ name: KubaiDuotoneName, mode: Mode, size: CGFloat?, color: Color, light: Color?, badge: KubaiBadgeColor, label: String?) {
        let icon = DuoCatalog.icon(name.rawValue)
        self.icon = icon; self.mode = mode; self.size = size
        self.color = color; self.light = light; self.badge = badge; self.label = label
        var m = icon.map(DuoMotion.init)
        if case .controlled(true) = mode, let icon { m?.set(true, icon: icon, at: 0, instant: true) }
        _motion = State(initialValue: m)
    }

    private static func now() -> Double { Date().timeIntervalSinceReferenceDate * 1000 }

    private var active: Bool {
        switch mode {
        case .hover: return hovered
        case .controlled(let on): return on
        case .trigger, .still: return false
        }
    }

    private var badgeColor: Color? {
        switch badge {
        case .primary: return nil
        case .semantic: return icon?.tone.flatMap(Color.init(hex:))
        case .custom(let c): return c
        }
    }

    public var body: some View {
        let palette = DuoPalette.derived(from: color, light: light, badge: badgeColor, in: env)
        TimelineView(.animation(paused: !animating)) { tl in
            Canvas { ctx, size in
                guard let icon, let motion else { return }
                DuoRenderer.draw(icon, poses: poses(icon, motion, at: tl.date), palette: palette, in: ctx, size: size)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(width: size, height: size)
        .modifier(IconAccessibility(label: label))
        .modifier(PointerHover { h in if case .hover = mode { hovered = h } })
        .onChange(of: active) { _, on in set(on) }
        .onChange(of: mode) { old, new in
            guard case .trigger = new, old != new, let icon else { return }
            set(true)
            // Hold for the length of the motion in, then go back.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(Int(icon.duration)))
                set(false)
            }
        }
        // Keeps the timeline running for as long as the latest motion lasts, and no longer.
        .task(id: run) {
            guard let icon, let motion, run > 0 else { return }
            animating = true
            let left = motion.remaining(icon, at: Self.now())
            try? await Task.sleep(for: .milliseconds(Int(left) + 34))
            if !Task.isCancelled { animating = false }
        }
    }

    private func poses(_ icon: DuoIcon, _ motion: DuoMotion, at date: Date) -> [String: DuoPose] {
        if case .still(let q) = mode {
            var m = DuoMotion(icon)
            m.set(true, icon: icon, at: 0)
            return m.poses(icon, at: min(1, max(0, q)) * icon.duration)
        }
        return motion.poses(icon, at: date.timeIntervalSinceReferenceDate * 1000)
    }

    private func set(_ on: Bool) {
        guard let icon, var m = motion else { return }
        m.set(on, icon: icon, at: Self.now(), instant: reduceMotion)
        motion = m
        run += 1
    }
}

/// The pointer entering and leaving, where there is a pointer to track.
struct PointerHover: ViewModifier {
    let action: (Bool) -> Void
    func body(content: Content) -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        content.onHover(perform: action)
        #else
        content
        #endif
    }
}

/// Decorative without a label, as `Image(decorative:)`; an image with one.
struct IconAccessibility: ViewModifier {
    let label: String?
    func body(content: Content) -> some View {
        if let label {
            content.accessibilityElement().accessibilityLabel(Text(label)).accessibilityAddTraits(.isImage)
        } else {
            content.accessibilityHidden(true)
        }
    }
}

extension Color {
    /// A colour from "#RRGGBB".
    init?(hex: String) {
        let s = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

extension KubaiDuotoneName {
    /// The icon's category on icons.kubai.design (files, weather, …).
    public var category: String { DuoCatalog.icon(rawValue)?.category ?? "" }
    /// English search words.
    public var tags: [String] { DuoCatalog.icon(rawValue)?.tags ?? [] }
}

#Preview("Hover, tap or wait") {
    struct Grid: View {
        @State private var tapped: Set<KubaiDuotoneName> = []
        @State private var tick = 0
        var body: some View {
            ScrollView {
                HStack(spacing: 24) {
                    KubaiDuotoneIcon(.bell, trigger: tick, size: 40)
                    Button("Ring") { tick += 1 }
                }.padding()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56))], spacing: 16) {
                    ForEach(KubaiDuotoneName.allCases, id: \.self) { name in
                        KubaiDuotoneIcon(name, isActive: tapped.contains(name) ? true : nil, size: 32, badge: .semantic)
                            .onTapGesture { if tapped.contains(name) { tapped.remove(name) } else { tapped.insert(name) } }
                    }
                }.padding()
            }
        }
    }
    return Grid()
}

import SwiftUI
import AppKit

// MARK: - Unified Design Tokens (Benchmark: PopClip + Snapzy + Bob + Magpie + Mole + Claude/ChatGPT)

public enum PopRadius {
    public static let xs: CGFloat = 6
    public static let sm: CGFloat = 8
    public static let md: CGFloat = 10
    public static let lg: CGFloat = 14
    public static let xl: CGFloat = 16
}

public enum PopSpacing {
    public static let xxs: CGFloat = 4
    public static let xs: CGFloat = 8
    public static let sm: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 20
    public static let xl: CGFloat = 24
}

/// Named motion tokens bound to specific interaction frequencies: what is seen most often is the shortest.
public enum PopMotion {
    /// A window or page coming up. Most of it is there after a third of the time.
    static let appearDuration = 0.2
    /// A window closing: nobody waits for it, so it is only as long as it takes to see where it went.
    static let leaveDuration = 0.12
    /// Immediate hover highlight / subtle pill fill (tens of times per day).
    public static let hoverFeedback = Animation.easeOut(duration: 0.12)
    /// Tactile button press acknowledgment when downstream result is asynchronous.
    public static let pressFeedback = Animation.easeOut(duration: 0.10)
    /// Occasional surface transitions (panel disclosure, tab content, toast).
    /// None with Reduce Motion: these move things.
    @MainActor public static var surfaceReveal: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .timingCurve(0.16, 1.0, 0.3, 1.0, duration: 0.18)
    }
    /// A whole page sliding past, in the welcome guide. No bounce: it carries text.
    static let pageTurn = Animation.smooth(duration: 0.55)
    /// Subtle exit for transient HUDs.
    public static let subtleExit = Animation.easeIn(duration: 0.13)
}

extension Color {
    /// The accent for text and icons. On dark surfaces the plain accent is too dim to read, so it is lightened there;
    /// fills (buttons, switches) keep `accentColor`.
    public static let popAccent = Color(nsColor: NSColor(name: nil) { appearance in
        let accent = NSColor.controlAccentColor
        guard appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else { return accent }
        return accent.usingColorSpace(.sRGB)?.blended(withFraction: 0.38, of: .white) ?? accent
    })
}

extension ShapeStyle where Self == Color {
    public static var popAccent: Color { Color.popAccent }
}

public struct PopPalette {
    public let colorScheme: ColorScheme

    public var windowCanvas: Color {
        colorScheme == .dark
            ? Color(red: 0.082, green: 0.086, blue: 0.098)   // #151619 deep neutral charcoal
            : Color(red: 0.953, green: 0.957, blue: 0.969)   // #F3F4F7 calm off-white
    }

    public var sidebarSurface: Color {
        colorScheme == .dark
            ? Color(red: 0.068, green: 0.071, blue: 0.082)   // #111215 stepped darker rail
            : Color(red: 0.925, green: 0.931, blue: 0.949)   // #ECEEF2 clearly separated rail
    }

    public var cardSurface: Color {
        colorScheme == .dark
            ? Color(red: 0.114, green: 0.118, blue: 0.137)   // #1D1E23 luminance-stepped card
            : Color.white
    }

    public var elevatedSurface: Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.151, blue: 0.175)   // #25262D interactive control fill
            : Color(red: 0.965, green: 0.969, blue: 0.978)
    }

    public var hairlineBorder: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.08)
    }

    public var subtleDivider: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.065)
            : Color.black.opacity(0.065)
    }

    public var primaryText: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.92)
            : Color.black.opacity(0.88)
    }

    public var secondaryText: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.56)
            : Color.black.opacity(0.54)
    }

    public var mutedText: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.38)
            : Color.black.opacity(0.38)
    }

    public var codeBlockBackground: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.36)
            : Color.black.opacity(0.045)
    }
}

// MARK: - Hover Highlight (the usual "pointer is on this control" fill)

/// Faint fill over a control while the pointer is on it; disabled controls stay flat.
public struct PopHoverHighlight<S: Shape>: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    let shape: S
    @State private var isHovered = false

    public func body(content: Content) -> some View {
        content
            .overlay(shape.fill(Color.primary.opacity(isHovered && isEnabled ? 0.10 : 0)).allowsHitTesting(false))
            .animation(PopMotion.hoverFeedback, value: isHovered)
            .onHover { isHovered = $0 }
    }
}

extension View {
    public func popHoverHighlight() -> some View {
        popHoverHighlight(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
    }

    public func popHoverHighlight<S: Shape>(_ shape: S) -> some View {
        modifier(PopHoverHighlight(shape: shape))
    }
}

// MARK: - Tactile Press ButtonStyle (Respects Reduce Motion)

/// Press feedback plus the hover highlight. Pass the shape the button visibly has (circle, capsule…);
/// `hoverShape: nil` for buttons that paint their own hover state.
public struct PopTactileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public var pressedScale: CGFloat
    public var hoverShape: AnyShape?

    public init(pressedScale: CGFloat = 0.96, hoverShape: AnyShape? = AnyShape(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))) {
        self.pressedScale = pressedScale
        self.hoverShape = hoverShape
    }

    public func makeBody(configuration: Configuration) -> some View {
        Group {
            if let hoverShape {
                // Without a content shape only the drawn pixels answer, not the empty margin around an icon.
                configuration.label.contentShape(hoverShape).popHoverHighlight(hoverShape)
            } else {
                configuration.label
            }
        }
        .scaleEffect((configuration.isPressed && !reduceMotion) ? pressedScale : 1.0)
        .opacity(configuration.isPressed ? 0.84 : 1.0)
        .animation(reduceMotion ? nil : PopMotion.pressFeedback, value: configuration.isPressed)
    }
}

// MARK: - App Button Styles (replace system .bordered / .borderedProminent / .link / .plain)

/// Main action of a group: accent fill, white label; lightens on hover, darkens on press.
public struct PopPrimaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PopFilledButton(configuration: configuration, prominent: true)
    }
}

/// Everyday action: soft neutral fill with a hairline edge; the fill deepens on hover.
/// `Button(role: .destructive)` turns the label red.
public struct PopSecondaryButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        PopFilledButton(configuration: configuration, prominent: false)
    }
}

/// Shared body of the two filled styles; sizes follow `.controlSize`.
private struct PopFilledButton: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @State private var isHovered = false

    var body: some View {
        let (fontSize, hPad, vPad): (CGFloat, CGFloat, CGFloat) = switch controlSize {
        case .mini: (11, 7, 2.5)
        case .small: (12, 9, 4)
        case .large, .extraLarge: (14, 16, 7)
        default: (13, 12, 5.5)
        }
        let shape = RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
        let destructive = configuration.role == .destructive
        let active = isEnabled && isHovered
        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(prominent ? Color.white : (destructive ? Color.red : Color.primary))
            .padding(.horizontal, hPad)
            .padding(.vertical, vPad)
            .background {
                if prominent {
                    shape.fill(destructive ? Color.red : Color.accentColor)
                        .overlay(shape.fill(configuration.isPressed ? Color.black.opacity(0.14) : Color.white.opacity(active ? 0.12 : 0)))
                } else {
                    shape.fill(Color.primary.opacity(configuration.isPressed ? 0.15 : (active ? 0.10 : 0.055)))
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(PopMotion.hoverFeedback, value: active)
            .onHover { isHovered = $0 }
    }
}

/// Bare text or icon button (links, trash icons, "修改"…): the hover highlight is drawn a few points
/// outside the label, so swapping it in never moves the layout.
public struct PopInlineButtonStyle: ButtonStyle {
    public var tint: Color?
    public var hInset: CGFloat
    public var vInset: CGFloat

    public init(tint: Color? = nil, hInset: CGFloat = 6, vInset: CGFloat = 3) {
        self.tint = tint
        self.hInset = hInset
        self.vInset = vInset
    }

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
        Group {
            if let tint {
                configuration.label.foregroundStyle(tint)
            } else {
                configuration.label
            }
        }
        .padding(.horizontal, hInset)
        .padding(.vertical, vInset)
        .contentShape(shape)
        .popHoverHighlight(shape)
        .padding(.horizontal, -hInset)
        .padding(.vertical, -vInset)
        .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - App Toggle Styles (Apple HIG + Modern macOS Switch & Checkbox Split)

/// Compact pill switch for single-setting rows (trailing edge, matching macOS System Settings & Raycast/Linear).
/// Crisp circular thumb with subtle tactile press stretch and high-contrast accent fill when ON.
public struct PopSwitchToggleStyle: ToggleStyle {
    public var showsLabel: Bool

    public init(showsLabel: Bool = false) {
        self.showsLabel = showsLabel
    }

    public func makeBody(configuration: Configuration) -> some View {
        PopSwitchControl(configuration: configuration, showsLabel: showsLabel)
    }
}

private struct PopSwitchControl: View {
    let configuration: ToggleStyleConfiguration
    let showsLabel: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        Button {
            if reduceMotion {
                configuration.isOn.toggle()
            } else {
                withAnimation(.spring(response: 0.20, dampingFraction: 0.82)) {
                    configuration.isOn.toggle()
                }
            }
        } label: {
            if showsLabel {
                configuration.label
            }
        }
        .buttonStyle(PopSwitchButtonStyle(
            isOn: configuration.isOn,
            showsLabel: showsLabel,
            isHovered: isHovered,
            scheme: scheme,
            controlSize: controlSize,
            isEnabled: isEnabled,
            reduceMotion: reduceMotion,
            increasedContrast: contrast == .increased
        ))
        .onHover { isHovered = $0 }
        .accessibilityValue(configuration.isOn ? L("On", "已开启") : L("Off", "已关闭"))
    }
}

private struct PopSwitchButtonStyle: ButtonStyle {
    let isOn: Bool
    let showsLabel: Bool
    let isHovered: Bool
    let scheme: ColorScheme
    let controlSize: ControlSize
    let isEnabled: Bool
    let reduceMotion: Bool
    let increasedContrast: Bool

    private var metrics: (width: CGFloat, height: CGFloat, inset: CGFloat, stretch: CGFloat) {
        switch controlSize {
        case .mini: return (28, 16, 2.0, 2.0)
        case .large, .extraLarge: return (40, 22, 2.0, 3.0)
        default: return (34, 19, 2.0, 2.5)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let m = metrics
        let thumbDiameter = m.height - m.inset * 2
        let activeStretch: CGFloat = (configuration.isPressed && isEnabled && !reduceMotion) ? m.stretch : 0
        let thumbWidth = thumbDiameter + activeStretch
        let hovering = isHovered && isEnabled

        let offTrackFill: Color = {
            if scheme == .dark {
                return Color.white.opacity(hovering ? 0.20 : 0.14)
            } else {
                return Color.black.opacity(hovering ? 0.18 : 0.13)
            }
        }()

        let trackBorder: Color = {
            if isOn {
                return Color.white.opacity(scheme == .dark ? 0.18 : 0.12)
            }
            if increasedContrast {
                return Color.primary.opacity(0.38)
            }
            return scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
        }()

        let pill = ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule(style: .continuous)
                .fill(isOn ? Color.accentColor : offTrackFill)
                .overlay(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(isOn && hovering ? 0.10 : 0))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(trackBorder, lineWidth: increasedContrast ? 1.0 : 0.6)
                )

            Capsule(style: .continuous)
                .fill(Color.white.opacity(isOn ? 1.0 : (scheme == .dark ? 0.92 : 1.0)))
                .frame(width: thumbWidth, height: thumbDiameter)
                .shadow(
                    color: Color.black.opacity(scheme == .dark ? 0.34 : 0.20),
                    radius: 1.4,
                    x: 0,
                    y: 0.7
                )
                .padding(m.inset)
        }
        .frame(width: m.width, height: m.height)
        .animation(reduceMotion ? nil : PopMotion.pressFeedback, value: configuration.isPressed)
        .animation(reduceMotion ? nil : PopMotion.hoverFeedback, value: hovering)

        Group {
            if showsLabel {
                HStack(spacing: 8) {
                    configuration.label
                        .font(.system(size: controlSize == .mini ? 12 : 13))
                        .foregroundStyle(Color.primary)
                    pill
                }
            } else {
                pill
            }
        }
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.42)
    }
}

/// Crisp macOS checkbox for dense lists, subordinate option grids, and inline form flags (Apple HIG).
public struct PopCheckboxToggleStyle: ToggleStyle {
    public var showsLabel: Bool

    public init(showsLabel: Bool = true) {
        self.showsLabel = showsLabel
    }

    public func makeBody(configuration: Configuration) -> some View {
        PopCheckboxControl(configuration: configuration, showsLabel: showsLabel)
    }
}

private struct PopCheckboxControl: View {
    let configuration: ToggleStyleConfiguration
    let showsLabel: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        let boxSize: CGFloat = controlSize == .mini ? 14.5 : 16
        let corner: CGFloat = controlSize == .mini ? 3.8 : 4.3
        let checkFontSize: CGFloat = controlSize == .mini ? 8.5 : 9.5
        let hovering = isHovered && isEnabled
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)

        let box = ZStack {
            if configuration.isOn {
                shape
                    .fill(Color.accentColor)
                    .overlay(shape.fill(Color.white.opacity(hovering ? 0.12 : 0)))
                Image(systemName: "checkmark")
                    .font(.system(size: checkFontSize, weight: .bold))
                    .foregroundStyle(Color.white)
            } else {
                shape
                    .fill(scheme == .dark ? Color.white.opacity(hovering ? 0.10 : 0.05) : Color.white)
                    .overlay(
                        shape.strokeBorder(
                            scheme == .dark
                                ? Color.white.opacity(contrast == .increased ? 0.45 : (hovering ? 0.36 : 0.24))
                                : Color.black.opacity(contrast == .increased ? 0.45 : (hovering ? 0.34 : 0.22)),
                            lineWidth: contrast == .increased ? 1.2 : 1.0
                        )
                    )
            }
        }
        .frame(width: boxSize, height: boxSize)
        .animation(reduceMotion ? nil : PopMotion.hoverFeedback, value: hovering)

        Button {
            if reduceMotion {
                configuration.isOn.toggle()
            } else {
                withAnimation(PopMotion.hoverFeedback) {
                    configuration.isOn.toggle()
                }
            }
        } label: {
            if showsLabel {
                HStack(spacing: 6) {
                    box
                    configuration.label
                        .font(.system(size: 12))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            } else {
                box
            }
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.42)
        .onHover { isHovered = $0 }
        .accessibilityValue(configuration.isOn ? L("Checked", "已勾选") : L("Unchecked", "未勾选"))
    }
}

// MARK: - Magpie / Mole-Inspired Clean Settings Surface Components

public struct PopSectionHeader: View {
    @Environment(\.colorScheme) private var scheme
    public let title: String
    public let subtitle: String?

    public init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.mutedText)
            }
        }
        .padding(.horizontal, 4)
    }
}

public struct PopSettingsGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    public let title: String?
    public let subtitle: String?
    @ViewBuilder public let content: () -> Content

    public init(_ title: String? = nil, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                PopSectionHeader(title, subtitle: subtitle)
            }
            VStack(spacing: 0) {
                content()
            }
            .background(
                RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous)
                    .fill(palette.cardSurface)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.0 : 0.05), radius: 6, x: 0, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous)
                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.75)
            )
        }
    }
}

public struct PopSettingsRow<Control: View>: View {
    @Environment(\.colorScheme) private var scheme
    public let title: String
    public let subtitle: String?
    public let icon: String?
    public let showDivider: Bool
    @ViewBuilder public let control: () -> Control

    public init(
        _ title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        showDivider: Bool = true,
        @ViewBuilder control: @escaping () -> Control
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.showDivider = showDivider
        self.control = control
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 22, alignment: .center)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.primaryText)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 16)

                control()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if showDivider {
                Rectangle()
                    .fill(palette.subtleDivider)
                    .frame(height: 0.6)
                    .padding(.leading, icon != nil ? 52 : 16)
            }
        }
    }
}

public struct PopStatusPill: View {
    public enum Tone {
        case success
        case warning
        case accent
        case neutral

        var color: Color {
            switch self {
            case .success: return Color(red: 0.18, green: 0.74, blue: 0.44)
            case .warning: return Color(red: 0.92, green: 0.60, blue: 0.16)
            case .accent: return Color.popAccent
            case .neutral: return Color.secondary
            }
        }
    }

    public let text: String
    public let tone: Tone
    public let showDot: Bool

    public init(_ text: String, tone: Tone = .neutral, showDot: Bool = false) {
        self.text = text
        self.tone = tone
        self.showDot = showDot
    }

    public var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(tone.color)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
        }
        .foregroundStyle(tone == .neutral ? Color.secondary : tone.color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(tone.color.opacity(tone == .neutral ? 0.12 : 0.15))
        )
    }
}

/// The ✕ of every floating panel: top right, one size, one round ground.
struct PopCloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PopIconView("x", size: 13, color: Color.primary.opacity(0.6))
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Circle())))
        .accessibilityLabel(label)
    }
}

/// Words marked the way the app is used: selected with the mouse, or drawn over with Screen Brush.
/// The mark sweeps in once. Keep it to one phrase per screen.
struct PopMarkedText: View {
    enum Mark { case selection, brush }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let text: String
    let mark: Mark
    /// For text that is there before its page is: drawn when this turns true.
    let isDrawn: Bool
    @State private var progress: CGFloat = 0

    /// Screen Brush's highlighter.
    static let highlighter = Color(red: 1, green: 0.902, blue: 0)

    init(_ text: String, mark: Mark, isDrawn: Bool = true) {
        self.isDrawn = isDrawn
        self.text = text
        self.mark = mark
    }

    var body: some View {
        Text(text)
            .padding(.horizontal, 5)
            .background { ground }
            .padding(.horizontal, -5)
            .onAppear { if isDrawn { draw(after: 0.12) } }
            .onChange(of: isDrawn) {
                if isDrawn { draw(after: 0.3) }
                else { withAnimation(.linear(duration: 0.01).delay(0.4)) { progress = 0 } } // once it is out of sight
            }
    }

    private func draw(after delay: Double) {
        withAnimation(reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.55).delay(delay)) { progress = 1 }
    }

    @ViewBuilder private var ground: some View {
        switch mark {
        case .selection:
            Rectangle().fill(Color.accentColor.opacity(scheme == .dark ? 0.38 : 0.2))
                .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor).frame(width: 2.5) }
                .overlay(alignment: .trailing) { Rectangle().fill(Color.accentColor).frame(width: 2.5) }
                .scaleEffect(x: progress, anchor: .leading)
        case .brush:
            GeometryReader { geo in
                let h = geo.size.height * 0.74
                Path { p in
                    p.move(to: CGPoint(x: h / 2 - 3, y: geo.size.height * 0.56))
                    p.addQuadCurve(to: CGPoint(x: geo.size.width - h / 2 + 3, y: geo.size.height * 0.5),
                                   control: CGPoint(x: geo.size.width * 0.45, y: geo.size.height * 0.44))
                }
                .trim(from: 0, to: progress)
                .stroke(Self.highlighter.opacity(scheme == .dark ? 0.42 : 0.72), style: StrokeStyle(lineWidth: h, lineCap: .round))
            }
        }
    }
}

public struct PopKeycapBadge: View {
    @Environment(\.colorScheme) private var scheme
    public let keys: String

    public init(_ keys: String) {
        self.keys = keys
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        Text(keys)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                    .fill(palette.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                    .strokeBorder(palette.hairlineBorder, lineWidth: 0.8)
            )
    }
}

public struct PopPageHeader: View {
    @Environment(\.colorScheme) private var scheme
    public let title: String
    public let subtitle: String

    public init(title: String, subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(palette.primaryText)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
        }
        .padding(.bottom, 4)
    }
}

// MARK: - Lightweight Native Markdown Block Renderer (ChatGPT / Claude macOS Craft)

/// Equatable so finished turns skip their body while the latest reply streams (use `.equatable()`).
public struct MarkdownBlockView: View, Equatable {
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text && lhs.foregroundColor == rhs.foregroundColor
    }

    @Environment(\.colorScheme) private var scheme
    public let text: String
    public let foregroundColor: Color

    public init(text: String, foregroundColor: Color) {
        self.text = text
        self.foregroundColor = foregroundColor
    }

    private enum Block: Identifiable {
        case prose(id: Int, content: String)
        case code(id: Int, language: String, content: String)
        case divider(id: Int)

        var id: Int {
            switch self {
            case .prose(let id, _), .code(let id, _, _), .divider(let id): return id
            }
        }
    }

    public var body: some View {
        let blocks = parseBlocks(text)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                switch block {
                case .divider:
                    Divider().opacity(0.35).padding(.vertical, 2)
                case .prose(_, let content):
                    proseView(content)
                case .code(_, let lang, let code):
                    MarkdownCodeCard(language: lang, code: code)
                }
            }
        }
    }

    @ViewBuilder
    private func proseView(_ raw: String) -> some View {
        let lines = raw.components(separatedBy: .newlines)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty {
                    Spacer().frame(height: 2)
                } else if trimmed.hasPrefix("### ") {
                    inlineMarkdown(String(trimmed.dropFirst(4)))
                        .font(.system(size: 14, weight: .bold))
                        .padding(.top, 3)
                } else if trimmed.hasPrefix("## ") {
                    inlineMarkdown(String(trimmed.dropFirst(3)))
                        .font(.system(size: 15, weight: .bold))
                        .padding(.top, 4)
                } else if trimmed.hasPrefix("# ") {
                    inlineMarkdown(String(trimmed.dropFirst(2)))
                        .font(.system(size: 17, weight: .bold))
                        .padding(.top, 4)
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    HStack(alignment: .top, spacing: 6) {
                        Text("•")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(foregroundColor.opacity(0.65))
                        inlineMarkdown(String(trimmed.dropFirst(2)))
                            .font(.system(size: 13))
                            .lineSpacing(3.5)
                    }
                } else {
                    inlineMarkdown(line)
                        .font(.system(size: 13))
                        .lineSpacing(3.5)
                }
            }
        }
        .foregroundStyle(foregroundColor)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func inlineMarkdown(_ raw: String) -> Text {
        if let hit = Self.inlineCache.object(forKey: raw as NSString) {
            return hit.value.map(Text.init) ?? Text(raw)
        }
        let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )
        Self.inlineCache.setObject(ParsedInline(attr), forKey: raw as NSString)
        return attr.map(Text.init) ?? Text(raw)
    }

    /// A streaming reply redraws ~30×/s and every finished line would be parsed again each time; lines repeat, so
    /// their parse is kept.
    private final class ParsedInline {
        let value: AttributedString?
        init(_ value: AttributedString?) { self.value = value }
    }
    nonisolated(unsafe) private static let inlineCache: NSCache<NSString, ParsedInline> = {
        let c = NSCache<NSString, ParsedInline>()
        c.countLimit = 2000
        return c
    }()

    private func parseBlocks(_ source: String) -> [Block] {
        let lines = source.components(separatedBy: .newlines)
        var blocks: [Block] = []
        var proseBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCode = false
        var codeLang = ""
        var nextID = 0

        func flushProse() {
            let joined = proseBuffer.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                blocks.append(.prose(id: nextID, content: joined))
                nextID += 1
            }
            proseBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    blocks.append(.code(id: nextID, language: codeLang, content: codeBuffer.joined(separator: "\n")))
                    nextID += 1
                    codeBuffer.removeAll()
                    codeLang = ""
                    inCode = false
                } else {
                    flushProse()
                    codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inCode = true
                }
            } else if inCode {
                codeBuffer.append(line)
            } else if trimmed == "---" || trimmed == "***" {
                flushProse()
                blocks.append(.divider(id: nextID))
                nextID += 1
            } else {
                proseBuffer.append(line)
            }
        }

        if inCode {
            blocks.append(.code(id: nextID, language: codeLang, content: codeBuffer.joined(separator: "\n")))
        } else {
            flushProse()
        }
        return blocks
    }
}

private struct MarkdownCodeCard: View {
    @Environment(\.colorScheme) private var scheme
    let language: String
    let code: String
    @State private var copied = false

    var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        PopIconView(copied ? "check" : "copy", size: 12, color: copied ? Color.green : palette.secondaryText)
                        Text(copied ? L("Copied", "已复制") : L("Copy Code", "复制代码"))
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(copied ? Color.green : palette.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                }
                .buttonStyle(PopTactileButtonStyle())
                .padding(.horizontal, -5)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(2.5)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.top, 9)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(palette.codeBlockBackground)
        .clipShape(RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                .strokeBorder(palette.hairlineBorder, lineWidth: 0.7)
        )
    }
}


// MARK: - Segmented Picker (Claude-style: muted track, raised card on the selected segment)

public struct PopSegmentedPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let title: (Value) -> String
    @Environment(\.colorScheme) private var scheme
    @Namespace private var thumb

    public init(selection: Binding<Value>, options: [Value], title: @escaping (Value) -> String) {
        self._selection = selection
        self.options = options
        self.title = title
    }

    public var body: some View {
        let palette = PopPalette(colorScheme: scheme)
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(PopMotion.surfaceReveal) { selection = option }
                } label: {
                    Text(title(option))
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
                                    .fill(scheme == .dark ? Color.white.opacity(0.12) : Color.white)
                                    .overlay(RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous).strokeBorder(palette.hairlineBorder, lineWidth: 0.5))
                                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.06), radius: 1, y: 0.5)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05))
        )
    }
}

// MARK: - Dropdown & Text Field (replace the system NSPopUpButton and bezeled field)

/// Soft-filled dropdown in the secondary-button family; the option list is the native menu with checkmarks.
public struct PopMenuPicker<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let title: (Value) -> String
    let width: CGFloat?

    public init(selection: Binding<Value>, options: [Value], width: CGFloat? = nil, title: @escaping (Value) -> String) {
        self._selection = selection
        self.options = options
        self.width = width
        self.title = title
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
        // `.button` + a ButtonStyle lets SwiftUI draw the label; the borderless style hands it to AppKit.
        Menu {
            Picker("", selection: $selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(options.contains(selection) ? title(selection) : L("None", "未选择"))
                    .font(.system(size: 13))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: width == nil ? nil : .infinity, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 26)
            .background(shape.fill(Color.primary.opacity(0.055)))
            .contentShape(shape)
        }
        .menuStyle(.button)
        .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(shape)))
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// Borderless filled field; an accent ring shows focus. Font comes from the call site.
public struct PopTextFieldStyle: TextFieldStyle {
    public init() {}
    public func _body(configuration: TextField<Self._Label>) -> some View {
        PopTextFieldChrome(field: configuration)
    }
}

extension TextFieldStyle where Self == PopTextFieldStyle {
    public static var pop: PopTextFieldStyle { PopTextFieldStyle() }
}

private struct PopTextFieldChrome<Field: View>: View {
    let field: Field
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous)
        field
            .textFieldStyle(.plain)
            .focused($focused)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(shape.fill(focused ? PopPalette(colorScheme: scheme).cardSurface : Color.primary.opacity(0.045)))
            .overlay(shape.strokeBorder(focused ? Color.accentColor.opacity(0.75) : Color.clear, lineWidth: 1.2))
            .animation(PopMotion.hoverFeedback, value: focused)
    }
}

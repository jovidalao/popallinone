import SwiftUI
import AppKit

// MARK: - AppKit NSVisualEffectView Bridge for Frosted & System Materials

public struct VisualEffectBackground: NSViewRepresentable {
    public let material: NSVisualEffectView.Material
    public let blendingMode: NSVisualEffectView.BlendingMode
    public let appearanceName: NSAppearance.Name?

    public init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        appearanceName: NSAppearance.Name? = nil
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.appearanceName = appearanceName
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.material = material
        view.blendingMode = blendingMode
        if let appearanceName {
            view.appearance = NSAppearance(named: appearanceName)
        }
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.state = .active
        nsView.material = material
        nsView.blendingMode = blendingMode
        if let appearanceName {
            nsView.appearance = NSAppearance(named: appearanceName)
        } else {
            nsView.appearance = nil
        }
    }
}

// MARK: - 5 Native Appearance Presets Modifier

public enum SurfaceShapeStyle {
    case capsule
    case roundedCard(CGFloat)

    var shape: RoundedRectangle {
        switch self {
        // Explicit circular corner radius avoids macOS 27 Capsule superellipse tangent overhang ticks
        case .capsule: RoundedRectangle(cornerRadius: 999, style: .circular)
        case .roundedCard(let radius): RoundedRectangle(cornerRadius: radius, style: .continuous)
        }
    }
}

// MARK: - Hover Aim (shared by every floating surface)

/// While the pointer is over a floating surface, a soft accent glow sits under it and lights the nearest rim,
/// so the window being pointed at reads as "aimed at". Never hit-tests. Reduce Motion: static full rim, no glow.
public struct PopHoverAimModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shape: RoundedRectangle
    @State private var point: CGPoint?
    private static let reach: CGFloat = 120

    public func body(content: Content) -> some View {
        content
            // Glow behind the content so text stays crisp; rim on top so opaque content (pinned images) can't hide it.
            .background {
                if let point, !reduceMotion {
                    spot(at: point, color: Color.accentColor.opacity(0.14))
                        .clipShape(shape)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay {
                if let point {
                    shape.strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1)
                        .mask {
                            if reduceMotion { Rectangle() } else { spot(at: point, color: .white) }
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    if point == nil {
                        withAnimation(reduceMotion ? nil : PopMotion.hoverFeedback) { point = location }
                    } else {
                        point = location  // follow the pointer 1:1, no lag
                    }
                case .ended:
                    withAnimation(reduceMotion ? nil : PopMotion.subtleExit) { point = nil }
                }
            }
    }

    private func spot(at point: CGPoint, color: Color) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)], center: .center, startRadius: 0, endRadius: Self.reach))
            .frame(width: Self.reach * 2, height: Self.reach * 2)
            .position(point)
    }
}

public struct PopSurfaceModifier: ViewModifier {
    public let preset: AppearancePreset
    public let shapeStyle: SurfaceShapeStyle

    public init(preset: AppearancePreset, shapeStyle: SurfaceShapeStyle) {
        self.preset = preset
        self.shapeStyle = shapeStyle
    }

    public func body(content: Content) -> some View {
        switch preset {
        case .system:
            styledContainer(
                content,
                background: AnyView(SystemGlassBackground()),
                borderColor: Color.primary.opacity(0.14),
                shadowOpacity: 0.18
            )

        case .dark:
            styledContainer(
                content,
                background: AnyView(Color(red: 0.10, green: 0.10, blue: 0.12).opacity(0.96)),
                borderColor: Color.white.opacity(0.14),
                shadowOpacity: 0.34
            )
            .environment(\.colorScheme, .dark)

        case .light:
            styledContainer(
                content,
                background: AnyView(Color(red: 0.985, green: 0.985, blue: 0.992).opacity(0.97)),
                borderColor: Color.black.opacity(0.11),
                shadowOpacity: 0.11
            )
            .environment(\.colorScheme, .light)
        }
    }

    private func styledContainer(_ content: Content, background: AnyView, borderColor: Color, shadowOpacity: Double) -> some View {
        let shape = shapeStyle.shape
        return content
            .background(background.clipShape(shape))
            .background(PopSurfaceShadow(shape: shape, opacity: shadowOpacity))
            .overlay(shape.inset(by: 0.5).stroke(borderColor, lineWidth: 1.0))
    }
}

extension AppearancePreset {
    /// The same look without glass, for a panel drawn inside one of our own windows: glass there shows the desktop behind the window.
    func solid(in scheme: ColorScheme) -> AppearancePreset { self == .system ? (scheme == .dark ? .dark : .light) : self }
}

/// `.menu` 材质浅色下偏灰，深色下会被背后的亮画面带成中灰、文字发虚。各叠一层底色，让两种外观都稳，仍透出背后的模糊。
private struct SystemGlassBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VisualEffectBackground(material: .menu, blendingMode: .behindWindow)
            .overlay(colorScheme == .light ? Color.white.opacity(0.62) : Color(red: 0.07, green: 0.075, blue: 0.095).opacity(0.62))
    }
}

/// 悬浮窗按 SwiftUI fittingSize 定尺寸，表面外只留约 10pt 透明边距，无边框窗口会把溢出边框的部分硬切。
/// radius 4 / y 1.5 在 0.34 不透明度下到 10pt 处 alpha ≤ 1/255；再大的阴影会被窗口边缘切成一块硬边矩形。
/// 只画形状外面的一圈：玻璃是半透明的，把 `.shadow` 加在整个面板上，每个字和图标也会各投一层灰影。
private struct PopSurfaceShadow: View {
    let shape: RoundedRectangle
    let opacity: Double

    var body: some View {
        shape.fill(.black)
            .shadow(color: .black.opacity(opacity), radius: 4, x: 0, y: 1.5)
            .overlay(shape.fill(.black).blendMode(.destinationOut))
            .compositingGroup()
            .allowsHitTesting(false)
    }
}

extension View {
    /// `hoverAim`: the pointer-following glow, only for the selection capsule.
    @ViewBuilder
    public func popNativeSurface(preset: AppearancePreset, shape: SurfaceShapeStyle, hoverAim: Bool = false) -> some View {
        // Every floating panel's surface: empty space between controls drags the window
        // (NSHostingView eats mouseDown, so isMovableByWindowBackground alone never drags).
        let draggable = background(WindowDragArea())
        if hoverAim {
            draggable.popHoverAim(shape.shape).modifier(PopSurfaceModifier(preset: preset, shapeStyle: shape))
        } else {
            draggable.modifier(PopSurfaceModifier(preset: preset, shapeStyle: shape))
        }
    }

    public func popHoverAim(_ shape: RoundedRectangle) -> some View {
        modifier(PopHoverAimModifier(shape: shape))
    }

    public func popForegroundColor(for preset: AppearancePreset) -> Color {
        switch preset {
        case .dark:
            return Color.white.opacity(0.95)
        case .light:
            return Color.black.opacity(0.88)
        case .system:
            return Color.primary
        }
    }
}

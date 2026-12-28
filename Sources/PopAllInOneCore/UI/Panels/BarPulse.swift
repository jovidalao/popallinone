import SwiftUI
import AppKit

/// What the action bar answers when one of its buttons is pressed: light runs over it from there, and a tick takes the
/// place of the icon once the action is done.
///
/// It knows no actions. Every button gets the light, also those of plugins and of the user's own prompts, and only an
/// action that reports its success gets the tick. The bar is closed by then: all of this happens in the picture that
/// `FadingPanel` leaves behind, so no action waits for it. Core Animation, because the main thread may be building the
/// next window.
@MainActor
public final class BarPulse: ObservableObject {
    /// The action opens something: just long enough to see which button it was.
    static let glance = 0.17
    /// The action will say how it went. One that takes longer reports elsewhere; the strip of a slow plugin comes up now.
    static let patience = 0.6
    /// With the tick on it.
    static let tickStay = 0.38

    nonisolated static let space = "actionBar"
    /// IDs of the two buttons that are no actions.
    static let more = "bar.more", count = "bar.count"

    /// The button that shows the tick instead of its icon.
    @Published private(set) var done: String?
    /// Where the buttons and their icons are in the bar.
    fileprivate(set) var buttons: [String: CGRect] = [:]
    fileprivate var icons: [String: CGRect] = [:]
    fileprivate(set) weak var view: NSView?
    fileprivate var radius: CGFloat = 0
    fileprivate var colour = NSColor.controlAccentColor.cgColor
    private var pressed: String?
    private let light = CALayer()

    public init() {}

    /// The button an action comes from. An action of a menu has none, so it counts for the button that opened the menu.
    func press(_ id: String) {
        if buttons[id] != nil { pressed = id }
    }

    /// `staysOpen`: the bar does not close after this button, so the light has to go again.
    func play(staysOpen: Bool = false) {
        guard let view, let pressed, let button = buttons[pressed] else { return }
        let bar = view.bounds
        light.removeFromSuperlayer()
        light.sublayers = nil
        light.frame = bar
        light.cornerRadius = radius
        light.cornerCurve = .continuous
        light.masksToBounds = true
        view.layer?.addSublayer(light)

        let tint = CALayer()
        tint.frame = button
        tint.cornerRadius = CapsuleActionBarView.buttonRadius
        tint.cornerCurve = .continuous
        tint.backgroundColor = colour.copy(alpha: 0.16)
        tint.opacity = staysOpen ? 0 : 1
        light.addSublayer(tint)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        tint.play("opacity", staysOpen ? [0, 1, 1, 0] : [0, 1], for: staysOpen ? 0.5 : 0.09)

        // From under the pointer; from the middle of the button for the keyboard and for menus.
        let pointer = view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        let start = button.contains(pointer) ? pointer : CGPoint(x: button.midX, y: button.midY)
        let reach = hypot(max(start.x, bar.width - start.x), max(start.y, bar.height - start.y)) * 1.25
        let wave = CAGradientLayer()
        wave.type = .radial
        wave.frame = CGRect(x: start.x - reach, y: start.y - reach, width: reach * 2, height: reach * 2)
        wave.startPoint = CGPoint(x: 0.5, y: 0.5)
        wave.endPoint = CGPoint(x: 1, y: 1)
        wave.colors = [0, 0, 0.55, 0].map { colour.copy(alpha: $0)! }
        wave.locations = [0, 0.52, 0.86, 1]
        wave.opacity = 0
        light.addSublayer(wave)
        let easing = CAMediaTimingFunction(controlPoints: 0.2, 0.7, 0.4, 1)
        wave.play("transform.scale", [0.08, 1], for: 0.4, easing)
        wave.play("opacity", [1, 0.9, 0], for: 0.4, easing)

        let rim = CALayer()
        rim.frame = bar
        rim.cornerRadius = radius
        rim.cornerCurve = .continuous
        rim.borderWidth = 1.2
        rim.borderColor = colour
        rim.opacity = 0
        light.addSublayer(rim)
        rim.play("opacity", [0, 0.75, 0], for: 0.4, after: 0.04)
    }

    /// The action has begun and will report: the bar can be seen a little longer.
    func wait() {
        (view?.window as? FadingPanel)?.keepPicture(for: Self.patience)
    }

    /// Shows the tick. False when the bar is gone and the success has to be told in another way.
    func tick() -> Bool {
        guard let pressed, let icon = icons[pressed], (view?.window as? FadingPanel)?.keepPicture(for: Self.tickStay) == true else { return false }
        done = pressed
        let x = icon.midX, y = icon.midY
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: x - 5.2, y: y + 0.4), CGPoint(x: x - 1.6, y: y + 4), CGPoint(x: x + 5.4, y: y - 4)])
        let tick = CAShapeLayer()
        tick.path = path
        tick.strokeColor = colour
        tick.fillColor = nil
        tick.lineWidth = 1.9
        tick.lineCap = .round
        tick.lineJoin = .round
        light.addSublayer(tick)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { tick.play("strokeEnd", [0, 1], for: 0.21, after: 0.04) }
        return true
    }
}

private extension CALayer {
    func play(_ key: String, _ values: [Double], for duration: Double, after delay: Double = 0, _ timing: CAMediaTimingFunction? = nil) {
        let animation = CAKeyframeAnimation(keyPath: key)
        animation.values = values
        animation.duration = duration
        animation.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.fillMode = .backwards
        animation.timingFunction = timing
        add(animation, forKey: key)
    }
}

/// Lies over the bar and gives the pulse a place to draw.
struct BarPulseLayer: NSViewRepresentable {
    let pulse: BarPulse
    let radius: CGFloat

    final class Surface: NSView {
        override var isFlipped: Bool { true } // SwiftUI counts from the top
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        pulse.view = view
        pulse.radius = radius
        pulse.colour = Color.popAccent.resolve(in: context.environment).cgColor
    }
}

extension View {
    /// Tells the pulse where this button is.
    func pulses(_ id: String, in pulse: BarPulse) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BarPulse.space)) } action: { pulse.buttons[id] = $0 }
            .onDisappear { pulse.buttons[id] = nil }
    }

    /// The icon of that button, whatever it is: a drawing, letters, a colour or the icon of an app.
    func makesRoomForTick(_ id: String, in pulse: BarPulse) -> some View {
        let isDone = pulse.done == id
        return onGeometryChange(for: CGRect.self) { $0.frame(in: .named(BarPulse.space)) } action: { pulse.icons[id] = $0 }
            .opacity(isDone ? 0 : 1).scaleEffect(isDone ? 0.5 : 1)
            .animation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.09), value: isDone)
    }
}

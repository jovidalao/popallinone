import CoreGraphics

/// Where the action bar sits relative to the selection: on which side, how far away, and how far off centre.
public struct BarPlacement: Codable, Equatable, Sendable {
    /// Clear space around the bar inside its window, room for the shadow.
    static let margin: CGFloat = 10
    public static let defaultGap: CGFloat = 18
    /// Free space the bar keeps to an app's own popup.
    static let clearance: CGFloat = 6
    private static let gapRange: ClosedRange<CGFloat> = 6...240
    private static let maxShift: CGFloat = 240

    public let isBelow: Bool
    /// Between the bar itself and the selection.
    public let gap: CGFloat
    /// The bar's centre relative to the selection's, positive to the right.
    public let shift: CGFloat

    public init(isBelow: Bool = false, gap: CGFloat = defaultGap, shift: CGFloat = 0) {
        self.isBelow = isBelow
        self.gap = min(max(gap, Self.gapRange.lowerBound), Self.gapRange.upperBound)
        self.shift = min(max(shift, -Self.maxShift), Self.maxShift)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(isBelow: try c.decode(Bool.self, forKey: .isBelow), gap: try c.decode(CGFloat.self, forKey: .gap), shift: try c.decode(CGFloat.self, forKey: .shift))
    }

    /// What the user meant by dragging the bar's window from `start` to `end`. The shift counts from where the bar was, not
    /// from the selection: the screen edge or late buttons may have put it off centre. Close to the usual spot means that spot.
    func dragged(from start: CGRect, to end: CGRect, anchor: CGRect) -> BarPlacement {
        let below = end.midY < anchor.midY
        let gap = Self.margin + (below ? anchor.minY - end.maxY : end.minY - anchor.maxY)
        let shift = self.shift + end.minX - start.minX
        return BarPlacement(isBelow: below, gap: abs(gap - Self.defaultGap) < 7 ? Self.defaultGap : gap, shift: abs(shift) < 12 ? 0 : shift)
    }

    /// The window frame for a bar of `size` (margin included). It takes the first of these that is on the screen and clear of
    /// `obstacles`: this placement, the other side of the selection, then beyond the obstacles on either side.
    /// With `isFixed`, this placement only has to be on the screen.
    func frame(size: CGSize, anchor: CGRect, visible: CGRect, avoiding obstacles: [CGRect] = [], isFixed: Bool = false) -> CGRect {
        let area = CGRect(x: visible.minX + 8, y: visible.minY + 8, width: visible.width - 16, height: visible.height - 14)
        func spot(_ p: BarPlacement) -> CGRect {
            let y = p.isBelow ? anchor.minY - p.gap - size.height + Self.margin : anchor.maxY + p.gap - Self.margin
            let x = anchor.midX + p.shift - size.width / 2
            return CGRect(x: max(area.minX, min(x, area.maxX - size.width)), y: y, width: size.width, height: size.height)
        }
        func beyond(below: Bool) -> BarPlacement {
            let edge = below
                ? anchor.minY - (obstacles.filter { $0.midY < anchor.midY }.map(\.minY).min() ?? anchor.minY)
                : (obstacles.filter { $0.midY >= anchor.midY }.map(\.maxY).max() ?? anchor.maxY) - anchor.maxY
            return BarPlacement(isBelow: below, gap: edge + Self.clearance + 2, shift: shift)
        }
        let spots = [self, BarPlacement(isBelow: !isBelow, shift: shift), beyond(below: isBelow), beyond(below: !isBelow)].map(spot)
        let onScreen = spots.indices.filter { spots[$0].minY >= area.minY && spots[$0].maxY <= area.maxY }
        let best = onScreen.first { isFixed && $0 == 0 || !Self.collides(spots[$0], with: obstacles) } ?? onScreen.first
        return best.map { spots[$0] } ?? spots[1].shifted(into: area)
    }

    static func collides(_ window: CGRect, with obstacles: [CGRect]) -> Bool {
        obstacles.contains { $0.intersects(reach(of: window)) }
    }

    /// The bar in its window, with the free space it wants around it.
    static func reach(of window: CGRect) -> CGRect {
        window.insetBy(dx: margin - clearance, dy: margin - clearance)
    }
}

/// The buttons an app shows inside its own window, and where they were looked for.
struct PopupControls: Sendable {
    var frames: [CGRect]
    var areas: [CGRect] = [.infinite]
}

/// What an app shows around the selection at one moment.
struct PopupLook: Sendable {
    /// Small windows in front of the document.
    var windows: [CGRect] = []
    /// Nil when the app was not asked, or does not say.
    var controls: PopupControls?
}

/// Tells an app's own popup from the page around it, by looking at the buttons near the selection more than once.
struct PopupWatch {
    /// The page's own buttons, as far as is known.
    private var known: PopupControls?
    private(set) var hasLooked = false
    private var silences = 0
    /// Asked twice, because a page can be asleep the first time. After that the app has nothing to say.
    var readsControls: Bool { silences < 2 }

    /// `before` is the page when the mouse was let go, too early for a popup.
    init(before: PopupControls? = nil) { known = before }

    /// A button that was not there before is a popup, a single one too, but only where somebody has looked before.
    /// The first look also takes a group of buttons under the bar for one, unless there are as many `across` the
    /// selection: then it is the page.
    mutating func obstacles(_ look: PopupLook, bar: CGRect, across: CGRect) -> [CGRect] {
        guard let controls = look.controls else { return look.windows }
        let here = controls.frames.filter { $0.intersects(bar) }
        var popup = here.filter { new in
            guard let known else { return false }
            return known.areas.contains { $0.intersects(new) } && !known.frames.contains { Self.isSame($0, new) }
        }
        if !hasLooked {
            if here.count > 1, controls.frames.filter({ $0.intersects(across) }).count < 2 { popup = here }
            (known, hasLooked) = (controls, true)
        }
        // A toolbar's own padding is not a button.
        return look.windows + popup.map { $0.insetBy(dx: -6, dy: -6) }
    }

    mutating func gotNoAnswer() { silences += 1 }

    /// A page can settle by a pixel or two without anything new on it.
    private static func isSame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 && abs(a.maxX - b.maxX) < 3 && abs(a.minY - b.minY) < 3 && abs(a.maxY - b.maxY) < 3
    }
}

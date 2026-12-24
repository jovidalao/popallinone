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
        let bar = window.insetBy(dx: margin - clearance, dy: margin - clearance)
        return obstacles.contains { $0.intersects(bar) }
    }
}

/// Tells an app's own popup from the page around it, by looking at the buttons near the selection more than once.
struct PopupWatch {
    /// The page's own buttons, from the first look. Without one the buttons say nothing.
    private var known: [CGRect]?
    private var hasLooked = false

    /// `controls` are the buttons found under the bar and in the same place on the other side of the selection.
    /// The first look takes a group of them under the bar for a popup, unless the other side is just as busy: then it is the page.
    /// After that only a button that was not there before counts, a single one too.
    mutating func obstacles(windows: [CGRect], controls: [CGRect]?, bar: CGRect) -> [CGRect] {
        defer { hasLooked = true }
        var popup: [CGRect] = []
        if let controls {
            let here = controls.filter { $0.intersects(bar) }
            if let known {
                popup = here.filter { !known.contains($0) }
            } else if !hasLooked {
                known = controls
                if here.count > 1, controls.count - here.count < 2 { popup = here }
            }
        }
        // A toolbar's own padding is not a button.
        return windows + popup.map { $0.insetBy(dx: -6, dy: -6) }
    }
}

/// The side of the selection that is free of an app's own popup, by app or website, so that the bar comes up there at once
/// instead of moving away every time. Kept until the app quits: saved, it would be a list of visited websites.
struct FreeSides {
    /// True is below.
    private(set) var isBelow: [String: Bool] = [:]
    private var early: [String: (distance: CGFloat, y: CGFloat)] = [:]

    /// The bar moved off something `distance` away from a selection at height `y`. Something that came after the bar is a
    /// popup. What was there first can be a toolbar of the page; it is a popup if it keeps its distance to another selection.
    mutating func learn(_ below: Bool, for key: String, cameLater: Bool, distance: CGFloat, y: CGFloat) {
        let last = early[key]
        early[key] = (distance, y)
        if cameLater || last.map({ abs($0.distance - distance) < 6 && abs($0.y - y) > 16 }) == true { isBelow[key] = below }
    }

    mutating func forget(_ key: String) {
        isBelow[key] = nil
        early[key] = nil
    }
}

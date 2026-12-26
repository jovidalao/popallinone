import SwiftUI

/// The colours an icon is painted in.
struct DuoPalette: Sendable {
    var primary: Color
    /// The light tone. The web derives it as the primary at 40% over white.
    var light: Color
    /// Badges drawn in the main colour.
    var badge: Color

    init(primary: Color, light: Color, badge: Color? = nil) {
        self.primary = primary; self.light = light; self.badge = badge ?? primary
    }

    /// The primary and its light tone, mixed as CSS color-mix(in srgb, primary 40%, #fff).
    static func derived(from primary: Color, light: Color? = nil, badge: Color? = nil, in env: EnvironmentValues) -> DuoPalette {
        if let light { return DuoPalette(primary: primary, light: light, badge: badge) }
        let c = primary.resolve(in: env)
        let mix = { (v: Float) in Double(v) * 0.4 + 0.6 }
        let l = Color(.sRGB, red: mix(c.red), green: mix(c.green), blue: mix(c.blue), opacity: Double(c.opacity))
        return DuoPalette(primary: primary, light: l, badge: badge)
    }
}

extension Color {
    /// The duotone set's primary, #5A76F2.
    public static let kubaiPrimary = Color(.sRGB, red: 90 / 255, green: 118 / 255, blue: 242 / 255)
}

/// Draws an icon at a pose into a GraphicsContext, the way duoMarkup() builds it on the web:
/// each layer is a group with its own move; a layer with a gap cuts a halo (moving with it)
/// out of the layers of other parts below it; clips and cuts move with their layer.
enum DuoRenderer {
    static func draw(_ icon: DuoIcon, poses: [String: DuoPose], palette: DuoPalette, in ctx: GraphicsContext, size: CGSize) {
        var c = ctx
        let unit = min(size.width, size.height) / 16
        c.translateBy(x: (size.width - unit * 16) / 2, y: (size.height - unit * 16) / 2)
        c.scaleBy(x: unit, y: unit)
        let k = icon.fit
        if k != 1 { c.translateBy(x: 8, y: 8); c.scaleBy(x: k, y: k); c.translateBy(x: -8, y: -8) }

        let all = Mover(icon: icon, key: "all", poses: poses)
        all.apply(&c)
        c.drawLayer { g in
            for (i, layer) in icon.layers.enumerated() {
                g.drawLayer { lg in
                    // The layer itself, with its clip and cuts, as one group.
                    let mover = Mover(icon: icon, key: layer.id, poses: poses)
                    var pg = lg
                    mover.apply(&pg)
                    pg.drawLayer { inner in
                        var ic = inner
                        if let clip = layer.clip { ic.clip(to: clip.path) }
                        let ink: Color = layer.tone == "b" ? palette.light : (layer.part == "badge" ? palette.badge : palette.primary)
                        shape(layer, ink: ink, extra: 0, k: k, draw: mover.draw, in: &ic)
                        if !layer.cut.isEmpty {
                            ic.blendMode = .destinationOut
                            for cut in layer.cut {
                                if let sw = cut.sw {
                                    ic.stroke(cut.shape.path, with: .color(.black), style: StrokeStyle(lineWidth: sw / k, lineCap: .round, lineJoin: .round))
                                } else {
                                    ic.fill(cut.shape.path, with: .color(.black))
                                }
                            }
                        }
                    }
                    // Gaps cut by the layers above it, each where its own layer is now.
                    let part = layer.part
                    for above in icon.layers[(i + 1)...] where above.gap != nil && above.part != part {
                        let am = Mover(icon: icon, key: above.id, poses: poses)
                        var gg = lg
                        gg.blendMode = .destinationOut
                        am.apply(&gg)
                        gg.drawLayer { m in
                            var mc = m
                            shape(above, ink: .black, extra: above.gap! * 2, k: k, draw: am.draw, in: &mc)
                        }
                    }
                }
            }
        }
    }

    /// One layer's shape, as duoMarkup()'s shape(): a stroke, or a fill (with an outline of
    /// `extra` for gaps). `draw` is how much of a stroke shows (pathLength 1 with a dash).
    private static func shape(_ l: DuoLayer, ink: Color, extra: CGFloat, k: CGFloat, draw: Double?, in ctx: inout GraphicsContext) {
        // A stroke not yet drawn hides entirely; its round caps would otherwise leave a dot.
        let hideStroke = (draw ?? 1) < 0.01
        if let sw = l.sw {
            guard !hideStroke else { return }
            var style = StrokeStyle(lineWidth: (sw + extra) / k, lineCap: .round, lineJoin: .round)
            if let w = draw {
                let len = l.shape.length, on = CGFloat(min(1, max(0, w)))
                style.dash = [on * len, 2 * len]
            }
            ctx.stroke(l.shape.path, with: .color(ink), style: style)
        } else if extra > 0 {
            ctx.fill(l.shape.path, with: .color(ink))
            guard !hideStroke else { return }
            var style = StrokeStyle(lineWidth: extra / k, lineCap: .butt, lineJoin: .round)
            // Without pathLength the dash is in user units, as on the web.
            if let w = draw { style.dash = [CGFloat(min(1, max(0, w))), 2] }
            ctx.stroke(l.shape.path, with: .color(ink), style: style)
        } else {
            ctx.fill(l.shape.path, with: .color(ink))
        }
    }
}

/// A target's move at the current pose, applied to a context: transform and group opacity.
private struct Mover {
    let move: DuoMove?
    let pose: DuoPose?

    init(icon: DuoIcon, key: String, poses: [String: DuoPose]) {
        move = icon.moves[key]
        pose = poses[key] ?? move?.restValues
    }

    /// How much of the strokes show, when this move draws them.
    var draw: Double? { guard let move, move.hasDraw, let pose else { return nil }; return pose[.w] }

    func apply(_ ctx: inout GraphicsContext) {
        guard let move, let pose else { return }
        ctx.concatenate(move.transform(pose))
        if move.hasOpacity { ctx.opacity *= min(1, max(0, pose[.a] ?? 1)) }
    }
}

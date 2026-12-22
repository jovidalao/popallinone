import SwiftUI

/// Draws a layered icon's markup: the subset of SVG render.js writes. Groups and shapes (path,
/// circle, ellipse, rect, text) with inherited paint, linear gradients, masks, clip paths, and
/// the two filters every icon uses: the drop shadow (sh-) and the glow along a body's top
/// edge (hi-).
final class LayeredRenderer {
    var doc: SVGDoc
    let shadow: Color
    /// Paths parsed once per d string.
    private var paths: [Int: (d: String, path: SVGPath)] = [:]

    init(doc: SVGDoc, shadow: Color) {
        self.doc = doc
        self.shadow = shadow
    }

    /// The presentation attributes an element inherits.
    struct Style {
        var fill = "none", stroke = "none"
        var strokeWidth: CGFloat = 1
        var cap = CGLineCap.butt, join = CGLineJoin.miter
        var miter: CGFloat = 4
        var dash: [CGFloat] = [], dashOffset: CGFloat = 0
        var evenOdd = false, clipEvenOdd = false
        var fillOpacity = 1.0, strokeOpacity = 1.0
        var fontSize: CGFloat = 16, fontWeight = Font.Weight.regular, anchor = "start"

        func inherit(_ a: [String: String]) -> Style {
            var s = self
            if let v = a["fill"] { s.fill = v }
            if let v = a["stroke"] { s.stroke = v }
            if let v = a["stroke-width"].flatMap(Double.init) { s.strokeWidth = v }
            if let v = a["stroke-linecap"] { s.cap = v == "round" ? .round : v == "square" ? .square : .butt }
            if let v = a["stroke-linejoin"] { s.join = v == "round" ? .round : v == "bevel" ? .bevel : .miter }
            if let v = a["stroke-miterlimit"].flatMap(Double.init) { s.miter = v }
            if let v = a["stroke-dasharray"] { s.dash = v == "none" ? [] : v.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }.map { CGFloat($0) } }
            if let v = a["stroke-dashoffset"].flatMap(Double.init) { s.dashOffset = v }
            if let v = a["fill-rule"] { s.evenOdd = v == "evenodd" }
            if let v = a["clip-rule"] { s.clipEvenOdd = v == "evenodd" }
            if let v = a["fill-opacity"].flatMap(Double.init) { s.fillOpacity = v }
            if let v = a["stroke-opacity"].flatMap(Double.init) { s.strokeOpacity = v }
            if let v = a["font-size"].flatMap(Double.init) { s.fontSize = v }
            if let v = a["font-weight"] {
                switch v {
                case "bold", "700": s.fontWeight = .bold
                case "800": s.fontWeight = .heavy
                case "900": s.fontWeight = .black
                case "600": s.fontWeight = .semibold
                case "500": s.fontWeight = .medium
                default: s.fontWeight = .regular
                }
            }
            if let v = a["text-anchor"] { s.anchor = v }
            return s
        }
    }

    /// Draws the icon with `box` (in icon units) filling `size`.
    func draw(in ctx: GraphicsContext, box: CGRect, size: CGSize) {
        var c = ctx
        let k = min(size.width / box.width, size.height / box.height)
        c.translateBy(x: (size.width - box.width * k) / 2, y: (size.height - box.height * k) / 2)
        c.scaleBy(x: k, y: k)
        c.translateBy(x: -box.minX, y: -box.minY)
        // The root <svg> sets fill="none".
        for i in doc.roots { render(i, &c, Style()) }
    }

    private static let skipped: Set<String> = ["defs", "mask", "clipPath", "linearGradient", "filter", "stop", "title"]

    private func render(_ i: Int, _ ctx: inout GraphicsContext, _ parent: Style) {
        let n = doc.nodes[i]
        if Self.skipped.contains(n.tag) { return }
        let style = parent.inherit(n.attrs)
        var c = ctx
        if let t = n.attrs["transform"] { c.concatenate(SVGTransform.parse(t)) }
        if let id = SVGDoc.ref(n.attrs["clip-path"]), let clip = clipPath(id) { c.clip(to: clip.path, style: FillStyle(eoFill: clip.evenOdd)) }
        let opacity = n.attrs["opacity"].flatMap(Double.init) ?? 1
        let filter = SVGDoc.ref(n.attrs["filter"])
        let mask = SVGDoc.ref(n.attrs["mask"]).flatMap { doc.element(id: $0) }
        let content: (inout GraphicsContext) -> Void = { [unowned self] g in
            if n.tag == "g" { for ch in n.children { self.render(ch, &g, style) } }
            else { self.shape(i, &g, style) }
        }
        if opacity >= 1 && filter == nil && mask == nil {
            content(&c)
            return
        }
        guard opacity > 0 else { return }
        c.opacity *= opacity
        c.drawLayer { layer in
            var l = layer
            if let f = filter, f.hasPrefix("sh-") {
                // feGaussianBlur stdDeviation 2 under the shape, 2 down, in the shadow colour at 21%.
                // The filter works in the context's own units, and its radius is the deviation.
                var s = l
                s.addFilter(.shadow(color: self.shadow.opacity(0.21), radius: 2, x: 0, y: 2))
                s.drawLayer { content(&$0) }
            } else if let f = filter, f.hasPrefix("hi-") {
                l.drawLayer { g in
                    content(&g)
                    self.highlight(&g, content: content)
                }
            } else {
                content(&l)
            }
            if let m = mask {
                var mc = l
                mc.blendMode = .destinationIn
                mc.drawLayer { M in
                    var mm = M
                    mm.addFilter(.luminanceToAlpha)
                    mm.drawLayer { inner in
                        var ic = inner
                        for ch in self.doc.nodes[m].children { self.render(ch, &ic, Style().inherit(self.doc.nodes[m].attrs)) }
                    }
                }
            }
        }
    }


    /// The hi- filter: a band along the top edge (the shape less itself moved 0.7 down and
    /// blurred 0.35), white at 50%, overlaid on the shape.
    private func highlight(_ g: inout GraphicsContext, content: @escaping (inout GraphicsContext) -> Void) {
        var h = g
        h.blendMode = .overlay
        h.opacity = 0.5
        h.drawLayer { band in
            var w = band
            w.addFilter(.colorMatrix(Self.white))
            w.drawLayer { content(&$0) }
            var o = band
            o.blendMode = .destinationOut
            o.addFilter(.blur(radius: 0.35))
            o.translateBy(x: 0, y: 0.7)
            o.drawLayer { content(&$0) }
        }
    }

    private static let white: ColorMatrix = {
        var m = ColorMatrix()
        m.r1 = 0; m.r2 = 0; m.r3 = 0; m.r4 = 0; m.r5 = 1
        m.g1 = 0; m.g2 = 0; m.g3 = 0; m.g4 = 0; m.g5 = 1
        m.b1 = 0; m.b2 = 0; m.b3 = 0; m.b4 = 0; m.b5 = 1
        return m
    }()

    // MARK: Shapes

    private func num(_ a: [String: String], _ k: String) -> CGFloat { CGFloat(a[k].flatMap(Double.init) ?? 0) }

    /// The element's geometry, and its length for pathLength dashes.
    private func geometry(_ i: Int) -> (path: Path, length: CGFloat)? {
        let n = doc.nodes[i], a = n.attrs
        switch n.tag {
        case "path":
            guard let d = a["d"], !d.isEmpty else { return nil }
            if let hit = paths[i], hit.d == d { return (hit.path.path, hit.path.length) }
            let p = SVGPath(d)
            paths[i] = (d, p)
            return (p.path, p.length)
        case "circle":
            let r = num(a, "r")
            guard r > 0 else { return nil }
            return (Path(ellipseIn: CGRect(x: num(a, "cx") - r, y: num(a, "cy") - r, width: 2 * r, height: 2 * r)), 2 * .pi * r)
        case "ellipse":
            let rx = num(a, "rx"), ry = num(a, "ry")
            guard rx > 0, ry > 0 else { return nil }
            let p = Path(ellipseIn: CGRect(x: num(a, "cx") - rx, y: num(a, "cy") - ry, width: 2 * rx, height: 2 * ry))
            return (p, .pi * (3 * (rx + ry) - ((3 * rx + ry) * (rx + 3 * ry)).squareRoot()))
        case "rect":
            let w = num(a, "width"), h = num(a, "height")
            guard w > 0, h > 0 else { return nil }
            let rect = CGRect(x: num(a, "x"), y: num(a, "y"), width: w, height: h)
            var rx = a["rx"].flatMap(Double.init).map { CGFloat($0) }, ry = a["ry"].flatMap(Double.init).map { CGFloat($0) }
            if rx == nil { rx = ry }; if ry == nil { ry = rx }
            if let rx, let ry, rx > 0 || ry > 0 {
                return (Path(roundedRect: rect, cornerSize: CGSize(width: min(rx, w / 2), height: min(ry, h / 2))), 2 * (w + h))
            }
            return (Path(rect), 2 * (w + h))
        default:
            return nil
        }
    }

    private func shape(_ i: Int, _ ctx: inout GraphicsContext, _ s: Style) {
        let n = doc.nodes[i]
        if n.tag == "text" { text(n, &ctx, s); return }
        guard let (path, length) = geometry(i) else { return }
        let box = path.boundingRect
        if let fill = paint(s.fill, box: box, opacity: s.fillOpacity) {
            ctx.fill(path, with: fill, style: FillStyle(eoFill: s.evenOdd))
        }
        if s.strokeWidth > 0, let stroke = paint(s.stroke, box: box, opacity: s.strokeOpacity) {
            var dash = s.dash, phase = s.dashOffset
            if let pl = n.attrs["pathLength"].flatMap(Double.init), pl > 0, !dash.isEmpty {
                let k = length / CGFloat(pl)
                dash = dash.map { $0 * k }; phase *= k
            }
            if dash.count % 2 == 1 { dash += dash }
            ctx.stroke(path, with: stroke, style: StrokeStyle(lineWidth: s.strokeWidth, lineCap: s.cap, lineJoin: s.join, miterLimit: s.miter, dash: dash, dashPhase: phase))
        }
    }

    private func text(_ n: SVGDoc.Node, _ ctx: inout GraphicsContext, _ s: Style) {
        guard !n.text.isEmpty, let fill = colour(s.fill, opacity: s.fillOpacity) else { return }
        let r = ctx.resolve(Text(n.text).font(.system(size: s.fontSize, weight: s.fontWeight)).foregroundColor(fill))
        let size = r.measure(in: CGSize(width: 1000, height: 1000))
        let base = r.firstBaseline(in: size)
        let x = num(n.attrs, "x"), y = num(n.attrs, "y")
        let left = s.anchor == "middle" ? x - size.width / 2 : s.anchor == "end" ? x - size.width : x
        ctx.draw(r, in: CGRect(x: left, y: y - base, width: size.width, height: size.height))
    }

    // MARK: Paint

    private func colour(_ v: String, opacity: Double) -> Color? {
        guard v != "none", v.hasPrefix("#") else { return nil }
        var h = String(v.dropFirst())
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6, let x = UInt32(h, radix: 16) else { return nil }
        return Color(.sRGB, red: Double((x >> 16) & 0xFF) / 255, green: Double((x >> 8) & 0xFF) / 255, blue: Double(x & 0xFF) / 255, opacity: opacity)
    }

    private func paint(_ v: String, box: CGRect, opacity: Double) -> GraphicsContext.Shading? {
        if let id = SVGDoc.ref(v) {
            guard let gi = doc.element(id: id) else { return nil }
            let g = doc.nodes[gi]
            let stops: [Gradient.Stop] = g.children.compactMap { si in
                let st = doc.nodes[si]
                guard st.tag == "stop" else { return nil }
                let o = st.attrs["offset"].flatMap(Double.init) ?? 0
                let so = st.attrs["stop-opacity"].flatMap(Double.init) ?? 1
                return colour(st.attrs["stop-color"] ?? "#000000", opacity: so * opacity).map { Gradient.Stop(color: $0, location: o) }
            }
            guard !stops.isEmpty else { return nil }
            func v(_ k: String, _ d: Double) -> CGFloat { CGFloat(g.attrs[k].flatMap(Double.init) ?? d) }
            let user = g.attrs["gradientUnits"] == "userSpaceOnUse"
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                user ? CGPoint(x: x, y: y) : CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
            }
            return .linearGradient(Gradient(stops: stops), startPoint: point(v("x1", 0), v("y1", 0)), endPoint: point(v("x2", 1), v("y2", 0)))
        }
        return colour(v, opacity: opacity).map { .color($0) }
    }

    /// A clip path's shapes, in the user space of the element it clips.
    private func clipPath(_ id: String) -> (path: Path, evenOdd: Bool)? {
        guard let ci = doc.element(id: id) else { return nil }
        var out = Path(), evenOdd = false
        for ch in doc.nodes[ci].children {
            guard var (p, _) = geometry(ch) else { continue }
            if let t = doc.nodes[ch].attrs["transform"] { p = p.applying(SVGTransform.parse(t)) }
            out.addPath(p)
            if doc.nodes[ch].attrs["clip-rule"] == "evenodd" { evenOdd = true }
        }
        return (out, evenOdd)
    }
}

import SwiftUI

/// SVG path data, parsed once into a SwiftUI Path.
struct SVGPath: Decodable, Sendable {
    let path: Path

    init(from decoder: Decoder) throws {
        var parser = SVGPathParser(try decoder.singleValueContainer().decode(String.self))
        var path = Path()
        for segment in parser.parse() {
            switch segment {
            case .move(let to): path.move(to: to)
            case .line(let to): path.addLine(to: to)
            case .cubic(let c1, let c2, let to): path.addCurve(to: to, control1: c1, control2: c2)
            case .close: path.closeSubpath()
            }
        }
        self.path = path
    }
}

/// SVG transform lists: translate, scale, rotate (about a point) and matrix, applied as SVG
/// does, the first outermost.
struct SVGTransform: Decodable, Sendable {
    let value: CGAffineTransform

    init(from decoder: Decoder) throws {
        value = Self.parse(try decoder.singleValueContainer().decode(String.self))
    }

    private static func parse(_ s: String) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        let re = try! NSRegularExpression(pattern: "(matrix|translate|scale|rotate)\\s*\\(([^)]*)\\)")
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            let name = String(s[Range(m.range(at: 1), in: s)!])
            let v = s[Range(m.range(at: 2), in: s)!].split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }.map { CGFloat($0) }
            switch name {
            case "matrix" where v.count == 6:
                t = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(t)
            case "translate":
                t = t.translatedBy(x: v.first ?? 0, y: v.count > 1 ? v[1] : 0)
            case "scale":
                t = t.scaledBy(x: v.first ?? 1, y: v.count > 1 ? v[1] : (v.first ?? 1))
            case "rotate":
                let a = (v.first ?? 0) * .pi / 180
                if v.count == 3 { t = t.translatedBy(x: v[1], y: v[2]).rotated(by: a).translatedBy(x: -v[1], y: -v[2]) }
                else { t = t.rotated(by: a) }
            default: break
            }
        }
        return t
    }
}

enum PathSeg {
    case move(CGPoint)
    case line(CGPoint)
    case cubic(CGPoint, CGPoint, CGPoint)
    case close
}

/// Parses the whole SVG path grammar: M L H V C S Q T A Z, absolute and relative, with
/// implicit repeats. Quadratics and arcs become cubics.
struct SVGPathParser {
    private let b: [UInt8]
    private var i = 0

    init(_ d: String) { b = Array(d.utf8) }

    private static func isSep(_ c: UInt8) -> Bool { c == 32 || c == 44 || c == 9 || c == 10 || c == 13 }
    private static func isCmd(_ c: UInt8) -> Bool {
        let l = c | 0x20 // lowercase
        return l >= 97 && l <= 122 && l != 101 // a-z but not e
    }

    private mutating func skip() { while i < b.count && Self.isSep(b[i]) { i += 1 } }

    private mutating func command() -> UInt8? {
        skip()
        if i < b.count && Self.isCmd(b[i]) { defer { i += 1 }; return b[i] }
        return nil
    }

    private mutating func number() -> CGFloat? {
        skip()
        let s = i
        if i < b.count && (b[i] == 43 || b[i] == 45) { i += 1 }
        var digits = false
        while i < b.count && b[i] >= 48 && b[i] <= 57 { i += 1; digits = true }
        if i < b.count && b[i] == 46 {
            i += 1
            while i < b.count && b[i] >= 48 && b[i] <= 57 { i += 1; digits = true }
        }
        guard digits else { i = s; return nil }
        if i < b.count && (b[i] == 101 || b[i] == 69) {
            var j = i + 1
            if j < b.count && (b[j] == 43 || b[j] == 45) { j += 1 }
            if j < b.count && b[j] >= 48 && b[j] <= 57 {
                i = j
                while i < b.count && b[i] >= 48 && b[i] <= 57 { i += 1 }
            }
        }
        return CGFloat(Double(String(decoding: b[s..<i], as: UTF8.self)) ?? 0)
    }

    private mutating func flag() -> Bool? {
        skip()
        guard i < b.count, b[i] == 48 || b[i] == 49 else { return nil }
        defer { i += 1 }
        return b[i] == 49
    }

    private mutating func point(_ rel: Bool, _ cur: CGPoint) -> CGPoint? {
        guard let x = number(), let y = number() else { return nil }
        return rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
    }

    mutating func parse() -> [PathSeg] {
        var out: [PathSeg] = []
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastCubic: CGPoint? = nil, lastQuad: CGPoint? = nil
        var cmd: UInt8 = 0
        while true {
            if let c = command() { cmd = c } else {
                skip()
                // No new command: repeat the last one, unless it takes no arguments.
                if i >= b.count || cmd == 0 || cmd == 90 || cmd == 122 { break }
            }
            let rel = cmd >= 97, op = cmd | 0x20
            var nextCubic: CGPoint? = nil, nextQuad: CGPoint? = nil
            switch op {
            case 109: // m
                guard let p = point(rel, cur) else { return out }
                out.append(.move(p)); cur = p; start = p
                cmd = rel ? 108 : 76 // further pairs are lines
            case 108: // l
                guard let p = point(rel, cur) else { return out }
                out.append(.line(p)); cur = p
            case 104: // h
                guard let x = number() else { return out }
                let p = CGPoint(x: rel ? cur.x + x : x, y: cur.y); out.append(.line(p)); cur = p
            case 118: // v
                guard let y = number() else { return out }
                let p = CGPoint(x: cur.x, y: rel ? cur.y + y : y); out.append(.line(p)); cur = p
            case 99: // c
                guard let c1 = point(rel, cur), let c2 = point(rel, cur), let p = point(rel, cur) else { return out }
                out.append(.cubic(c1, c2, p)); cur = p; nextCubic = c2
            case 115: // s
                guard let c2 = point(rel, cur), let p = point(rel, cur) else { return out }
                let c1 = lastCubic.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                out.append(.cubic(c1, c2, p)); cur = p; nextCubic = c2
            case 113: // q
                guard let q = point(rel, cur), let p = point(rel, cur) else { return out }
                out.append(quad(cur, q, p)); cur = p; nextQuad = q
            case 116: // t
                guard let p = point(rel, cur) else { return out }
                let q = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                out.append(quad(cur, q, p)); cur = p; nextQuad = q
            case 97: // a
                guard let rx = number(), let ry = number(), let rot = number(),
                      let large = flag(), let sweep = flag(), let p = point(rel, cur) else { return out }
                out.append(contentsOf: arc(cur, rx, ry, rot, large, sweep, p)); cur = p
            case 122: // z
                out.append(.close); cur = start
            default:
                return out
            }
            lastCubic = nextCubic; lastQuad = nextQuad
        }
        return out
    }

    private func quad(_ p0: CGPoint, _ q: CGPoint, _ p: CGPoint) -> PathSeg {
        .cubic(CGPoint(x: p0.x + 2 / 3 * (q.x - p0.x), y: p0.y + 2 / 3 * (q.y - p0.y)),
               CGPoint(x: p.x + 2 / 3 * (q.x - p.x), y: p.y + 2 / 3 * (q.y - p.y)), p)
    }

    /// An SVG arc as cubics (endpoint to centre parameterisation, SVG 1.1 F.6.5).
    private func arc(_ p0: CGPoint, _ rx0: CGFloat, _ ry0: CGFloat, _ rotDeg: CGFloat, _ large: Bool, _ sweep: Bool, _ p1: CGPoint) -> [PathSeg] {
        if p0 == p1 { return [] }
        var rx = abs(rx0), ry = abs(ry0)
        if rx == 0 || ry == 0 { return [.line(p1)] }
        let phi = rotDeg * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { let s = sqrt(lambda); rx *= s; ry *= s }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coef = (large != sweep ? 1 : -1) * sqrt(max(0, num / den))
        let cxp = coef * rx * y1 / ry, cyp = -coef * ry * x1 / rx
        let cx = cp * cxp - sp * cyp + (p0.x + p1.x) / 2
        let cy = sp * cxp + cp * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat { atan2(ux * vy - uy * vx, ux * vx + uy * vy) }
        let t1 = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var dt = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let n = max(1, Int(ceil(abs(dt) / (.pi / 2) - 1e-9)))
        let step = dt / CGFloat(n), k = 4 / 3 * tan(step / 4)
        func at(_ t: CGFloat) -> CGPoint { CGPoint(x: cx + rx * cos(t) * cp - ry * sin(t) * sp, y: cy + rx * cos(t) * sp + ry * sin(t) * cp) }
        func d(_ t: CGFloat) -> CGPoint { CGPoint(x: -rx * sin(t) * cp - ry * cos(t) * sp, y: -rx * sin(t) * sp + ry * cos(t) * cp) }
        var out: [PathSeg] = []
        for j in 0..<n {
            let a = t1 + step * CGFloat(j), e = a + step
            let pa = at(a), pe = j == n - 1 ? p1 : at(e), da = d(a), de = d(e)
            out.append(.cubic(CGPoint(x: pa.x + k * da.x, y: pa.y + k * da.y), CGPoint(x: pe.x - k * de.x, y: pe.y - k * de.y), pe))
        }
        return out
    }
}

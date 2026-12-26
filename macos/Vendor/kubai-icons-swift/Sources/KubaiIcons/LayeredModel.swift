import Foundation
import SwiftUI

/// One layered icon: its markup with colours as tokens, as tools/swift.mjs writes it.
struct LayeredIcon: Decodable, Sendable {
    let name: String
    let category: String
    let tags: [String]
    /// The badge's semantic colour, for badged icons.
    let tone: String?
    /// A click toggles its active state (the bookmarks).
    let tap: Bool
    let markup: String

    enum CodingKeys: String, CodingKey { case name, category, tags, tone, tap, markup }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        tone = try c.decodeIfPresent(String.self, forKey: .tone)
        tap = try c.decodeIfPresent(Bool.self, forKey: .tap) ?? false
        markup = try c.decode(String.self, forKey: .markup)
    }
}

enum LayeredCatalog {
    static let icons: [String: LayeredIcon] = {
        let list = PackedResource.decode("layered", as: [LayeredIcon].self) ?? []
        return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
    }()
    static func icon(_ name: String) -> LayeredIcon? { icons[name] }
}

/// The colours of a layered icon, derived from one accent as color.js does: every colour in
/// the markup is written against the reference blue #5393FF and moved to the accent by its
/// relative lightness.
struct LayeredColors: Equatable {
    typealias RGB = [Double]
    static let ref: RGB = [83, 147, 255]

    /// Fill accent and edge (outline) accent.
    let c: RGB, e: RGB
    /// The soft variant: white marks turn deep, gradient tops lift toward white.
    let deep: Bool
    /// The badge ink, when it is set (a custom colour, or the badge's semantic one).
    let badge: RGB?

    init(accent: RGB, soft: Bool, badge: RGB?) {
        if soft {
            c = Self.rgb(Self.soften(Self.hex(accent), 0.1))
            e = Self.rgb(Self.mute(Self.hex(accent), 0, 0.16))
        } else { c = accent; e = accent }
        deep = soft
        self.badge = badge
    }

    static func rgb(_ h: String) -> RGB {
        let s = h.hasPrefix("#") ? String(h.dropFirst()) : h
        let v = UInt32(s, radix: 16) ?? 0
        return [Double((v >> 16) & 0xFF), Double((v >> 8) & 0xFF), Double(v & 0xFF)]
    }
    static func hex(_ c: RGB) -> String {
        "#" + c.map { String(format: "%02X", Int(max(0, min(255, ($0 + 0.5).rounded(.down))))) }.joined()
    }
    /// Moves a reference colour to the accent `sel`.
    static func tint(_ src: String, _ sel: RGB) -> String {
        let s = rgb(src)
        return hex((0..<3).map { i in
            let amt = i == 2 ? (s[0] - ref[0]) / (255 - ref[0]) : (s[i] - ref[i]) / (255 - ref[i])
            return amt >= 0 ? sel[i] + (255 - sel[i]) * amt : sel[i] * (1 + amt)
        })
    }
    static func soften(_ h: String, _ k: Double) -> String { hex(rgb(h).map { $0 + (255 - $0) * k }) }
    static func mute(_ h: String, _ sat: Double, _ dark: Double) -> String {
        let c = rgb(h), g = 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2]
        return hex(c.map { ($0 + (g - $0) * sat) * (1 - dark) })
    }

    /// The drop shadow's colour (its opacity, 0.21, is applied when drawing).
    var shadow: String { Self.tint("#8AB6FF", c) }

    private static let tokenRE = try! NSRegularExpression(pattern: "\\{t(#[0-9A-Fa-f]{6})(?:b(#[0-9A-Fa-f]{6})|([ce]))\\}")
    private static let pureRE = try! NSRegularExpression(pattern: "\\{p(#[0-9A-Fa-f]{6})\\}")

    /// The markup with every colour token resolved, as template.js's fillTemplate() does.
    func resolve(_ markup: String) -> String {
        var out = Self.replace(Self.tokenRE, in: markup) { g in
            let src = g[1]!
            if let ink = g[2] { return Self.tint(src, badge ?? Self.rgb(ink)) }
            return Self.tint(src, g[3] == "e" ? e : c)
        }
        out = Self.replace(Self.pureRE, in: out) { g in deep ? Self.soften(g[1]!, 0.72) : g[1]! }
        return out.replacingOccurrences(of: "{w}", with: deep ? Self.tint("#2F6FE0", e) : "#FFFFFF")
            .replacingOccurrences(of: "{s}", with: "")
    }

    private static func replace(_ re: NSRegularExpression, in s: String, _ f: ([String?]) -> String) -> String {
        let ns = s as NSString
        var out = "", last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i -> String? in
                let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            out += f(groups)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}

import Foundation
import SwiftUI

/// One two-tone icon: its layers on a 16 x 16 grid and its hover motion.
/// The same data as icons-duotone/*.json in the main repository, written by its build.
struct DuoIcon: Decodable, Identifiable, Sendable {
    let name: String
    /// The shape key; square icons are drawn on 12 x 12 and scaled up about the centre.
    let key: String
    let category: String
    let tags: [String]
    /// The semantic colour of the icon's badge (#16A34A for check), when it has one.
    let tone: String?
    let layers: [DuoLayer]
    /// Moves by target: a layer's `n`, or "all" for the whole icon.
    let moves: [String: DuoMove]
    /// A fixed length for the motion in, in ms.
    let ms: Double?

    var id: String { name }

    enum CodingKeys: String, CodingKey { case name, key, category, tags, tone, layers, moves, ms }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        key = try c.decode(String.self, forKey: .key)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        tone = try c.decodeIfPresent(String.self, forKey: .tone)
        layers = try c.decode([DuoLayer].self, forKey: .layers)
        moves = try c.decodeIfPresent([String: DuoMove].self, forKey: .moves) ?? [:]
        ms = try c.decodeIfPresent(Double.self, forKey: .ms)
    }

    /// The scale the square icons get (the skill's FIT).
    var fit: CGFloat { key == "square" ? 13.0 / 12.0 : 1 }
}

struct DuoLayer: Decodable, Sendable {
    /// The layer's name: a number, or c0 / a0 for parts that only show during the motion.
    let id: String
    let shape: SVGPath
    /// "b" for the light tone; otherwise the primary.
    let tone: String?
    /// Layers of the same part never cut a gap into each other.
    let part: String
    /// A stroke of this width; otherwise a fill.
    let sw: CGFloat?
    /// A gap of this width cut around the layer from the layers below it.
    let gap: CGFloat?
    let cut: [DuoCut]
    let clip: SVGPath?

    enum CodingKeys: String, CodingKey { case n, d, tone, part, sw, gap, cut, clip }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let i = try? c.decode(Int.self, forKey: .n) { id = String(i) } else { id = try c.decode(String.self, forKey: .n) }
        shape = SVGPath(try c.decode(String.self, forKey: .d))
        tone = try c.decodeIfPresent(String.self, forKey: .tone)
        part = try c.decodeIfPresent(String.self, forKey: .part) ?? "#\(id)"
        sw = try c.decodeIfPresent(Double.self, forKey: .sw).map { CGFloat($0) }
        gap = try c.decodeIfPresent(Double.self, forKey: .gap).map { CGFloat($0) }
        cut = try c.decodeIfPresent([DuoCut].self, forKey: .cut) ?? []
        clip = try c.decodeIfPresent(String.self, forKey: .clip).map(SVGPath.init)
    }
}

struct DuoCut: Decodable, Sendable {
    let shape: SVGPath
    let sw: CGFloat?
    enum CodingKeys: String, CodingKey { case d, sw }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = SVGPath(try c.decode(String.self, forKey: .d))
        sw = try c.decodeIfPresent(Double.self, forKey: .sw).map { CGFloat($0) }
    }
}

/// The animatable values of a pose: move (x, y), turn (r, degrees), scale (s, sx, sy),
/// opacity (a) and how much of a stroke is drawn (w).
enum DuoKey: String, CaseIterable, Sendable {
    case x, y, r, s, sx, sy, a, w
}

typealias DuoPose = [DuoKey: Double]

/// Where a value goes on hover: held at one value, or through a list of keyframes.
enum DuoTrack: Sendable {
    case held(Double)
    case keys([Double])
}

struct DuoMove: Decodable, Sendable {
    /// The point turns and scales are about.
    let origin: CGPoint
    /// The pose at rest, where it differs from the neutral one.
    let rest: DuoPose
    let targets: [DuoKey: DuoTrack]

    var hasOpacity: Bool { targets[.a] != nil || rest[.a] != nil }
    var hasDraw: Bool { targets[.w] != nil || rest[.w] != nil }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        var origin = CGPoint(x: 8, y: 8), rest: DuoPose = [:], targets: [DuoKey: DuoTrack] = [:]
        for k in c.allKeys {
            switch k.stringValue {
            case "o":
                let o = try c.decode([Double].self, forKey: k)
                origin = CGPoint(x: o[0], y: o[1])
            case "rest":
                for (name, v) in try c.decode([String: Double].self, forKey: k) {
                    if let key = DuoKey(rawValue: name) { rest[key] = v }
                }
            default:
                guard let key = DuoKey(rawValue: k.stringValue) else { continue }
                if let v = try? c.decode(Double.self, forKey: k) { targets[key] = .held(v) }
                else { targets[key] = .keys(try c.decode([Double].self, forKey: k)) }
            }
        }
        self.origin = origin; self.rest = rest; self.targets = targets
    }
}

// MARK: - Catalogue

enum DuoCatalog {
    /// Every two-tone icon, by name, read once from the package's resources.
    static let icons: [String: DuoIcon] = {
        let list = PackedResource.decode("duotone", as: [DuoIcon].self) ?? []
        return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
    }()

    static func icon(_ name: String) -> DuoIcon? { icons[name] }
}

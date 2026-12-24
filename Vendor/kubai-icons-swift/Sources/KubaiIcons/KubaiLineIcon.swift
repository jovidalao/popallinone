import os
import SwiftUI

/// A Kubai line icon in one color, 24 points square unless `size` says otherwise. It never moves.
/// Hidden from VoiceOver: the control around it carries the label.
public struct KubaiLineIcon: View {
    private let layers: [LineLayer]
    private let size: CGFloat
    private let strokeWidth: CGFloat
    private let color: Color

    public init(_ name: String, size: CGFloat = 24, strokeWidth: CGFloat = 2, color: Color = .primary) {
        layers = LineCatalog.layers(name) ?? []
        self.size = size
        self.strokeWidth = strokeWidth
        self.color = color
    }

    /// Every icon name, as on icons.kubai.design.
    public static var names: [String] { Array(LineCatalog.entries.keys) }

    public static func exists(_ name: String) -> Bool { LineCatalog.entries[name] != nil }

    /// Whether the icon's data can be read. For tests: drawing an unreadable icon leaves an empty space.
    public static func isReadable(_ name: String) -> Bool { LineCatalog.layers(name)?.isEmpty == false }

    public var body: some View {
        Canvas { context, box in
            context.scaleBy(x: box.width / 24, y: box.height / 24)
            for (index, layer) in layers.enumerated() {
                // A part in front clears a gap around itself out of the parts behind it.
                let inFront = layers[(index + 1)...].filter { $0.part != layer.part && $0.clears }
                if inFront.isEmpty {
                    layer.draw(in: context, strokeWidth: strokeWidth, color: color)
                } else {
                    context.drawLayer { group in
                        layer.draw(in: group, strokeWidth: strokeWidth, color: color)
                        group.blendMode = .destinationOut
                        for other in inFront { other.clear(in: group, strokeWidth: strokeWidth) }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One part of an icon, as written in line.json. Coordinates are on the icon's 24-unit grid.
struct LineLayer: Decodable, Sendable {
    struct Cut: Decodable, Sendable {
        let d: SVGPath
        let w: CGFloat
    }

    let d: SVGPath
    /// "solid" is filled; everything else is a stroke.
    let k: String?
    /// Layers of the same part never clear each other.
    let part: String?
    let tf: SVGTransform?
    /// The scale in `tf`, which the stroke width is divided by.
    let sc: CGFloat?
    let cap: String?
    /// Clears a gap around itself; `occ` clears its inside too.
    let gap: Bool?
    let occ: Bool?
    /// Clears this stroke or this area instead.
    let cut: Cut?
    let cutD: SVGPath?

    var clears: Bool { cutD != nil || cut != nil || gap == true || occ == true }
    private var isSolid: Bool { k == "solid" }

    func draw(in context: GraphicsContext, strokeWidth: CGFloat, color: Color) {
        let context = transformed(context)
        if isSolid {
            context.fill(d.path, with: .color(color))
        } else {
            context.stroke(d.path, with: .color(color), style: StrokeStyle(lineWidth: strokeWidth / (sc ?? 1), lineCap: cap == "butt" ? .butt : .round, lineJoin: .round))
        }
    }

    func clear(in context: GraphicsContext, strokeWidth: CGFloat) {
        if let cutD {
            transformed(context).fill(cutD.path, with: .color(.black))
        } else if let cut {
            context.stroke(cut.d.path, with: .color(.black), style: StrokeStyle(lineWidth: cut.w, lineCap: .round, lineJoin: .miter, miterLimit: 4))
        } else {
            let context = transformed(context), filled = isSolid || occ == true
            let width = (isSolid ? 0 : strokeWidth) + strokeWidth + 1.5
            if filled { context.fill(d.path, with: .color(.black)) }
            context.stroke(d.path, with: .color(.black), style: StrokeStyle(lineWidth: width / (sc ?? 1), lineCap: filled ? .butt : .round, lineJoin: .round))
        }
    }

    private func transformed(_ context: GraphicsContext) -> GraphicsContext {
        var context = context
        if let tf { context.concatenate(tf.value) }
        return context
    }
}

/// line.json stays memory-mapped and an icon is decoded the first time it is drawn (~0.1 ms).
enum LineCatalog {
    /// Where each icon's object is. The file has one icon per line: `"name":{"1.5":[…],"2":[…]},`
    static let entries: [String: Data] = {
        guard let url = Bundle.module.url(forResource: "line", withExtension: "json"),
              let json = try? Data(contentsOf: url, options: .alwaysMapped) else {
            assertionFailure("KubaiIcons: line.json is missing or unreadable")
            return [:]
        }
        var entries: [String: Data] = [:]
        for line in json.split(separator: UInt8(ascii: "\n")) where line.first == UInt8(ascii: "\"") {
            guard let colon = line.firstIndex(of: UInt8(ascii: ":")), let end = line.lastIndex(of: UInt8(ascii: "}")) else { continue }
            entries[String(decoding: line[line.startIndex..<colon].dropFirst().dropLast(), as: UTF8.self)] = line[(colon + 1)...end]
        }
        return entries
    }()

    private static let decoded = OSAllocatedUnfairLock<[String: [LineLayer]]>(initialState: [:])

    static func layers(_ name: String) -> [LineLayer]? {
        if let hit = decoded.withLock({ $0[name] }) { return hit }
        guard let entry = entries[name] else { return nil }
        do {
            // "2" is the drawing for strokes near 2 units, the only ones the app uses. The website also uses "1.5".
            let layers = try JSONDecoder().decode([String: [LineLayer]].self, from: entry)["2"]
            decoded.withLock { $0[name] = layers }
            return layers
        } catch {
            assertionFailure("KubaiIcons: \(name) in line.json: \(error)")
            return nil
        }
    }
}

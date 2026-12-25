import Foundation
import PopAllInOneAgentWire

/// The drawing in a plugin's `--- icon` section. Only shapes get through: no scripts, links, styles, text or pictures,
/// so the same file can be drawn by the app and by the website.
public enum PluginIcon {
    package static let maxBytes = 8 * 1024
    private static let elements: Set<String> = ["svg", "g", "path", "circle", "ellipse", "rect", "line", "polyline", "polygon", "title"]
    private static let attributes: Set<String> = [
        "xmlns", "viewbox", "width", "height", "d", "points", "x", "y", "x1", "y1", "x2", "y2", "cx", "cy", "r", "rx", "ry", "transform",
        "fill", "fill-rule", "fill-opacity", "clip-rule", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit",
        "stroke-opacity", "stroke-dasharray", "opacity", "color", "role", "class", "id", "aria-hidden"
    ]
    // Constant patterns.
    private static let tag = try! NSRegularExpression(pattern: #"<(/?)([A-Za-z]+)((?:\s+[A-Za-z:-]+\s*=\s*(?:"[^"<>&]*"|'[^'<>&]*'))*)\s*(/?)>"#)
    private static let attribute = try! NSRegularExpression(pattern: #"([A-Za-z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#)
    private static let ignored = #"<\?xml[^<>]*\?>|<!--[\s\S]*?-->"#

    /// Returns the drawing without comments, or says what is not allowed in it.
    package static func validate(_ raw: String) throws -> String {
        func fail(_ en: String, _ zh: String) -> PluginParseError { .invalid(en: "`--- icon`: \(en)", zh: "--- icon：\(zh)") }
        guard raw.utf8.count <= maxBytes else { throw fail("the drawing exceeds \(maxBytes / 1024) KB", "图标超过 \(maxBytes / 1024) KB") }
        let svg = raw.replacingOccurrences(of: ignored, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)

        var open: [String] = [], position = svg.startIndex, hasShape = false, isFinished = false
        for match in tag.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)) {
            guard let whole = Range(match.range, in: svg) else { continue }
            func group(_ index: Int) -> String { Range(match.range(at: index), in: svg).map { String(svg[$0]) } ?? "" }
            let name = group(2).lowercased(), isClosing = group(1) == "/", isSelfClosing = group(4) == "/"
            let between = svg[position..<whole.lowerBound]
            guard between.allSatisfy(\.isWhitespace) || (open.last == "title" && isClosing && !between.contains(where: "<>&".contains)) else {
                throw fail("the SVG cannot be read near \"\(between.prefix(30))\"", "SVG 在「\(between.prefix(30))」附近无法识别")
            }
            position = whole.upperBound
            guard elements.contains(name) else { throw fail("`<\(name)>` is not allowed, only shapes", "不支持 <\(name)>，只能使用图形元素") }
            guard !isFinished, open.isEmpty == (name == "svg" && !isClosing) else { throw fail("needs exactly one `<svg>`", "必须只包含一个 <svg>") }
            if isClosing {
                guard open.popLast() == name else { throw fail("`</\(name)>` closes nothing", "</\(name)> 没有对应的开始标签") }
                isFinished = open.isEmpty
                continue
            }
            let list = group(3)
            for item in attribute.matches(in: list, range: NSRange(list.startIndex..., in: list)) {
                func part(_ index: Int) -> String { Range(item.range(at: index), in: list).map { String(list[$0]) } ?? "" }
                let key = part(1).lowercased(), value = part(2) + part(3)
                let isPlain = key == "xmlns" ? value == "http://www.w3.org/2000/svg"
                    : value.range(of: "^[A-Za-z0-9 .,#()%+_\\s-]*$", options: .regularExpression) != nil && !value.lowercased().contains("url")
                guard attributes.contains(key), isPlain else { throw fail("`\(key)=\"\(value.prefix(40))\"` is not allowed", "不支持 \(key)=\"\(value.prefix(40))\"") }
            }
            if name == "svg", list.range(of: #"viewBox\s*="#, options: .regularExpression) == nil { throw fail("`<svg>` needs a `viewBox`", "<svg> 缺少 viewBox") }
            if !["svg", "g", "title"].contains(name) { hasShape = true }
            if !isSelfClosing { open.append(name) }
        }
        guard isFinished, svg[position...].allSatisfy(\.isWhitespace) else { throw fail("the SVG is incomplete", "SVG 不完整") }
        guard hasShape else { throw fail("the drawing is empty", "图标中没有图形") }
        // Browsers need the namespace to draw an SVG picture.
        return svg.contains("xmlns") ? svg : svg.replacingOccurrences(of: "<svg", with: #"<svg xmlns="http://www.w3.org/2000/svg""#)
    }

    /// Drawn as it is when it brings colors of its own; otherwise it takes the color of the bar like every other icon.
    public static func hasOwnColors(_ svg: String) -> Bool {
        let plain: Set<String> = ["none", "currentcolor", "inherit", "transparent", "black", "#000", "#000000"]
        return attribute.matches(in: svg, range: NSRange(svg.startIndex..., in: svg)).contains { item in
            guard let key = Range(item.range(at: 1), in: svg), ["fill", "stroke"].contains(svg[key].lowercased()),
                  let value = Range(item.range(at: 2), in: svg) ?? Range(item.range(at: 3), in: svg) else { return false }
            return !plain.contains(svg[value].trimmingCharacters(in: .whitespaces).lowercased())
        }
    }
}

import AppKit
import PopAllInOneVisionWire

/// Draws a translation over the text of a screenshot, where the original stood.
enum ImageTranslation {
    /// A paragraph on the picture. Rectangles are pixels from the top left.
    struct Block {
        var text: String
        var lines: [CGRect]
        var rect: CGRect { lines.dropFirst().reduce(lines[0]) { $0.union($1) } }
        var lineHeight: CGFloat { lines.map(\.height).reduce(0, +) / CGFloat(lines.count) }
    }

    // MARK: - Paragraphs

    /// Recognition returns lines; a sentence cut in half translates badly. A line continues the one above when it has the
    /// same size and edge, stands right below, and its first word would not have fitted up there.
    @MainActor // the spelling check
    static func blocks(from lines: [VisionHelperReply.Line], width: Int, height: Int) -> [Block] {
        let placed = lines.map { line in
            (text: line.text.trimmingCharacters(in: .whitespaces), rect: CGRect(
                x: line.box.minX * CGFloat(width), y: (1 - line.box.maxY) * CGFloat(height),
                width: line.box.width * CGFloat(width), height: line.box.height * CGFloat(height)
            ))
        }.filter { !$0.text.isEmpty && $0.rect.width > 0 && $0.rect.height > 0 }.sorted { $0.rect.minY < $1.rect.minY }

        var blocks: [(lines: [String], rects: [CGRect])] = []
        for (text, rect) in placed {
            let first = text.firstIndex(where: \.isWhitespace).map { text.distance(from: text.startIndex, to: $0) } ?? min(2, text.count)
            let firstWord = rect.width * CGFloat(first) / CGFloat(text.count)
            let above = blocks.firstIndex { block in
                let last = block.rects.last!, h = max(last.height, rect.height)
                let column = max(rect.width, block.rects.map(\.width).max()!)
                return min(last.height, rect.height) > h * 0.72
                    && (-0.4 * h...0.8 * h).contains(rect.minY - last.maxY)
                    && (abs(rect.minX - last.minX) < h || abs(rect.midX - last.midX) < h * 0.5)
                    && last.width + firstWord > column * 0.97
                    && !isNewItem(text, after: block.lines.last!)
                    && !TextTransformations.isStructuredLine(text)
            }
            if let above {
                blocks[above].lines.append(text)
                blocks[above].rects.append(rect)
            } else {
                blocks.append(([text], [rect]))
            }
        }
        return blocks.compactMap { block in
            let whole = block.lines.dropFirst().reduce(block.lines[0]) { text, line in
                TextTransformations.restOfSplitWord(text, line).map { text.dropLast() + $0 } ?? text + "\n" + line
            }
            let text = TextTransformations.joinWrappedLines(whole).replacingOccurrences(of: "\n", with: " ")
            return text.contains(where: \.isLetter) ? Block(text: text, lines: block.rects) : nil
        }
    }

    /// A title and the note below it, or two labels: short, and the second starts with a capital although the first is not all capitals.
    private static func isNewItem(_ text: String, after previous: String) -> Bool {
        TextTransformations.displayWidth(previous) < 30 && text.first?.isUppercase == true && previous.contains(where: \.isLowercase)
    }

    // MARK: - Translation

    /// One request for the whole picture, a line per paragraph, so the engine sees the context. When it returns another
    /// number of lines nobody can tell which belongs where, so each half is asked for again.
    @MainActor
    static func translate(_ texts: [String], with engine: @MainActor (String) async throws -> String) async throws -> [String] {
        let answer = try await engine(texts.joined(separator: "\n"))
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if answer.count == texts.count { return answer }
        guard texts.count > 1 else { return [answer.joined(separator: " ")] }
        let middle = texts.count / 2
        return try await translate(Array(texts[..<middle]), with: engine) + translate(Array(texts[middle...]), with: engine)
    }

    // MARK: - Drawing

    struct DrawingError: LocalizedError {
        var errorDescription: String? { L("Could not draw the translation on the image", "无法把译文画到图片上") }
    }

    /// Paragraphs whose translation is the same text (names, numbers, already in that language) keep their pixels.
    static func render(_ image: CGImage, blocks: [Block], translations: [String]) throws -> CGImage {
        guard let original = Bitmap(image), let result = Bitmap(image) else { throw DrawingError() }
        let changed = zip(blocks, translations).filter { $0.0.text != $0.1 && !$0.1.isEmpty }
        let styles = changed.map { block, _ in
            let back = original.background(around: block.rect)
            // A line with a "g" is taller than one without: lines of about the same height were set in one size.
            let alike = blocks.map(\.lineHeight).filter { abs($0 - block.lineHeight) < block.lineHeight * 0.16 }.sorted()
            return (back: back.color, noise: back.noise, ink: original.ink(in: block.lines, on: back.color), height: alike[alike.count / 2])
        }
        for (style, item) in zip(styles, changed) { result.fill(item.0.rect.insetBy(dx: -2, dy: -2), style.back) }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: result.context, flipped: true)
        result.context.translateBy(x: 0, y: CGFloat(result.height))
        result.context.scaleBy(x: 1, y: -1)
        var drawn: [CGRect] = []
        for (style, item) in zip(styles, changed) {
            let (block, text) = item
            let free = original.freeSpace(around: block.rect, on: style.back, noise: style.noise, avoiding: drawn)
            // ponytail: one weight; bold headings would need the thickness of the strokes.
            let h = style.height, isOneLine = block.lines.count == 1
            let isCentered = isOneLine ? free.left > h * 0.3 && abs(free.left - free.right) < h * 0.6
                : block.lines.map(\.minX).max()! - block.lines.map(\.minX).min()! > h * 0.5
            let isRight = !isCentered && isOneLine && free.right < h && free.left > h * 2 // a form label, a link in the corner
            let left = isCentered ? min(free.left, free.right) : isRight ? free.left : 0
            let right = isCentered ? left : free.right
            let wide = CGRect(x: block.rect.minX - left, y: block.rect.minY, width: block.rect.width + left + right, height: block.rect.height)
            func taller(_ rect: CGRect) -> CGRect { CGRect(origin: rect.origin, size: CGSize(width: rect.width, height: rect.height + free.below)) }

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = isCentered ? .center : isRight ? .right : .left
            paragraph.lineBreakMode = .byWordWrapping
            func styled(_ size: CGFloat) -> NSAttributedString {
                NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: style.ink, .paragraphStyle: paragraph])
            }
            func size(of string: NSAttributedString, in width: CGFloat) -> CGSize {
                string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading]).size
            }
            // The original size in the original place if possible; then wider, smaller and lower, in that order.
            let fullSize = h * 0.8
            var best = (string: styled(max(fullSize * 0.5, 6)), rect: taller(wide))
            search: for area in [[block.rect, wide], [taller(block.rect), taller(wide)]] {
                for scale in [1, 0.92, 0.85, 0.78, 0.7, 0.62] {
                    for rect in area {
                        let string = styled(fullSize * scale), needed = size(of: string, in: rect.width)
                        let staysOneLine = !isOneLine || area[0] != block.rect || needed.height < fullSize * scale * 1.8
                        if staysOneLine, needed.height <= rect.height + h * 0.35, needed.width <= rect.width + 1 {
                            best = (string, rect)
                            break search
                        }
                    }
                }
            }
            let needed = size(of: best.string, in: best.rect.width)
            var target = best.rect
            // One line stands in the middle of the old one; more start at the top.
            if needed.height < block.rect.height + 1 || isOneLine && needed.height <= block.rect.height + h * 0.35 {
                target.origin.y = block.rect.minY + max((isOneLine ? block.rect.height - needed.height : 0) / 2, -h * 0.2)
            }
            target.size.height = max(target.height, needed.height)
            best.string.draw(with: target, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine])
            drawn.append(CGRect(origin: target.origin, size: CGSize(width: target.width, height: needed.height)))
        }
        guard let output = result.context.makeImage() else { throw DrawingError() }
        return output
    }
}

/// The pixels of a picture, 8 bits each for red, green, blue and alpha, first row on top.
private final class Bitmap {
    typealias Pixel = SIMD3<Int32>
    let context: CGContext
    let width: Int, height: Int
    private let space: CGColorSpace
    private let bytes: UnsafeMutablePointer<UInt8>

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        self.context = context
        bytes = data.assumingMemoryBound(to: UInt8.self)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private func pixel(_ x: Int, _ y: Int) -> Pixel {
        let p = bytes + y * context.bytesPerRow + x * 4
        return Pixel(Int32(p[0]), Int32(p[1]), Int32(p[2]))
    }

    private func distance(_ a: Pixel, _ b: Pixel) -> Int32 {
        let d = a &- b
        return max(abs(d.x), abs(d.y), abs(d.z))
    }

    private func color(_ p: Pixel) -> NSColor {
        CGColor(colorSpace: space, components: [CGFloat(p.x) / 255, CGFloat(p.y) / 255, CGFloat(p.z) / 255, 1]).flatMap(NSColor.init(cgColor:)) ?? .black
    }

    private func clamp(_ rect: CGRect) -> (x: Range<Int>, y: Range<Int>) {
        let x0 = min(max(Int(rect.minX), 0), width), y0 = min(max(Int(rect.minY), 0), height)
        return (x0..<min(max(Int(rect.maxX.rounded(.up)), x0), width), y0..<min(max(Int(rect.maxY.rounded(.up)), y0), height))
    }

    /// The most common color on the edge just outside the text, and how much it varies there (paper, a photo, JPEG).
    func background(around rect: CGRect) -> (color: Pixel, noise: Int32) {
        let (xs, ys) = clamp(rect.insetBy(dx: -2, dy: -2))
        guard let left = xs.first, let right = xs.last, let top = ys.first, let bottom = ys.last else { return (Pixel(repeating: 255), 0) }
        var groups: [Pixel: (sum: Pixel, count: Int32)] = [:]
        func add(_ p: Pixel) {
            let old = groups[p &>> 4] ?? (Pixel(), 0)
            groups[p &>> 4] = (old.sum &+ p, old.count + 1)
        }
        for x in xs { add(pixel(x, top)); add(pixel(x, bottom)) }
        for y in ys { add(pixel(left, y)); add(pixel(right, y)) }
        guard let most = groups.values.max(by: { $0.count < $1.count }) else { return (Pixel(repeating: 255), 0) }
        let color = Pixel(most.sum.x / most.count, most.sum.y / most.count, most.sum.z / most.count)
        let distances = xs.flatMap { [distance(pixel($0, top), color), distance(pixel($0, bottom), color)] }.sorted()
        return (color, distances[distances.count * 4 / 5])
    }

    /// The color of the letters: the pixels that differ most from the background.
    func ink(in lines: [CGRect], on back: Pixel) -> NSColor {
        var far: Int32 = 0
        func each(_ body: (Pixel) -> Void) {
            for (xs, ys) in lines.map(clamp) { for y in ys { for x in xs { body(pixel(x, y)) } } }
        }
        each { far = max(far, distance($0, back)) }
        guard far > 40 else { return color(back.x + back.y + back.z > 382 ? Pixel() : Pixel(repeating: 255)) }
        var sum = Pixel(), count: Int32 = 0
        each { if distance($0, back) * 10 >= far * 8 { sum = sum &+ $0; count += 1 } }
        return color(Pixel(sum.x / count, sum.y / count, sum.z / count))
    }

    func fill(_ rect: CGRect, _ p: Pixel) {
        context.setFillColor(color(p).cgColor)
        context.fill(CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
    }

    /// How far the plain background goes on to the left, right and below, less a small margin. Other text, a button's
    /// edge or an icon ends it, and so does a translation that was drawn before.
    func freeSpace(around rect: CGRect, on back: Pixel, noise: Int32, avoiding drawn: [CGRect]) -> (left: CGFloat, right: CGFloat, below: CGFloat) {
        let (xs, ys) = clamp(rect.insetBy(dx: -2, dy: -2))
        let limit = min(noise * 2 + 4, 24) // a button can be hardly darker than the page
        func isPlain(_ x: Int, _ y: Int) -> Bool { distance(pixel(x, y), back) <= limit && !drawn.contains { $0.contains(CGPoint(x: x, y: y)) } }
        var left = xs.lowerBound, right = xs.upperBound, bottom = ys.upperBound
        while left > 0, ys.allSatisfy({ isPlain(left - 1, $0) }) { left -= 1 }
        while right < width, ys.allSatisfy({ isPlain(right, $0) }) { right += 1 }
        while bottom < height, xs.allSatisfy({ isPlain($0, bottom) }) { bottom += 1 }
        let margin = max(rect.height * 0.2, 4)
        return (max(rect.minX - CGFloat(left) - margin, 0), max(CGFloat(right) - rect.maxX - margin, 0), max(CGFloat(bottom) - rect.maxY - margin, 0))
    }
}

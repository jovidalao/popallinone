import AppKit
import NaturalLanguage
import PopAllInOneVisionWire

/// Decides which text a highlighter stroke means. A hand-drawn line is rarely where the text is: it wobbles, starts a bit
/// late, sits between two lines. So the stroke first chooses lines, then words on them, instead of collecting every
/// character within reach of the brush. Pure geometry on recognized lines: image pixels, top-left origin.
enum StrokeTextPicker {
    /// One line of text in one column.
    struct Row: Sendable {
        var characters: [Character]
        var rects: [CGRect]
        /// Median character height and position: Vision's own line boxes are up to 40% too tall.
        var box: CGRect
        /// Index ranges into `characters`; punctuation and spaces belong to no word.
        var words: [Range<Int>] = []
        var height: CGFloat { box.height }
    }

    struct Pick: Equatable, Sendable {
        var text = ""
        /// One rect per row, in reading order.
        var rects: [CGRect] = []
        var start = Caret(row: 0, index: 0)
        var end = Caret(row: 0, index: 0)
    }

    /// A place between two characters: either end of a pick, for dragging.
    struct Caret: Equatable, Sendable {
        var row: Int
        var index: Int
    }

    // MARK: - Rows

    static func rows(_ lines: [VisionHelperReply.Line], imageSize size: CGSize) -> [Row] {
        var rows: [Row] = []
        for piece in lines.compactMap({ row($0, size) }).sorted(by: { $0.box.minX < $1.box.minX }) {
            // Vision splits a line at links, code spans and the like; put those pieces together again. Columns stay apart.
            let i = rows.firstIndex {
                let em = min($0.height, piece.height), gap = piece.box.minX - $0.box.maxX
                return abs($0.box.midY - piece.box.midY) <= em * 0.5 && gap > -em * 0.3 && gap <= em
            }
            guard let i else { rows.append(piece); continue }
            let em = min(rows[i].height, piece.height), gap = piece.box.minX - rows[i].box.maxX
            if let a = rows[i].characters.last, let b = piece.characters.first, !a.isWhitespace, !b.isWhitespace,
               gap > em * 0.6 || (gap > em * 0.18 && (isASCIIWord(a) || isASCIIWord(b))) {
                rows[i].characters.append(" ")
                rows[i].rects.append(CGRect(x: rows[i].box.maxX, y: piece.box.minY, width: max(gap, 0), height: em))
            }
            rows[i].characters += piece.characters
            rows[i].rects += piece.rects
            rows[i].box = rows[i].box.union(piece.box)
        }
        return rows.map { row in
            var row = row
            row.words = words(row.characters)
            return row
        }.sorted { $0.box.midY < $1.box.midY }
    }

    private static func row(_ line: VisionHelperReply.Line, _ size: CGSize) -> Row? {
        let characters = Array(line.text)
        func pixels(_ b: CGRect) -> CGRect {
            CGRect(x: b.minX * size.width, y: (1 - b.maxY) * size.height, width: b.width * size.width, height: b.height * size.height)
        }
        let lineBox = pixels(line.box)
        guard characters.contains(where: { !$0.isWhitespace }), lineBox.width > 0, lineBox.height > 0 else { return nil }
        let boxes = characters.indices.map { i -> CGRect? in
            guard i < line.characterBoxes.count, let b = line.characterBoxes[i], b.width > 0.0001 else { return nil }
            return pixels(b)
        }
        // In Latin text Vision gives every character the box of its whole word (a URL is one word), and none to spaces.
        // Share the box out by typical glyph widths; a space takes the gap between its neighbours.
        var rects: [CGRect] = [], i = 0
        while i < characters.count {
            var j = i + 1
            while j < characters.count, boxes[j] == boxes[i] { j += 1 }
            let start = rects.last?.maxX ?? lineBox.minX
            let box = boxes[i] ?? CGRect(
                x: start, y: lineBox.minY, width: max((boxes[j...].lazy.compactMap { $0 }.first?.minX ?? lineBox.maxX) - start, 0), height: lineBox.height
            )
            let typeset = CTLineCreateWithAttributedString(NSAttributedString(
                string: String(characters[i..<j]), attributes: [.font: NSFont.systemFont(ofSize: 12)]
            ))
            let total = CTLineGetTypographicBounds(typeset, nil, nil, nil)
            var offset = 0, x = box.minX
            for k in i..<j {
                offset += String(characters[k]).utf16.count
                let end = k == j - 1 || total <= 0 ? box.maxX : box.minX + box.width * CTLineGetOffsetForStringIndex(typeset, offset, nil) / total
                rects.append(CGRect(x: x, y: box.minY, width: max(end - x, 0), height: box.height))
                x = end
            }
            i = j
        }
        let real = zip(characters, rects).filter { !$0.0.isWhitespace }.map(\.1)
        let height = real.map(\.height).sorted()[real.count / 2], midY = real.map(\.midY).sorted()[real.count / 2]
        return Row(
            characters: characters, rects: rects,
            box: CGRect(x: real[0].minX, y: midY - height / 2, width: max(real[real.count - 1].maxX - real[0].minX, 1), height: height)
        )
    }

    private static func words(_ characters: [Character]) -> [Range<Int>] {
        let text = String(characters)
        var position: [String.Index: Int] = [text.endIndex: characters.count]
        for (n, i) in text.indices.enumerated() { position[i] = n }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap {
            guard let a = position[$0.lowerBound], let b = position[$0.upperBound], a < b else { return nil }
            return a..<b
        }
    }

    // MARK: - Picking

    /// `exact`: take the characters under the stroke and nothing more, for an end the user has moved by hand.
    static func pick(_ rows: [Row], stroke: [CGPoint], brushRadius: CGFloat, exact: Bool = false) -> Pick {
        guard stroke.count >= 2, !rows.isEmpty else { return Pick() }
        let spans = loopSpans(rows, stroke, brushRadius) ?? strokeSpans(rows, stroke, brushRadius)
        return result(rows, spans.compactMap { i, span in
            characters(of: rows[i], from: span.lowerBound, to: span.upperBound, exact: exact).map { (i, $0) }
        })
    }

    private static func result(_ rows: [Row], _ parts: [(row: Int, range: Range<Int>)]) -> Pick {
        guard !parts.isEmpty else { return Pick() }
        // Columns side by side read as one line, left to right.
        var lines: [[(row: Int, range: Range<Int>)]] = []
        for part in parts.sorted(by: { rows[$0.row].box.midY < rows[$1.row].box.midY }) {
            if let first = lines.last?.first, sameLine(rows[first.row], rows[part.row]) {
                lines[lines.count - 1].append(part)
            } else {
                lines.append([part])
            }
        }
        lines = lines.map { $0.sorted { rows[$0.row].box.minX < rows[$1.row].box.minX } }
        let ordered = Array(lines.joined()), first = ordered[0], last = ordered[ordered.count - 1]
        return Pick(
            text: lines.map { $0.map { String(rows[$0.row].characters[$0.range]) }.joined(separator: " ") }.joined(separator: "\n"),
            rects: ordered.map { part in
                let row = rows[part.row], x = row.rects[part.range.lowerBound].minX
                return CGRect(x: x, y: row.box.minY, width: row.rects[part.range.upperBound - 1].maxX - x, height: row.height)
            },
            start: Caret(row: first.row, index: first.range.lowerBound), end: Caret(row: last.row, index: last.range.upperBound)
        )
    }

    // MARK: - Adjusting an end by hand

    /// The gap between characters nearest to `p`.
    static func caret(at p: CGPoint, in rows: [Row]) -> Caret? {
        func distance(_ i: Int) -> CGFloat {
            let box = rows[i].box
            return max(box.minX - p.x, p.x - box.maxX, 0) + max(box.minY - p.y, p.y - box.maxY, 0) * 3
        }
        guard let row = rows.indices.min(by: { distance($0) < distance($1) }) else { return nil }
        return Caret(row: row, index: rows[row].rects.filter { $0.midX < p.x }.count)
    }

    /// Everything between two places in reading order, whichever comes first, character by character.
    static func pick(_ rows: [Row], from a: Caret, to b: Caret) -> Pick {
        func x(_ c: Caret) -> CGFloat { c.index < rows[c.row].rects.count ? rows[c.row].rects[c.index].minX : rows[c.row].box.maxX }
        let boxA = rows[a.row].box, boxB = rows[b.row].box
        var spans: [Int: ClosedRange<CGFloat>] = [:]
        if sameLine(rows[a.row], rows[b.row]) {
            let from = min(x(a), x(b)), to = max(x(a), x(b))
            for i in rows.indices where sameLine(rows[a.row], rows[i]) {
                let lower = max(from, rows[i].box.minX), upper = min(to, rows[i].box.maxX)
                if lower < upper { spans[i] = lower...upper }
            }
        } else {
            flow(rows, CGPoint(x: x(a), y: boxA.midY), CGPoint(x: x(b), y: boxB.midY), a.row, b.row) { if $1 < $2 { spans[$0] = $1...$2 } }
        }
        return result(rows, spans.compactMap { i, span in
            // Only whole characters: a caret on a character's edge must not pick up its neighbour.
            let on = rows[i].rects.indices.filter {
                !rows[i].characters[$0].isWhitespace && span.contains(rows[i].rects[$0].midX)
            }
            guard let first = on.first, let last = on.last else { return nil }
            return (i, first..<(last + 1))
        })
    }

    /// A closed loop means the text inside it.
    private static func loopSpans(_ rows: [Row], _ stroke: [CGPoint], _ radius: CGFloat) -> [Int: ClosedRange<CGFloat>]? {
        let points = stroke.map { CGPoint(x: $0.x * 13 / radius, y: $0.y * 13 / radius) } // the classifier's limits are in points
        guard StrokeClassifier.classify(points: points, invocationMode: .smart).gesture == .lasso else { return nil }
        let path = CGMutablePath()
        path.addLines(between: stroke)
        path.closeSubpath()
        var spans: [Int: ClosedRange<CGFloat>] = [:]
        for (i, row) in rows.enumerated() {
            let inside = row.rects.filter { path.contains(CGPoint(x: $0.midX, y: row.box.midY)) }
            if let a = inside.first, let b = inside.last, a.minX <= b.maxX { spans[i] = a.minX...b.maxX }
        }
        return spans
    }

    /// Which part of which rows the stroke is meant for, before words are considered.
    private static func strokeSpans(_ rows: [Row], _ stroke: [CGPoint], _ radius: CGFloat) -> [Int: ClosedRange<CGFloat>] {
        var spans: [Int: ClosedRange<CGFloat>] = [:]
        func add(_ i: Int, _ a: CGFloat, _ b: CGFloat) {
            guard a <= b else { return }
            spans[i] = min(a, spans[i]?.lowerBound ?? a)...max(b, spans[i]?.upperBound ?? b)
        }
        let points = StrokeClassifier.densifyStroke(stroke, maxStep: radius * 0.3)
        let owners = points.map { owner(of: $0, in: rows, radius) }
        let height = Dictionary(grouping: owners.compactMap { $0 }, by: { $0 }).max { $0.value.count < $1.value.count }
            .map { rows[$0.key].height } ?? radius

        let passes = passes(points, turn: max(height * 0.6, radius * 0.5))
        let mains = passes.map { mainRows(rows, owners[$0]) }
        var slanted: [(pass: Range<Int>, from: Int, to: Int)] = []
        for (k, pass) in passes.enumerated() {
            let a = points[pass.lowerBound], b = points[pass.upperBound - 1]
            let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
            // The pen often starts or stops past the end of a line, so the first and last row it met count.
            let met = owners[pass].compactMap { $0 }
            if dy > height * 1.2, dy > dx * 1.5 {
                // Down along or through a paragraph: these lines, whole.
                let inReach = rows.indices.filter {
                    min(rows[$0].box.maxY, max(a.y, b.y)) - max(rows[$0].box.minY, min(a.y, b.y)) > rows[$0].height * 0.4
                }
                let x = (a.x + b.x) / 2
                func away(_ i: Int) -> CGFloat { max(rows[i].box.minX - x, x - rows[i].box.maxX, 0) }
                if let nearest = inReach.map(away).min(), nearest <= height * 2.5 {
                    for i in inReach where away(i) <= nearest + height * 2.5 { add(i, rows[i].box.minX, rows[i].box.maxX) }
                }
            } else if k > 0, k < passes.count - 1, let last = mains[k - 1].first, let next = mains[k + 1].first, last != next, dy > height * 0.5 {
                slanted.append((pass, last, next)) // the way back to the start of the next line
            } else if let from = met.first, let to = met.last, from != to,
                      dy > max(height * 0.8, dx * 0.12) || (passes.count > 1 && met.filter { $0 == mains[k].first }.count < met.count * 4 / 5) {
                slanted.append((pass, from, to))
            } else {
                for i in mains[k] { add(i, points[pass].map(\.x).min()!, points[pass].map(\.x).max()!) }
            }
        }
        let steady = !spans.isEmpty
        for (pass, from, to) in slanted {
            guard steady else { flow(rows, points[pass.lowerBound], points[pass.upperBound - 1], from, to, add); continue }
            // Beside lines that were marked properly, only the way between them, unless a line has nothing else.
            for i in mainRows(rows, owners[pass]) where spans[i] == nil {
                let on = pass.filter { owners[$0] == i }.map { points[$0].x }
                add(i, on.min()!, on.max()!)
            }
        }

        // Several lines painted: nobody stops exactly where a line ends.
        let painted = spans.keys.sorted { rows[$0].box.midY < rows[$1].box.midY }
        for i in painted {
            let row = rows[i], span = spans[i]!
            let below = painted.contains { rows[$0].box.midY > row.box.maxY && sameColumn(rows[$0], row) }
            let above = painted.contains { rows[$0].box.midY < row.box.minY && sameColumn(rows[$0], row) }
            if below, row.box.maxX - span.upperBound < row.height * 2.5 { add(i, span.lowerBound, row.box.maxX) }
            if above, span.lowerBound - row.box.minX < row.height * 2.5 { add(i, row.box.minX, span.upperBound) }
        }
        return spans
    }

    /// From one line to another in one go, like dragging a text selection.
    private static func flow(
        _ rows: [Row], _ a: CGPoint, _ b: CGPoint, _ rowA: Int, _ rowB: Int, _ add: (Int, CGFloat, CGFloat) -> Void
    ) {
        let down = rows[rowA].box.midY <= rows[rowB].box.midY
        let (top, start, bottom, end) = down ? (rowA, a.x, rowB, b.x) : (rowB, b.x, rowA, a.x)
        add(top, start, max(rows[top].box.maxX, start))
        add(bottom, min(rows[bottom].box.minX, end), end)
        // The rest of the first line and the beginning of the last can be pieces of their own, like labels in a row. A wide
        // gap is the next column.
        var column = rows[top].box.union(rows[bottom].box)
        let sorted = rows.indices.sorted { rows[$0].box.minX < rows[$1].box.minX }
        var edge = rows[top].box
        for i in sorted where i != top && sameLine(rows[i], rows[top]) && rows[i].box.midX > edge.midX {
            guard rows[i].box.minX - edge.maxX < rows[top].height * 2.5 else { break }
            edge = rows[i].box
            add(i, edge.minX, edge.maxX)
            column = column.union(edge)
        }
        edge = rows[bottom].box
        for i in sorted.reversed() where i != bottom && sameLine(rows[i], rows[bottom]) && rows[i].box.midX < edge.midX {
            guard edge.minX - rows[i].box.maxX < rows[bottom].height * 2.5 else { break }
            edge = rows[i].box
            add(i, edge.minX, edge.maxX)
            column = column.union(edge)
        }
        for i in rows.indices where rows[i].box.midY > rows[top].box.midY && rows[i].box.midY < rows[bottom].box.midY
            && !sameLine(rows[i], rows[top]) && !sameLine(rows[i], rows[bottom]) {
            let box = rows[i].box
            if min(box.maxX, column.maxX) - max(box.minX, column.minX) > box.width * 0.5 { add(i, box.minX, box.maxX) }
        }
    }

    private static func sameLine(_ a: Row, _ b: Row) -> Bool {
        abs(a.box.midY - b.box.midY) <= min(a.height, b.height) * 0.58
    }

    private static func sameColumn(_ a: Row, _ b: Row) -> Bool {
        min(a.box.maxX, b.box.maxX) - max(a.box.minX, b.box.minX) > 0
    }

    /// The row a pen position is about. Lines are drawn through text or under it, hardly ever over it: between two lines the
    /// upper one is meant, and so is it just inside the top edge of the lower one.
    private static func owner(of p: CGPoint, in rows: [Row], _ radius: CGFloat) -> Int? {
        var best: (cost: CGFloat, middle: CGFloat, row: Int)?
        for (i, row) in rows.enumerated() {
            let h = row.height, box = row.box
            guard p.x >= box.minX - h * 0.5, p.x <= box.maxX + h * 0.5 else { continue }
            let top = box.minY + h * 0.15, cost: CGFloat
            if p.y > box.maxY {
                cost = p.y - box.maxY
                guard cost <= max(h, radius * 1.5) else { continue }
            } else {
                cost = max(top - p.y, 0) * 3
                guard top - p.y <= max(h * 0.5, radius) else { continue }
            }
            let middle = abs(p.y - box.midY)
            if best.map({ (cost, middle) < ($0.cost, $0.middle) }) ?? true { best = (cost, middle, i) }
        }
        return best?.row
    }

    /// The rows most of a pass is on: one per column, so drifting onto the next line does not add that line.
    private static func mainRows(_ rows: [Row], _ owners: ArraySlice<Int?>) -> [Int] {
        let votes = Dictionary(grouping: owners.compactMap { $0 }, by: { $0 }).mapValues(\.count)
        var kept: [Int] = []
        for i in votes.keys.sorted(by: { (votes[$0]!, $1) > (votes[$1]!, $0) }) where !kept.contains(where: { sameColumn(rows[$0], rows[i]) }) {
            kept.append(i)
        }
        return kept
    }

    /// Splits the stroke where the pen turns back left or right.
    private static func passes(_ points: [CGPoint], turn: CGFloat) -> [Range<Int>] {
        var out: [Range<Int>] = [], start = 0, extreme = 0
        var direction: CGFloat = 0
        for i in points.indices {
            let moved = points[i].x - points[extreme].x
            if direction == 0 {
                if abs(moved) >= turn { direction = moved > 0 ? 1 : -1; extreme = i }
            } else if moved * direction >= 0 {
                extreme = i
            } else if abs(moved) >= turn {
                out.append(start..<(extreme + 1))
                start = extreme
                extreme = i
                direction = -direction
            }
        }
        out.append(start..<points.count)
        return out
    }

    // MARK: - Words

    /// The characters meant by a stroke from `x0` to `x1` on `row`: whole words, even when the pen started late or stopped early.
    private static func characters(of row: Row, from x0: CGFloat, to x1: CGFloat, exact: Bool) -> Range<Int>? {
        func inked(_ i: Int) -> CGFloat { max(0, min(row.rects[i].maxX, x1) - max(row.rects[i].minX, x0)) }
        func share(_ i: Int) -> CGFloat { inked(i) / max(row.rects[i].width, 0.1) }
        var picked: [Int] = []
        if exact {
            picked = row.characters.indices.filter { share($0) >= 0.5 }
        } else {
            var inWord = Set<Int>()
            for word in row.words {
                inWord.formUnion(word)
                let ink = word.reduce(0) { $0 + inked($1) }, width = word.reduce(0) { $0 + row.rects[$1].width }
                if isIdeographic(row.characters[word.lowerBound]) {
                    // Wide characters are easy to aim at: only one the pen touched completes its word.
                    picked += word.filter { share($0) >= 0.5 || (share($0) > 0.1 && ink >= width * 0.5) }
                } else if ink >= width * 0.5 || ink >= row.height * 1.6 {
                    picked += word
                }
            }
            picked += row.characters.indices.filter {
                guard !inWord.contains($0) else { return false }
                let c = row.characters[$0]
                if c.isSymbol || c == "#" || c == "@" { return share($0) > 0.1 } // $5, @name: part of what follows
                // A narrow comma or bracket next to a word is hit by accident.
                return share($0) >= (row.rects[$0].width < row.height * 0.6 ? 0.95 : 0.5)
            }
        }
        picked.removeAll { row.characters[$0].isWhitespace }
        if picked.isEmpty, let most = row.characters.indices.filter({ !row.characters[$0].isWhitespace }).max(by: { inked($0) < inked($1) }), inked(most) > 0 {
            let word = exact || isIdeographic(row.characters[most]) ? nil : row.words.first { $0.contains(most) }
            return word ?? most..<(most + 1)
        }
        guard let first = picked.min(), let last = picked.max() else { return nil }
        return first..<(last + 1)
    }

    /// Chinese characters and kana: as wide as the line is high, words without spaces.
    private static func isIdeographic(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value) } ?? false
    }

    private static func isASCIIWord(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
}

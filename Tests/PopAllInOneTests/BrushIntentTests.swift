import XCTest
import AppKit
import CoreText
import NaturalLanguage
@testable import PopAllInOneCore
import PopAllInOneVisionWire

/// What a hand-drawn line takes: strokes over pages whose glyph positions are known.
final class BrushIntentTests: XCTestCase {
    /// A page in points, top-left origin.
    private struct Page {
        var lines: [String], font: NSFont, pitch: CGFloat
        var size = CGSize(width: 900, height: 240)
        var dark = false
        static let origin = CGPoint(x: 90, y: 60)

        func typeset(_ i: Int) -> CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: lines[i], attributes: [.font: font, .foregroundColor: dark ? NSColor(white: 0.9, alpha: 1) : .black]))
        }
        func baseline(_ i: Int) -> CGFloat { Self.origin.y + pitch * CGFloat(i) + (pitch + font.ascender + font.descender) / 2 }
        func middle(_ i: Int) -> CGFloat { baseline(i) - font.xHeight / 2 }
        func x(_ i: Int, _ character: Int) -> CGFloat { Self.origin.x + CTLineGetOffsetForStringIndex(typeset(i), character, nil) }
        func span(_ i: Int, _ text: String) -> (CGFloat, CGFloat) {
            let r = (lines[i] as NSString).range(of: text)
            return (x(i, r.location), x(i, NSMaxRange(r)))
        }
        func words(_ i: Int) -> [NSRange] {
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = lines[i]
            return tokenizer.tokens(for: lines[i].startIndex..<lines[i].endIndex).map { NSRange($0, in: lines[i]) }
        }
        func image(scale: CGFloat = 2) throws -> CGImage {
            let ctx = try XCTUnwrap(CGContext(
                data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            ctx.setFillColor(CGColor(gray: dark ? 0.12 : 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
            ctx.scaleBy(x: scale, y: scale)
            for i in lines.indices {
                ctx.textPosition = CGPoint(x: Self.origin.x, y: size.height - baseline(i))
                CTLineDraw(typeset(i), ctx)
            }
            return try XCTUnwrap(ctx.makeImage())
        }
        /// As Vision would report the page if it never misread a character: boxes per character in Chinese, per word in English.
        func perfectRows() -> [StrokeTextPicker.Row] {
            func box(_ x0: CGFloat, _ x1: CGFloat, _ i: Int) -> CGRect {
                let top = baseline(i) - font.capHeight - 1, bottom = baseline(i) + 3
                return CGRect(x: x0 / size.width, y: 1 - bottom / size.height, width: (x1 - x0) / size.width, height: (bottom - top) / size.height)
            }
            let lines = self.lines.indices.map { i -> VisionHelperReply.Line in
                let text = self.lines[i], spaced = text.contains(" ")
                let characters: [CGRect?] = text.indices.map { c in
                    if text[c] == " " { return .zero }
                    let word = spaced
                        ? (text[..<c].lastIndex(of: " ").map(text.index(after:)) ?? text.startIndex)..<(text[c...].firstIndex(of: " ") ?? text.endIndex)
                        : c..<text.index(after: c)
                    let range = NSRange(word, in: text)
                    return box(x(i, range.location), x(i, NSMaxRange(range)), i)
                }
                return .init(text: text, box: box(Self.origin.x, x(i, text.utf16.count), i), characterBoxes: characters)
            }
            return StrokeTextPicker.rows(lines, imageSize: CGSize(width: size.width * 2, height: size.height * 2))
        }
        /// Read by the real Vision helper.
        func rows(scale: CGFloat = 2) throws -> [StrokeTextPicker.Row] {
            let image = try image(scale: scale)
            return try VisionOCRService.rows(
                in: image, region: CGRect(x: 0, y: 0, width: image.width, height: image.height), brushRadius: 13 * scale,
                languages: ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"], accurate: true
            )
        }
    }

    private static let english = Page(lines: [
        "Good tools disappear while you work, and you only notice them",
        "when something goes wrong. A highlighter should mark the words",
        "you meant, not every letter that happened to sit under the pen,",
        "because nobody draws a perfectly straight line with a mouse.",
        "Visit the project website for details about the next release."
    ], font: .systemFont(ofSize: 13), pitch: 18)
    private static let chinese = Page(lines: [
        "今天天气很好，我们一起去公园看樱花，顺便买一些水果回家。",
        "他说这个项目现在完成了大部分工作，剩下的只是测试和发布。",
        "如果你在屏幕上划一条线，软件应该明白你想要的是哪几个字。",
        "很多人用鼠标画线的时候手会抖，所以不能要求每一笔都很直。",
        "最后请把会议记录发给所有同事，并且提醒大家明天上午开会。"
    ], font: NSFont(name: "PingFangSC-Regular", size: 15)!, pitch: 26)
    private static let mixed = Page(lines: [
        "Open https://github.com/apple/swift-collections for source",
        "下载 Swift 6.2 之后运行 build.sh，再打开 Xcode 看看。",
        "price is $1,299.00 (incl. GST), well-known don't"
    ], font: .systemFont(ofSize: 15), pitch: 24)

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            var x = state
            x ^= x >> 33
            x = x &* 0xff51_afd7_ed55_8ccd
            return x ^ (x >> 33)
        }
    }

    private func pick(_ rows: [StrokeTextPicker.Row], _ stroke: [CGPoint], exact: Bool = false) -> String {
        StrokeTextPicker.pick(rows, stroke: stroke.map { CGPoint(x: $0.x * 2, y: $0.y * 2) }, brushRadius: 26, exact: exact).text
    }

    private func line(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] { StrokeClassifier.densifyStroke([a, b]) }

    private func across(_ page: Page, _ i: Int, _ text: String, late: CGFloat = 2, early: CGFloat = 2, down: CGFloat = 0) -> [CGPoint] {
        let (a, b) = page.span(i, text)
        return line(CGPoint(x: a + late, y: page.middle(i) + down), CGPoint(x: b - early, y: page.middle(i) + down))
    }

    /// Shaky strokes on closely set lines, through the text, under it, back and forth, over several lines. Before
    /// `StrokeTextPicker` most of them also took words of the lines above and below.
    func testShakyStrokesTakeTheWordsTheyWereMeantFor() throws {
        var g = Random(state: 7)
        func r(_ a: CGFloat) -> CGFloat { CGFloat.random(in: -a...a, using: &g) }
        func hand(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            let n = max(6, Int(hypot(b.x - a.x, b.y - a.y) / 6)), phase = r(3), waves = 1 + abs(r(1.5))
            return (0...n).map { i in
                let t = CGFloat(i) / CGFloat(n)
                return CGPoint(x: a.x + (b.x - a.x) * t + r(0.5), y: a.y + (b.y - a.y) * t + sin(t * .pi * waves + phase) * 2 + r(0.4))
            }
        }
        func bare(_ s: String) -> String { s.filter { !$0.isWhitespace && !$0.isPunctuation } }
        for page in [Self.english, Self.chinese] {
            let rows = page.perfectRows()
            var right: [String: Int] = [:], total: [String: Int] = [:]
            func check(_ kind: String, _ want: String, _ stroke: [CGPoint]) {
                total[kind, default: 0] += 1
                if bare(pick(rows, stroke)) == bare(want) { right[kind, default: 0] += 1 }
                XCTAssertEqual(StrokeClassifier.classify(points: StrokeClassifier.densifyStroke(stroke, maxStep: 5), invocationMode: .smart).gesture, .highlighter, kind)
            }
            for _ in 0..<40 {
                let i = Int.random(in: 0..<5, using: &g), words = page.words(i)
                let a = Int.random(in: 0..<words.count, using: &g), b = min(words.count - 1, a + Int.random(in: 0...3, using: &g))
                let want = (page.lines[i] as NSString).substring(with: NSRange(location: words[a].location, length: NSMaxRange(words[b]) - words[a].location))
                let x0 = page.x(i, words[a].location), x1 = page.x(i, NSMaxRange(words[b]))
                let slip = min(5, min(page.x(i, NSMaxRange(words[a])) - x0, x1 - page.x(i, words[b].location)) * 0.35)
                func run(_ y: CGFloat, _ tilt: CGFloat) -> [CGPoint] { hand(CGPoint(x: x0 + r(slip), y: y + r(tilt)), CGPoint(x: x1 + r(slip), y: y + r(tilt))) }
                check("through", want, run(page.middle(i), 3))
                check("under", want, run(page.baseline(i) + 4, 1.5))
                check("back and forth", want, run(page.middle(i), 2) + run(page.middle(i), 2).reversed() + run(page.middle(i), 2))
            }
            for _ in 0..<20 {
                let i = Int.random(in: 0..<3, using: &g), j = i + Int.random(in: 1...2, using: &g)
                let from = page.words(i)[2], to = page.words(j)[4]
                let want = (page.lines[i] as NSString).substring(from: from.location) + page.lines[(i + 1)..<j].joined() + (page.lines[j] as NSString).substring(to: NSMaxRange(to))
                let start = CGPoint(x: page.x(i, from.location) + 2, y: page.middle(i)), end = CGPoint(x: page.x(j, NSMaxRange(to)) - 2, y: page.middle(j))
                var painted: [CGPoint] = []
                for k in i...j {
                    painted += hand(
                        k == i ? start : CGPoint(x: Page.origin.x + r(8), y: page.middle(k) + r(2)),
                        k == j ? end : CGPoint(x: page.x(k, page.lines[k].utf16.count) + r(10), y: page.middle(k) + r(2))
                    )
                }
                check("line by line", want, StrokeClassifier.densifyStroke(painted))
                check("beside the lines", page.lines[i...j].joined(), hand(
                    CGPoint(x: Page.origin.x - 10, y: page.middle(i) - 5), CGPoint(x: Page.origin.x - 10, y: page.middle(j) + 5)
                ))
            }
            for (kind, n) in total {
                XCTAssertGreaterThanOrEqual(Double(right[kind] ?? 0) / Double(n), 0.9, "\(kind): \(right[kind] ?? 0) of \(n)")
            }
        }
    }

    func testStrokesWithOneClearAnswer() throws {
        let page = Self.mixed, rows = try page.rows()
        // Vision has one box for the whole address.
        XCTAssertEqual(pick(rows, across(page, 0, "apple/swift")), "apple/swift")
        XCTAssertEqual(pick(rows, across(page, 0, "https://github.com/apple/swift-collections", late: 9, early: 12)), "https://github.com/apple/swift-collections")
        XCTAssertEqual(pick(rows, across(page, 0, "source", late: 14)), "source", "started late")
        XCTAssertEqual(pick(rows, across(page, 1, "build.sh", early: -2)), "build.sh", "went a little too far")
        XCTAssertEqual(pick(rows, across(page, 2, "$1,299.00")), "$1,299.00")
        XCTAssertEqual(pick(rows, across(page, 2, "known", late: 14, early: 14)), "known", "a dash on the word")
        XCTAssertEqual(pick(rows, across(page, 1, "载")), "载", "one character of a word")
        XCTAssertEqual(pick(rows, across(page, 2, "well-known").reversed()), "well-known", "right to left")
        XCTAssertEqual(pick(rows, line(CGPoint(x: 650, y: 80), CGPoint(x: 800, y: 80))), "", "beside the text")
        XCTAssertEqual(pick(rows, line(CGPoint(x: 90, y: page.baseline(2) + 14), CGPoint(x: page.span(2, "is").1, y: page.baseline(2) + 15))), "price is", "well under the last line")
        XCTAssertEqual(pick(rows, across(page, 0, "ource"), exact: true), "ource", "exact: no whole words")
        let (a, b) = page.span(1, "之后运行")
        let loop = (0...40).map { i -> CGPoint in
            let t = CGFloat(i) / 40 * 2 * .pi
            return CGPoint(x: (a + b) / 2 + cos(t) * ((b - a) / 2 + 4), y: page.middle(1) + sin(t) * 14)
        }
        XCTAssertEqual(pick(rows, loop), "之后运行", "a loop, where circling reads text")

        let gap = String(repeating: " ", count: 40)
        let table = Page(lines: ["Apples\(gap)12.50\(gap)Fresh", "Pears\(gap)\u{2009}8.20\(gap)Ripe", "Plums\(gap)19.00\(gap)Sweet"], font: .systemFont(ofSize: 14), pitch: 26)
        let cells = try table.rows(), x = (table.span(0, "12.50").0 + table.span(0, "12.50").1) / 2
        XCTAssertEqual(pick(cells, line(CGPoint(x: x, y: table.middle(0) - 6), CGPoint(x: x, y: table.middle(2) + 6))), "12.50\n8.20\n19.00")
        XCTAssertEqual(pick(cells, line(CGPoint(x: 88, y: table.middle(1)), CGPoint(x: table.span(1, "Ripe").1, y: table.middle(1) + 3))), "Pears 8.20 Ripe")
    }

    /// On a screen without Retina, a strip of small text as wide as the window: Vision loses most of the lines in it as it is.
    func testFindsSmallTextOnAWideScreenWithoutRetina() throws {
        var page = Self.english
        page.size.width = 1500
        XCTAssertEqual(try page.rows(scale: 1).count, page.lines.count)
    }

    /// Moving an end by hand goes character by character, past where the stroke was, and onto other lines.
    func testCaretsSelectInReadingOrder() throws {
        let page = Self.chinese, rows = page.perfectRows()
        func caret(_ i: Int, _ character: Int) throws -> StrokeTextPicker.Caret {
            try XCTUnwrap(StrokeTextPicker.caret(at: CGPoint(x: page.x(i, character) * 2, y: page.middle(i) * 2), in: rows))
        }
        XCTAssertEqual(StrokeTextPicker.pick(rows, from: try caret(0, 12), to: try caret(0, 14)).text, "公园")
        XCTAssertEqual(StrokeTextPicker.pick(rows, from: try caret(0, 14), to: try caret(0, 12)).text, "公园", "ends may cross")
        XCTAssertEqual(StrokeTextPicker.pick(rows, from: try caret(0, 25), to: try caret(1, 2)).text, "回家。\n他说")
        XCTAssertEqual(StrokeTextPicker.pick(rows, from: try caret(0, 5), to: try caret(0, 5)).text, "")
    }

    /// Labels with gaps between them stay separate rows, but read and drag as one line.
    func testLabelsOnOneLineSelectLikeText() throws {
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat) -> VisionHelperReply.Line {
            let boxes = text.indices.enumerated().map { CGRect(x: (x + CGFloat($0.offset) * 24) / 1000, y: 1 - (y + 24) / 1000, width: 0.024, height: 0.024) }
            return .init(text: text, box: boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }, characterBoxes: boxes)
        }
        // Vision's boxes on one line differ by a pixel or two.
        let rows = StrokeTextPicker.rows([
            label("提问", 100, 101), label("图片", 200, 99), label("固定最右", 300, 102), label("旁边", 600, 100),
            label("收藏", 100, 200), label("链接", 200, 202), label("文字", 300, 199)
        ], imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(rows.count, 7)
        func caret(_ x: CGFloat, _ y: CGFloat) throws -> StrokeTextPicker.Caret { try XCTUnwrap(StrokeTextPicker.caret(at: CGPoint(x: x, y: y), in: rows)) }

        let whole = StrokeTextPicker.pick(rows, stroke: line(CGPoint(x: 102, y: 112), CGPoint(x: 394, y: 114)), brushRadius: 26)
        XCTAssertEqual(whole.text, "提问 图片 固定最右")
        XCTAssertEqual(try XCTUnwrap(whole.rects.last).maxX, 396, accuracy: 1)
        XCTAssertEqual(StrokeTextPicker.pick(rows, from: whole.start, to: try caret(349, 112)).text, "提问 图片 固定")
        XCTAssertEqual(StrokeTextPicker.pick(rows, from: try caret(200, 112), to: try caret(248, 212)).text, "图片 固定最右\n收藏 链接", "onto the next line, without the next column")
    }

    /// A service that reads whole pictures gets the picked text and none of its neighbours.
    func testCutOutHidesTheOtherLines() throws {
        let page = Self.chinese, image = try page.image(), rows = try page.rows()
        let caretA = StrokeTextPicker.Caret(row: 1, index: 20), caretB = StrokeTextPicker.Caret(row: 2, index: 5)
        let rects = StrokeTextPicker.pick(rows, from: caretA, to: caretB).rects
        let text = try VisionOCRService.recognizeAllText(in: try XCTUnwrap(VisionOCRService.cutOut(rects, from: image)))
        XCTAssertEqual(Set(text.split(separator: "\n").map { $0.filter { !$0.isWhitespace } }), ["只是测试和发布。", "如果你在屏"])
        XCTAssertNil(VisionOCRService.cutOut([], from: image))
    }

    // MARK: - A whole session

    /// Draw, see the words marked before the pen is lifted, lift it, drag an end, draw again. On a page instead of the
    /// screen and without a window. `BRUSH_SHOTS=<folder>` saves what it looks like.
    @MainActor
    func testSessionMarksWordsWhileDrawingAndAdjustsByCharacter() async throws {
        let screen = try XCTUnwrap(NSScreen.main).frame.size
        var page = Self.chinese
        page.size = screen
        page.dark = ProcessInfo.processInfo.environment["BRUSH_DARK"] != nil
        let controller = BrushOverlayController()
        let canvas = try XCTUnwrap(controller.beginTestSession(image: try page.image()))
        defer { controller.cancelSession() }
        var shown: [String] = [], failures: [String] = [], times: [Double] = []
        controller.onCaptureCompleted = { payload, _ in shown.append(payload.text ?? "<image>") }
        controller.onOCRAdjusted = { _, payload in shown.append(payload.text ?? "<image>") }
        controller.onCaptureError = { failures.append($0) }

        func send(_ type: NSEvent.EventType, _ p: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: p.x, y: screen.height - p.y), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
            switch type {
            case .leftMouseDown: canvas.mouseDown(with: event)
            case .leftMouseDragged: canvas.mouseDragged(with: event)
            default: canvas.mouseUp(with: event)
            }
        }
        func wait(_ what: String, _ done: () -> Bool) async throws {
            for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(done(), what)
        }
        func shoot(_ name: String) throws {
            guard let folder = ProcessInfo.processInfo.environment["BRUSH_SHOTS"] else { return }
            canvas.layoutSubtreeIfNeeded()
            controller.testStepFrames(30) // everything has arrived
            let rep = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
            canvas.cacheDisplay(in: canvas.bounds, to: rep)
            let ctx = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
            // The frozen page is a layer, which `cacheDisplay` leaves out: put it behind.
            ctx.cgContext.setBlendMode(.destinationOver)
            ctx.cgContext.draw(try page.image(), in: CGRect(x: 0, y: 0, width: rep.size.width, height: rep.size.height))
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
        }

        // Under the line, not through it, and a bit late: the words above the pen, marked before it is lifted.
        let (a, b) = page.span(2, "软件应该明白")
        let y = page.baseline(2) + 5
        try send(.leftMouseDown, CGPoint(x: a + 6, y: y))
        for x in stride(from: a + 6, through: b - 5, by: 4) { try send(.leftMouseDragged, CGPoint(x: x, y: y + sin(x / 12))) }
        try await wait("marked while drawing") { !controller.testMarks.isEmpty }
        try send(.leftMouseDragged, CGPoint(x: b - 4, y: y))
        let marks = controller.testMarks
        XCTAssertEqual(marks.count, 1)
        XCTAssertEqual(try XCTUnwrap(marks.first).minX, a, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(marks.first).maxX, b, accuracy: 3)
        try shoot("1-drawing")
        XCTAssertTrue(shown.isEmpty)

        let lifted = ContinuousClock.now
        try send(.leftMouseUp, CGPoint(x: b - 4, y: y))
        try await wait("read") { shown.count == 1 }
        times.append(Double((ContinuousClock.now - lifted).components.attoseconds) / 1e15)
        XCTAssertEqual(shown.last, "软件应该明白")
        XCTAssertEqual(controller.testMarks, marks, "what was marked is what is taken")
        try shoot("2-read")

        // The end handle, two characters further and then one line down.
        func drag(from: CGPoint, to: CGPoint) throws {
            try send(.leftMouseDown, from)
            try send(.leftMouseDragged, CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
            try send(.leftMouseDragged, to)
            try send(.leftMouseUp, to)
        }
        try drag(from: CGPoint(x: b, y: page.middle(2)), to: CGPoint(x: page.span(2, "你想").1, y: page.middle(2)))
        try await wait("extended") { shown.count == 2 }
        XCTAssertEqual(shown.last, "软件应该明白你想")
        try drag(from: CGPoint(x: page.span(2, "你想").1, y: page.middle(2)), to: CGPoint(x: page.span(3, "很多人").1, y: page.middle(3)))
        try await wait("onto the next line") { shown.count == 3 }
        XCTAssertEqual(shown.last, "软件应该明白你想要的是哪几个字。\n很多人")
        try shoot("3-extended")

        // A new stroke replaces it.
        let (c, d) = page.span(0, "公园")
        try send(.leftMouseDown, CGPoint(x: c + 3, y: page.middle(0)))
        for x in stride(from: c + 5, through: d - 3, by: 3) { try send(.leftMouseDragged, CGPoint(x: x, y: page.middle(0))) }
        try send(.leftMouseUp, CGPoint(x: d - 3, y: page.middle(0)))
        try await wait("replaced") { shown.count == 4 }
        XCTAssertEqual(shown.last, "公园")
        XCTAssertEqual(failures, [])
        print("BRUSH from lifting the pen to the text: \(times) ms")
    }
}

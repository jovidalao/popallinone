import XCTest
import AppKit
import CoreGraphics
import PopAllInOneVision
@testable import PopAllInOneCore

final class VisionHelperTests: XCTestCase {
    /// A dead, killed or failing helper must surface as an error, never as "no text / no sensitive regions".
    func testVisionHelperFailuresThrowInsteadOfEmptyResults() throws {
        XCTAssertThrowsError(try VisionHelperClient.decode(Data()))
        XCTAssertThrowsError(try VisionHelperClient.decode(Data(#"{"lines":[],"faces":[],"barcodes":[],"error":"boom"}"#.utf8)))
        XCTAssertThrowsError(try VisionHelperRunner.run(VisionHelperRequest(width: 4, height: 4), pixels: Data(count: 3)))
        XCTAssertNotNil(VisionHelperClient.executableURL, "swift test must find the helper next to the .xctest bundle")

        // Masking box: union of the matched characters; any missing box falls back to the whole line.
        let line = try JSONDecoder().decode(VisionHelperReply.Line.self, from: Data(#"""
        {"text":"ab12","box":[[0,0],[1,1]],"characterBoxes":[[[0,0],[0.25,0.25]],[[0.25,0],[0.25,0.25]],[[0.5,0],[0.25,0.25]],null]}
        """#.utf8))
        let digits = try XCTUnwrap(line.text.range(of: "b1"))
        XCTAssertEqual(SensitiveImageDetector.characterBox(of: digits, in: line), CGRect(x: 0.25, y: 0, width: 0.5, height: 0.25))
        XCTAssertNil(SensitiveImageDetector.characterBox(of: try XCTUnwrap(line.text.range(of: "12")), in: line))
    }

    /// An app still running after its bundle was replaced sends the new helper what it always sent: the first version's request, as is.
    func testRequestOfAnOlderAppIsStillRead() throws {
        let text = #"{"languages":["zh-Hans"],"accurate":true,"languageCorrection":true,"automaticLanguage":true,"characterBoxes":false}"#
        let (request, pixels) = try VisionHelperRequest.parse(Data((#"{"width":1,"height":1,"faces":false,"text":"# + text + "}\n1234").utf8))
        XCTAssertEqual(request.text?.languages, ["zh-Hans"])
        XCTAssertEqual(pixels.count, 4)
        XCTAssertNoThrow(try JSONDecoder().decode(VisionHelperRequest.Text.self, from: Data(text.utf8)), "The same options, given ahead to a prewarmed helper")
    }

    /// A helper started ahead of the stroke answers exactly like a cold one, once; an unused one is dropped.
    func testPrewarmedHelperReadsLikeAColdOne() throws {
        let image = try XCTUnwrap(Self.textImage("PopAllInOne 2026"))
        let options = VisionOCRService.strokeTextOptions(languages: ["zh-Hans", "en-US"], accurate: true)
        let cold = try VisionHelperClient.perform(text: options, on: image)
        XCTAssertTrue(cold.lines.map(\.text).joined().contains("PopAllInOne"), "\(cold.lines.map(\.text))")

        VisionHelperClient.prewarm(text: options)
        let warm = try VisionHelperClient.perform(text: options, on: image)
        XCTAssertEqual(warm.lines.map(\.text), cold.lines.map(\.text))
        XCTAssertEqual(warm.lines.map(\.characterBoxes), cold.lines.map(\.characterBoxes))

        VisionHelperClient.prewarm(text: options)
        VisionHelperClient.dropPrewarmed()
        XCTAssertEqual(try VisionHelperClient.perform(text: options, on: image).lines.map(\.text), cold.lines.map(\.text))
    }

    /// What one capture starts, all at once. Right after a build the models aren't compiled yet, and overlapping compiles fail.
    func testRecognitionsStartedTogetherAllWork() throws {
        let image = try XCTUnwrap(Self.textImage("PopAllInOne 2026"))
        let kinds = [
            VisionOCRService.strokeTextOptions(languages: ["en-US"], accurate: true), SensitiveImageDetector.textOptions,
            VisionOCRService.fullImageOptions(languages: ["zh-Hans", "ja-JP"], accurate: true, tables: true)
        ]
        let failures = NSMutableArray(), lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: kinds.count) { i in
            do { _ = try VisionHelperClient.perform(text: kinds[i], on: image) } catch { lock.withLock { failures.add("\(i): \(error)") } }
        }
        XCTAssertEqual(failures.count, 0, "\(failures)")
    }

    /// Line by line, Vision reads this column after column.
    func testTableInScreenshotKeepsItsRows() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Table recognition needs macOS 26") }
        let rows = [["产品", "Units", "收入"], ["键盘 K3", "1,204", "¥361,200"], ["鼠标 M2", "860", "¥103,200"]]
        let image = try XCTUnwrap(Self.image(width: 900, height: 420) { ctx in
            Self.draw("季度销售汇总", at: CGPoint(x: 40, y: 350), size: 30)
            for (r, row) in rows.enumerated() {
                for (c, cell) in row.enumerated() {
                    let box = CGRect(x: 40 + c * 260, y: 250 - r * 60, width: 260, height: 60)
                    ctx.stroke(box)
                    Self.draw(cell, at: CGPoint(x: box.minX + 16, y: box.minY + 16), size: 24)
                }
            }
            Self.draw("以上数据截至十二月", at: CGPoint(x: 40, y: 40), size: 24)
        })
        // Spaces between Chinese and Latin letters come and go with the recognizer.
        XCTAssertEqual(
            try VisionOCRService.recognizeAllText(in: image, tables: true).replacingOccurrences(of: " ", with: ""),
            (["季度销售汇总"] + rows.map { $0.joined(separator: "\t") } + ["以上数据截至十二月"]).joined(separator: "\n").replacingOccurrences(of: " ", with: "")
        )
    }

    /// The screenshot card gets the pixels already in memory: they must match the PNG it used to read back.
    @MainActor func testScreenshotCardImageMatchesSavedPNG() throws {
        let full = try XCTUnwrap(Self.textImage("截图 card"))
        let crop = try XCTUnwrap(full.cropping(to: CGRect(x: 20, y: 6, width: 200, height: 60)))
        let card = NSImage(cgImage: try XCTUnwrap(BrushOverlayController.standaloneImage(crop)), size: .zero)
        let saved = try XCTUnwrap(NSImage(data: try XCTUnwrap(CaptureImageCodec.encodePNGData(crop))))
        XCTAssertEqual(card.size, saved.size)
        let pixels = try [card, saved].map { image in
            VisionHelperRequest.pixels(of: try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        }
        XCTAssertEqual(pixels[0], pixels[1])
    }

    private static func textImage(_ text: String) -> CGImage? {
        image(width: 480, height: 80) { _ in draw(text, at: CGPoint(x: 24, y: 20), size: 32) }
    }

    private static func draw(_ text: String, at point: CGPoint, size: CGFloat) {
        (text as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.systemBlue])
    }

    private static func image(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage? {
        guard let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(ctx)
        return ctx.makeImage()
    }
}

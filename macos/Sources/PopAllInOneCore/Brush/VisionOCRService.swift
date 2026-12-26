import Foundation
import CoreGraphics
import AppKit
import PopAllInOneVisionWire

public struct HighlightedOCRResult {
    public let recognizedText: String
    public let croppedROIImage: CGImage
    /// Where the picked text sits, one rect per line fragment, in full-image pixels (top-left origin). Empty when unknown.
    public var matchedRects: [CGRect] = []
}

/// The stroke's region could not be cut out of the frozen frame. Callers must not fall back to the whole screen.
public struct OCRRegionError: LocalizedError {
    public var errorDescription: String? {
        L("Could not crop the highlighted region from the screen frame; please highlight again", "无法从屏幕画面裁剪涂抹区域，请重新涂抹")
    }
}

public enum VisionOCRService {
    /// What a highlighter stroke asks Vision for; `VisionHelperClient.prewarm` loads the model with the same options.
    static func strokeTextOptions(languages: [String], accurate: Bool) -> VisionHelperRequest.Text {
        .init(languages: languages, accurate: accurate, languageCorrection: true, automaticLanguage: true, characterBoxes: true)
    }

    /// The lines of text inside `region`, in full-image pixels.
    static func rows(
        in cgImage: CGImage, region: CGRect, brushRadius: CGFloat, languages: [String], accurate: Bool
    ) throws -> [StrokeTextPicker.Row] {
        let region = region.integral.intersection(CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard !region.isEmpty, let crop = cgImage.cropping(to: region) else { throw OCRRegionError() }
        // Doubled on a screen without Retina: in a wide strip of such small text Vision misses more than half of the lines.
        let input = brushRadius < 20 || crop.height < 96 ? upscaleCGImage(crop, factor: 2) ?? crop : crop
        let lines = try VisionHelperClient.perform(text: strokeTextOptions(languages: languages, accurate: accurate), on: input).lines
        return StrokeTextPicker.rows(lines, imageSize: region.size).map { row in
            var row = row
            row.box = row.box.offsetBy(dx: region.minX, dy: region.minY)
            row.rects = row.rects.map { $0.offsetBy(dx: region.minX, dy: region.minY) }
            return row
        }
    }

    /// Where to read text for a stroke: the lines around it at full length, and more below than above, where the pen goes next.
    /// ponytail: 900 pt to either side. Vision gets slower with every line and loses some beyond ~2000 pt; a longer line is cut.
    static func readingRegion(around stroke: CGRect, brushRadius r: CGFloat, yPointsUp: Bool = false) -> CGRect {
        CGRect(x: stroke.minX - r * 70, y: stroke.minY - r * (yPointsUp ? 8 : 4), width: stroke.width + r * 140, height: stroke.height + r * 12)
    }

    /// The text a highlighter stroke means (`StrokeTextPicker`). `known`: that text, when it has been worked out already.
    static func recognizeHighlightedText(
        in cgImage: CGImage,
        strokePointsInImagePixels stroke: [CGPoint],
        brushRadiusInPixels radius: CGFloat,
        languages: [String] = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"],
        accurate: Bool = true,
        exact: Bool = false,
        known: Result<StrokeTextPicker.Pick, Error>? = nil
    ) throws -> HighlightedOCRResult {
        let imageBounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        // Fail closed: never hand back the full frame as the "region" (it would become a whole-screen card).
        guard let roi = cgImage.cropping(to: StrokeClassifier.minimumUprightBoundingRect(
            for: stroke, padding: max(radius * 2.8, 72.0), clampTo: imageBounds
        ).integral) else { throw OCRRegionError() }
        let pick = try known?.get() ?? {
            let region = readingRegion(around: StrokeClassifier.minimumUprightBoundingRect(for: stroke), brushRadius: radius)
            let rows = try rows(in: cgImage, region: region, brushRadius: radius, languages: languages, accurate: accurate)
            return StrokeTextPicker.pick(rows, stroke: stroke, brushRadius: radius, exact: exact)
        }()
        return HighlightedOCRResult(recognizedText: pick.text, croppedROIImage: roi, matchedRects: pick.rects)
    }

    /// Only the picked text, the rest painted over with the colour next to it, for a service that reads whole pictures.
    static func cutOut(_ rects: [CGRect], from image: CGImage) -> CGImage? {
        let rects = rects.map { $0.insetBy(dx: 0, dy: -$0.height * 0.08) }
        guard let first = rects.first else { return nil }
        let bounds = rects.dropFirst().reduce(first) { $0.union($1) }.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !bounds.isEmpty, let crop = image.cropping(to: bounds), let corner = image.cropping(to: CGRect(x: max(first.minX, 0), y: max(first.minY, 0), width: 1, height: 1)),
              let ctx = CGContext(
                  data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let full = CGRect(x: 0, y: 0, width: crop.width, height: crop.height)
        ctx.interpolationQuality = .none
        ctx.draw(corner, in: full)
        ctx.clip(to: rects.map { CGRect(x: $0.minX - bounds.minX, y: bounds.maxY - $0.maxY, width: $0.width, height: $0.height) })
        ctx.draw(crop, in: full)
        return ctx.makeImage()
    }

    public static func recognizeAllText(
        in cgImage: CGImage,
        languages: [String] = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"],
        accurate: Bool = true,
        tables: Bool = false
    ) throws -> String {
        plainText(of: try VisionHelperClient.perform(text: fullImageOptions(languages: languages, accurate: accurate, tables: tables), on: cgImage))
    }

    static func fullImageOptions(languages: [String], accurate: Bool, tables: Bool) -> VisionHelperRequest.Text {
        .init(languages: languages, accurate: accurate, languageCorrection: true, automaticLanguage: true, characterBoxes: false, tables: tables)
    }

    /// Lines in reading order. A table takes the place of the lines inside it, with tabs between cells: that pastes into
    /// spreadsheets as cells. Line by line, Vision reads a table column after column.
    static func plainText(of reply: VisionHelperReply) -> String {
        var out: [String] = []
        var placed: Set<Int> = []
        for line in reply.lines {
            let center = CGPoint(x: line.box.midX, y: line.box.midY)
            guard let i = reply.tables.firstIndex(where: { $0.box.contains(center) }) else {
                out.append(line.text)
                continue
            }
            guard placed.insert(i).inserted else { continue }
            out += reply.tables[i].rows.map { row in
                row[..<((row.lastIndex { !$0.isEmpty } ?? -1) + 1)].joined(separator: "\t")
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// nil on any failure. Short timeout: the redaction path calls this on the main thread.
    public static func detectQRCode(in cgImage: CGImage) -> String? {
        let reply = try? VisionHelperClient.perform(barcodes: .qrOnly, on: cgImage, timeout: 10)
        return reply?.barcodes.compactMap(\.payload).first(where: { !$0.isEmpty })
    }

    private static func upscaleCGImage(_ image: CGImage, factor: Int) -> CGImage? {
        guard factor > 1 else { return image }
        let newW = image.width * factor
        let newH = image.height * factor
        guard newW > 0, newH > 0, newW <= 8192, newH <= 8192,
              let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: newW,
                  height: newH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage()
    }
}

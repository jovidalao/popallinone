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

    /// Extracts character-accurate text hit by a highlighter stroke polyline inside a full-screen CGImage.
    public static func recognizeHighlightedText(
        in cgImage: CGImage,
        strokePointsInImagePixels: [CGPoint],
        brushRadiusInPixels: CGFloat,
        languages: [String] = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"],
        accurate: Bool = true
    ) throws -> HighlightedOCRResult {
        let densifiedStroke = StrokeClassifier.densifyStroke(strokePointsInImagePixels, maxStep: 8.0)
        let imageBounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        let pad = max(brushRadiusInPixels * 2.8, 72.0)
        let roiRect = StrokeClassifier.minimumUprightBoundingRect(
            for: densifiedStroke,
            padding: pad,
            clampTo: imageBounds
        ).integral

        // Fail closed: never hand back the full frame as the "region" (it would become a whole-screen card).
        guard !roiRect.isEmpty,
              let roiImage = cgImage.cropping(to: roiRect) else {
            throw OCRRegionError()
        }

        // Upscale small-height ROIs (<96px) by 2x high-interpolation so tiny UI/code fonts recognize accurately
        let upscaleFactor: CGFloat
        let visionInputImage: CGImage
        if roiImage.height < 96, let upscaled = upscaleCGImage(roiImage, factor: 2) {
            upscaleFactor = 2.0
            visionInputImage = upscaled
        } else {
            upscaleFactor = 1.0
            visionInputImage = roiImage
        }

        let localStroke = densifiedStroke.map {
            CGPoint(x: ($0.x - roiRect.minX) * upscaleFactor, y: ($0.y - roiRect.minY) * upscaleFactor)
        }
        let hitRadius = max(brushRadiusInPixels * 0.92, 14.0) * upscaleFactor

        let observations = try VisionHelperClient.perform(
            text: strokeTextOptions(languages: languages, accurate: accurate),
            on: visionInputImage
        ).lines
        let roiW = CGFloat(visionInputImage.width)
        let roiH = CGFloat(visionInputImage.height)

        struct MatchedFragment {
            let midY: CGFloat
            let height: CGFloat
            let minX: CGFloat
            let maxX: CGFloat
            let text: String
        }

        func collectFragments(against testStroke: [CGPoint]) -> [MatchedFragment] {
            var fragments: [MatchedFragment] = []
            for line in observations {
                let fullStr = line.text
                guard !fullStr.isEmpty else { continue }

                let linePixelBox = pixelRectFromVisionBox(line.box, width: roiW, height: roiH)
                if !rectNearPolyline(linePixelBox.insetBy(dx: -hitRadius, dy: -hitRadius), polyline: testStroke) {
                    continue
                }

                let indices = Array(fullStr.indices)
                var pickedChars: [(indexPos: Int, char: Character, rect: CGRect)] = []

                for pos in 0..<indices.count {
                    let startIdx = indices[pos]
                    let ch = fullStr[startIdx]

                    let charPixelBox: CGRect
                    if pos < line.characterBoxes.count,
                       let visionCharBox = line.characterBoxes[pos],
                       visionCharBox.width > 0.0001 {
                        charPixelBox = pixelRectFromVisionBox(visionCharBox, width: roiW, height: roiH)
                    } else {
                        let fracStart = CGFloat(pos) / CGFloat(max(indices.count, 1))
                        let fracWidth = 1.0 / CGFloat(max(indices.count, 1))
                        charPixelBox = CGRect(
                            x: linePixelBox.minX + linePixelBox.width * fracStart,
                            y: linePixelBox.minY,
                            width: linePixelBox.width * fracWidth,
                            height: linePixelBox.height
                        )
                    }

                    if isCharacterRectHit(charPixelBox, lineBox: linePixelBox, by: testStroke, radius: hitRadius) {
                        pickedChars.append((pos, ch, charPixelBox))
                    }
                }

                guard !pickedChars.isEmpty else { continue }

                var built = ""
                var prevPos: Int?
                var prevChar: Character?
                for item in pickedChars {
                    if let lastPos = prevPos, item.indexPos > lastPos + 1 {
                        let gapStart = indices[lastPos + 1]
                        let gapEnd = indices[item.indexPos]
                        let gapStr = fullStr[gapStart..<gapEnd]
                        if gapStr.allSatisfy({ $0.isWhitespace }) {
                            built.append(" ")
                        } else if let p = prevChar, shouldInsertSpaceOnGap(between: p, and: item.char) {
                            built.append(" ")
                        }
                    }
                    built.append(item.char)
                    prevPos = item.indexPos
                    prevChar = item.char
                }

                let trimmed = built.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let firstX = pickedChars.first?.rect.minX ?? linePixelBox.minX
                    let lastX = pickedChars.last?.rect.maxX ?? linePixelBox.maxX
                    fragments.append(MatchedFragment(
                        midY: linePixelBox.midY,
                        height: max(linePixelBox.height, 8),
                        minX: firstX,
                        maxX: lastX,
                        text: trimmed
                    ))
                }
            }
            return fragments
        }

        var matchedFragments = collectFragments(against: localStroke)

        // Underline intent recovery: if user underlined below a line of text, shift hit polyline slightly upward (top-left Y decreases)
        if !observations.isEmpty {
            let strokeBox = StrokeClassifier.minimumUprightBoundingRect(for: localStroke)
            let looksLikeUnderline = strokeBox.width > max(strokeBox.height * 2.4, 24.0)
            let grazedFromBelow = matchedFragments.first.map { strokeBox.midY > $0.midY + $0.height * 0.40 } ?? true
            if looksLikeUnderline && grazedFromBelow {
                let shiftedUpStroke = localStroke.map { CGPoint(x: $0.x, y: max(0, $0.y - hitRadius * 1.35)) }
                let shiftedFragments = collectFragments(against: shiftedUpStroke)
                let directCharCount = matchedFragments.reduce(0) { $0 + $1.text.count }
                let shiftedCharCount = shiftedFragments.reduce(0) { $0 + $1.text.count }
                if shiftedCharCount > directCharCount {
                    matchedFragments = shiftedFragments
                }
            }
        }

        // Cluster fragments into visual rows using relative glyph height (works identically on 1x and Retina 2x!)
        matchedFragments.sort { $0.midY < $1.midY }
        var rows: [[MatchedFragment]] = []
        for frag in matchedFragments {
            if let lastRowIdx = rows.indices.last,
               let anchor = rows[lastRowIdx].first {
                let threshold = min(anchor.height, frag.height) * 0.58
                if abs(frag.midY - anchor.midY) <= max(threshold, 6.0) {
                    rows[lastRowIdx].append(frag)
                    continue
                }
            }
            rows.append([frag])
        }

        var rowStrings: [String] = []
        for var row in rows {
            row.sort { $0.minX < $1.minX }
            var lineText = ""
            var previous: MatchedFragment?
            for frag in row {
                if let previous, let lastCh = lineText.last, let firstCh = frag.text.first,
                   !lastCh.isWhitespace, !firstCh.isWhitespace {
                    // Space only across a real visual gap: keeps `example.com`, commands and running CJK intact,
                    // while separate columns on one row stay apart.
                    let gap = frag.minX - previous.maxX
                    let em = min(previous.height, frag.height)
                    if gap > em * 0.6 || (gap > em * 0.18 && shouldInsertSpaceOnGap(between: lastCh, and: firstCh)) {
                        lineText.append(" ")
                    }
                }
                lineText.append(frag.text)
                previous = frag
            }
            rowStrings.append(lineText)
        }

        let joined = rowStrings.joined(separator: "\n")
        let matchedRects = matchedFragments.map {
            CGRect(
                x: $0.minX / upscaleFactor + roiRect.minX,
                y: ($0.midY - $0.height / 2) / upscaleFactor + roiRect.minY,
                width: ($0.maxX - $0.minX) / upscaleFactor,
                height: $0.height / upscaleFactor
            )
        }
        return HighlightedOCRResult(recognizedText: joined, croppedROIImage: roiImage, matchedRects: matchedRects)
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

    // MARK: - Coordinate & Hit-Testing Helpers

    private static func pixelRectFromVisionBox(_ box: CGRect, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: box.minX * width,
            y: (1.0 - box.maxY) * height,
            width: box.width * width,
            height: box.height * height
        )
    }

    private static func isCharacterRectHit(_ rect: CGRect, lineBox: CGRect, by polyline: [CGPoint], radius: CGFloat) -> Bool {
        let samplePoints = [
            CGPoint(x: rect.midX, y: rect.midY),
            CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.3),
            CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.7),
            CGPoint(x: rect.midX, y: lineBox.midY),
            CGPoint(x: rect.midX, y: lineBox.maxY - lineBox.height * 0.2)
        ]
        let size = min(max(rect.width, 6), max(lineBox.height, rect.height))
        // Past the stroke's ends only the brush's round tip reaches: there a character counts only when the pen
        // itself covered at least a quarter of it, so the tip does not pick up the neighbour where the user stopped.
        if StrokeClassifier.overshootPastEnds(CGPoint(x: rect.midX, y: rect.midY), polyline: polyline) > size * 0.25 {
            return false
        }
        let threshold = radius + size * 0.25
        for pt in samplePoints {
            if StrokeClassifier.distanceFromPointToPolyline(pt, polyline: polyline) <= threshold {
                return true
            }
        }
        return false
    }

    private static func rectNearPolyline(_ expandedRect: CGRect, polyline: [CGPoint]) -> Bool {
        for pt in polyline {
            if expandedRect.contains(pt) {
                return true
            }
        }
        if polyline.count >= 2 {
            let center = CGPoint(x: expandedRect.midX, y: expandedRect.midY)
            let diag = hypot(expandedRect.width, expandedRect.height) * 0.5
            if StrokeClassifier.distanceFromPointToPolyline(center, polyline: polyline) <= diag {
                return true
            }
        }
        return false
    }

    private static func shouldInsertSpaceOnGap(between a: Character, and b: Character) -> Bool {
        let aIsASCII = a.isASCII && (a.isLetter || a.isNumber)
        let bIsASCII = b.isASCII && (b.isLetter || b.isNumber)
        return aIsASCII || bIsASCII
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

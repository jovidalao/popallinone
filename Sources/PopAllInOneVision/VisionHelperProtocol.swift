import Foundation
import CoreGraphics
import CoreText
import Vision
@_exported import PopAllInOneVisionWire

// Vision runner for the short-lived `PopAllInOneVisionHelper` process (DEVELOPMENT.md 3.4). The wire format lives in
// PopAllInOneVisionWire, so the app links no Vision.framework at all. Only the helper calls `run`.

public enum VisionHelperRunner {
    /// Recognizes one drawn line: a blank image would only load the text detector, not the recognizer.
    public static func warmUp(_ text: VisionHelperRequest.Text) {
        let width = 320, height = 56
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 28, nil)
        let line = NSAttributedString(string: "识别 text 预热", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        ctx.textPosition = CGPoint(x: 10, y: 16)
        CTLineDraw(CTLineCreateWithAttributedString(line), ctx)
        guard let image = ctx.makeImage(), let pixels = VisionHelperRequest.pixels(of: image) else { return }
        _ = try? run(VisionHelperRequest(width: width, height: height, text: text), pixels: pixels)
    }

    public static func run(_ request: VisionHelperRequest, pixels: Data) throws -> VisionHelperReply {
        guard let image = request.image(from: pixels) else {
            throw VisionHelperError("Image buffer does not match dimensions")
        }
        let textRequest = request.text.map { options -> VNRecognizeTextRequest in
            let r = VNRecognizeTextRequest()
            r.recognitionLevel = options.accurate ? .accurate : .fast
            r.usesLanguageCorrection = options.languageCorrection
            r.automaticallyDetectsLanguage = options.automaticLanguage
            r.recognitionLanguages = options.languages
            return r
        }
        let faceRequest = request.faces ? VNDetectFaceRectanglesRequest() : nil
        let barcodeRequest = request.barcodes.map { scope -> VNDetectBarcodesRequest in
            let r = VNDetectBarcodesRequest()
            if scope == .qrOnly { r.symbologies = [.qr] }
            return r
        }
        let requests = ([textRequest, faceRequest, barcodeRequest] as [VNRequest?]).compactMap { $0 }

        try VNImageRequestHandler(cgImage: image, options: [:]).perform(requests)

        var reply = VisionHelperReply()
        let wantsCharacterBoxes = request.text?.characterBoxes ?? false
        for observation in textRequest?.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            var boxes: [CGRect?] = []
            if wantsCharacterBoxes {
                var index = text.startIndex
                while index < text.endIndex {
                    let next = text.index(after: index)
                    boxes.append((try? candidate.boundingBox(for: index..<next))?.boundingBox)
                    index = next
                }
            }
            reply.lines.append(.init(text: text, box: observation.boundingBox, characterBoxes: boxes))
        }
        reply.faces = (faceRequest?.results ?? []).map(\.boundingBox)
        reply.barcodes = (barcodeRequest?.results ?? []).map {
            .init(isQR: $0.symbology == .qr, payload: $0.payloadStringValue, box: $0.boundingBox)
        }
        return reply
    }

    /// The tables alone: this request's running text is worse than `VNRecognizeTextRequest`'s (it joins lines without a space).
    public static func tables(_ request: VisionHelperRequest, pixels: Data) async throws -> [VisionHelperReply.Table] {
        guard #available(macOS 26.0, *), let options = request.text, options.tables == true, let image = request.image(from: pixels) else { return [] }
        var documents = RecognizeDocumentsRequest()
        documents.textRecognitionOptions.recognitionLanguages = options.languages.map { Locale.Language(identifier: $0) }
        // Detection on reads `¥` and `"` wrong in mixed Chinese and English tables.
        documents.textRecognitionOptions.automaticallyDetectLanguage = false
        documents.textRecognitionOptions.useLanguageCorrection = options.languageCorrection
        return try await documents.perform(on: image).flatMap(\.document.tables).map { table in
            .init(
                box: table.boundingRegion.boundingBox.cgRect,
                rows: table.rows.map { $0.map { $0.content.text.transcript.split(whereSeparator: \.isWhitespace).joined(separator: " ") } }
            )
        }
    }
}

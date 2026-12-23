import Foundation
import CoreGraphics

// Wire format for the short-lived `PopAllInOneVisionHelper` process (DEVELOPMENT.md 3.4).
// stdin = VisionHelperRequest JSON on one line, then pixels (`VisionHelperRequest.pixels(of:)`); stdout = VisionHelperReply JSON.
// argv[1], optional = VisionHelperRequest.Text JSON: load the text model with these options before reading stdin.
// An app that is still running when its bundle is replaced starts the new helper: a field added to the request must be optional.
// Foundation only: the app links this, never Vision. The runner (PopAllInOneVision) is linked by the helper alone.

public struct VisionHelperError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct VisionHelperRequest: Codable, Sendable {
    public struct Text: Codable, Hashable, Sendable {
        public var languages: [String]
        public var accurate: Bool
        public var languageCorrection: Bool
        public var automaticLanguage: Bool
        /// One `VNRecognizedText.boundingBox(for:)` per `Character`, for stroke hit-testing and masking.
        public var characterBoxes: Bool
        /// Also find tables (macOS 26 and later; none before).
        public var tables: Bool?

        public init(
            languages: [String], accurate: Bool, languageCorrection: Bool, automaticLanguage: Bool, characterBoxes: Bool, tables: Bool = false
        ) {
            self.languages = languages
            self.accurate = accurate
            self.languageCorrection = languageCorrection
            self.automaticLanguage = automaticLanguage
            self.characterBoxes = characterBoxes
            self.tables = tables
        }
    }

    public enum Barcodes: String, Codable, Sendable { case qrOnly, all }

    public var width: Int
    public var height: Int
    public var text: Text?
    public var faces: Bool
    public var barcodes: Barcodes?

    public init(width: Int, height: Int, text: Text? = nil, faces: Bool = false, barcodes: Barcodes? = nil) {
        self.width = width
        self.height = height
        self.text = text
        self.faces = faces
        self.barcodes = barcodes
    }

    /// Pixel layout on the pipe: 8-bit BGRA, premultiplied alpha, sRGB, `width * 4` bytes per row.
    static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

    public static func pixels(of image: CGImage) -> Data? {
        let width = image.width, height = image.height, count = width * height * 4
        // vm_allocate, not malloc: a freed full-screen buffer (~24 MB) would otherwise stay in the app's
        // footprint as allocator cache (measured +28 MB). `.virtualMemory` hands it straight back to the OS.
        var address: vm_address_t = 0
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              vm_allocate(mach_task_self_, &address, vm_size_t(count), VM_FLAGS_ANYWHERE) == KERN_SUCCESS,
              let base = UnsafeMutableRawPointer(bitPattern: UInt(address)) else { return nil }
        let data = Data(bytesNoCopy: base, count: count, deallocator: .virtualMemory)
        guard let ctx = CGContext(
            data: base, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return data
    }

    /// The request as sent ahead of the pixels. JSON escapes newlines, so the first one ends it.
    public func header() throws -> Data {
        try JSONEncoder().encode(self) + Data([UInt8(ascii: "\n")])
    }

    public static func parse(_ input: Data) throws -> (request: VisionHelperRequest, pixels: Data) {
        guard let end = input.firstIndex(of: UInt8(ascii: "\n")) else { throw VisionHelperError("No request received") }
        return (try JSONDecoder().decode(VisionHelperRequest.self, from: input[..<end]), input[(end + 1)...])
    }

    public func image(from pixels: Data) -> CGImage? {
        guard width > 0, height > 0, pixels.count == width * height * 4,
              let provider = CGDataProvider(data: pixels as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space, bitmapInfo: Self.bitmapInfo, provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

public struct VisionHelperReply: Codable, Sendable {
    public struct Line: Codable, Sendable {
        public let text: String
        /// Vision normalized box: origin at the input image's bottom-left (DEVELOPMENT.md 3.4).
        public let box: CGRect
        /// One per `Character` of `text` when requested, else empty; nil where Vision gave no box.
        public let characterBoxes: [CGRect?]

        public init(text: String, box: CGRect, characterBoxes: [CGRect?]) {
            self.text = text
            self.box = box
            self.characterBoxes = characterBoxes
        }
    }

    public struct Table: Codable, Sendable {
        public let box: CGRect
        public let rows: [[String]]

        public init(box: CGRect, rows: [[String]]) {
            self.box = box
            self.rows = rows
        }
    }

    public struct Barcode: Codable, Sendable {
        public let isQR: Bool
        public let payload: String?
        public let box: CGRect

        public init(isQR: Bool, payload: String?, box: CGRect) {
            self.isQR = isQR
            self.payload = payload
            self.box = box
        }
    }

    public var lines: [Line] = []
    public var tables: [Table] = []
    public var faces: [CGRect] = []
    public var barcodes: [Barcode] = []
    /// Set instead of results when the helper failed: callers must surface it, never treat it as "nothing found".
    public var error: String?

    public init(error: String? = nil) { self.error = error }
}

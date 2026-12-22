import Foundation
import CoreGraphics
import PopAllInOneVisionWire
import os

/// Runs Vision in a short-lived `PopAllInOneVisionHelper` child (one request, then it exits), so Vision/Espresso
/// model caches never stay resident in the app. Pixels travel over a pipe: no temp files, no extra TCC identity.
enum VisionHelperClient {
    static let executableName = "PopAllInOneVisionHelper"

    /// Next to the app executable (Contents/MacOS, `swift run`), or next to the `.xctest` bundle under `swift test`.
    static var executableURL: URL? {
        let dirs = [Bundle.main.executableURL?.deletingLastPathComponent()]
            + Bundle.allBundles.filter { $0.bundleURL.pathExtension == "xctest" }.map { $0.bundleURL.deletingLastPathComponent() }
        return dirs.compactMap { $0?.appendingPathComponent(executableName) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Blocks the calling thread (no run loop) until the helper replies, dies, or `timeout` passes.
    /// Generous default: the first run after an install/OS update compiles the models (~25 s on M5), and a helper
    /// killed mid-compile leaves no cache, so a tight limit would fail every time on slower Macs.
    static func perform(
        text: VisionHelperRequest.Text? = nil,
        faces: Bool = false,
        barcodes: VisionHelperRequest.Barcodes? = nil,
        on image: CGImage,
        timeout: TimeInterval = 300
    ) throws -> VisionHelperReply {
        // Pools here and in the writer: a full-screen frame is ~24 MB and must not linger in an undrained thread pool.
        guard let pixels = autoreleasepool(invoking: { VisionHelperRequest.pixels(of: image) }) else {
            throw VisionHelperError(L("Could not read image pixels", "无法读取图像像素"))
        }
        let request = VisionHelperRequest(width: image.width, height: image.height, text: text, faces: faces, barcodes: barcodes)
        let header = try request.header()
        // See `firstRun`.
        let isFirstRun = text.map { !hasWorked($0) } ?? false
        if isFirstRun { firstRun.lock() }
        defer { if isFirstRun { firstRun.unlock() } }
        // Only text recognition has a model worth loading ahead; a QR scan must not use up the prewarmed helper.
        let helper = try (text == nil ? nil : takePrewarmed()) ?? launch()
        let process = helper.process, writer = helper.input

        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }
        DispatchQueue.global(qos: .userInitiated).async {
            autoreleasepool {
                try? writer.write(contentsOf: header)
                try? writer.write(contentsOf: pixels)
                try? writer.close()
            }
        }
        let reply = try decode(helper.output.readToEnd() ?? Data())
        if isFirstRun, let text { worked.withLock { _ = $0.insert(text) } }
        return reply
    }

    // MARK: - One-time model compile

    /// macOS compiles a text model for each kind of request once per app build and OS version: 12–14 s each on M5. Compiles
    /// that overlap all fail (`CRImageReaderError`), even in separate processes; kinds already compiled are not affected.
    /// A capture starts several recognitions at once, so each kind runs alone until it has worked once.
    private static let firstRun = NSLock()
    private static let worked = OSAllocatedUnfairLock<Set<VisionHelperRequest.Text>>(initialState: [])

    private static func hasWorked(_ text: VisionHelperRequest.Text) -> Bool {
        worked.withLock { $0.contains(text) }
    }

    /// Gets that compile done in the background after launch instead of during the first capture; ~0.3 s each once compiled.
    static func compileModels(for kinds: [VisionHelperRequest.Text], sample: CGImage) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            for text in kinds where !hasWorked(text) { _ = try? perform(text: text, on: sample) }
        }
    }

    // MARK: - Processes

    private struct Helper {
        let process: Process
        let input: FileHandle
        let output: FileHandle
    }

    /// `warmUp`: load the text model with these options before reading the request.
    private static func launch(warmUp: VisionHelperRequest.Text? = nil) throws -> Helper {
        guard let url = executableURL else {
            throw VisionHelperError(L("OCR helper executable \(executableName) not found", "未找到文字识别辅助进程 \(executableName)"))
        }
        let process = Process()
        process.executableURL = url
        process.arguments = try warmUp.map { [String(decoding: try JSONEncoder().encode($0), as: UTF8.self)] } ?? []
        process.qualityOfService = .userInitiated
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // A helper that dies before reading everything must not SIGPIPE the app.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        return Helper(process: process, input: input.fileHandleForWriting, output: output.fileHandleForReading)
    }

    /// Guards `prewarmed`. Serial, so a drop always comes after the launch it cancels.
    private static let prewarmQueue = DispatchQueue(label: "com.popallinone.vision.prewarm", qos: .userInitiated)
    private static var prewarmed: Helper?

    /// Starts a helper that loads the text model (~160 ms) and then waits for its one request. No-op while one is waiting,
    /// and before the model is known to be compiled.
    static func prewarm(text: VisionHelperRequest.Text) {
        prewarmQueue.async {
            if hasWorked(text), prewarmed?.process.isRunning != true { prewarmed = try? launch(warmUp: text) }
        }
    }

    /// Ends an unused helper by closing its input rather than killing it: a kill during the first-run model compile
    /// would throw that work away.
    static func dropPrewarmed() {
        prewarmQueue.async {
            try? prewarmed?.input.close()
            prewarmed = nil
        }
    }

    private static func takePrewarmed() -> Helper? {
        prewarmQueue.sync {
            defer { prewarmed = nil }
            return prewarmed?.process.isRunning == true ? prewarmed : nil
        }
    }

    /// Empty output (crash, kill, timeout) and helper-reported errors both throw: never "nothing found".
    static func decode(_ data: Data) throws -> VisionHelperReply {
        guard let reply = try? JSONDecoder().decode(VisionHelperReply.self, from: data) else {
            throw VisionHelperError(L("OCR helper process exited unexpectedly or timed out", "文字识别辅助进程异常退出或超时"))
        }
        if let error = reply.error {
            throw VisionHelperError(error)
        }
        return reply
    }
}

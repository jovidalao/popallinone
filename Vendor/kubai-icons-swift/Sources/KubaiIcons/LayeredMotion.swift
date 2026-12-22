import Foundation
import SwiftUI
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif

/// The layered icons' motion: each icon's own target() and draw(), run in JavaScriptCore from
/// the script tools/swift-runtime.mjs builds. Each call returns the attributes that changed,
/// which the instance applies to its markup. Where JavaScriptCore is missing (watchOS), icons
/// stay at rest.
@MainActor
final class LayeredEngine {
    static let shared = LayeredEngine()

    #if canImport(JavaScriptCore)
    private let context: JSContext?
    private let api: JSValue?

    private init() {
        guard let url = Bundle.module.url(forResource: "layered-motion", withExtension: "js.deflate"),
              let packed = try? Data(contentsOf: url),
              let data = try? (packed as NSData).decompressed(using: .zlib) as Data,
              let script = String(data: data, encoding: .utf8),
              let ctx = JSContext() else {
            context = nil; api = nil
            return
        }
        ctx.exceptionHandler = { _, e in
            assertionFailure("KubaiIcons motion: \(e?.toString() ?? "error")")
        }
        ctx.evaluateScript(script)
        context = ctx
        api = ctx.objectForKeyedSubscript("KubaiMotion")
    }

    var available: Bool { api?.isUndefined == false }

    func create(_ name: String, markup: String, active: Bool) -> Int32 {
        api?.invokeMethod("create", withArguments: [name, markup, active]).toInt32() ?? 0
    }
    func destroy(_ id: Int32) { _ = api?.invokeMethod("destroy", withArguments: [id]) }

    func call(_ method: String, _ args: [Any]) -> Result {
        guard let s = api?.invokeMethod(method, withArguments: args)?.toString() else { return Result() }
        return Result(json: s)
    }
    #else
    private init() {}
    var available: Bool { false }
    func create(_ name: String, markup: String, active: Bool) -> Int32 { 0 }
    func destroy(_ id: Int32) {}
    func call(_ method: String, _ args: [Any]) -> Result { Result() }
    #endif

    /// The attributes that changed, by element index, and whether a motion is still running.
    struct Result {
        var running = false
        var changes: [(index: Int, key: String, value: String?)] = []

        init() {}
        init(json: String) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return }
            running = obj["running"] as? Bool ?? false
            for case let c as [Any] in obj["changes"] as? [Any] ?? [] where c.count == 3 {
                guard let i = (c[0] as? NSNumber)?.intValue, let k = c[1] as? String else { continue }
                changes.append((i, k, c[2] as? String))
            }
        }
    }
}

/// One drawn layered icon: its markup (with resolved colours) and, where motion runs, its
/// controller in the engine. A pure function of the calls made to it.
@MainActor
final class LayeredInstance {
    let renderer: LayeredRenderer
    private var id: Int32 = 0
    private(set) var running = false
    private var lastFrame: Double = -.infinity

    private let name: String
    private let markup: String

    init(icon: LayeredIcon, colors: LayeredColors, active: Bool) {
        name = icon.name
        markup = colors.resolve(icon.markup)
        let shadow = LayeredColors.rgb(colors.shadow)
        renderer = LayeredRenderer(doc: SVGDoc(markup), shadow: Color(.sRGB, red: shadow[0] / 255, green: shadow[1] / 255, blue: shadow[2] / 255))
        // The rest pose is the markup itself; the engine is only asked once something moves
        // (or a tap icon starts in its active state), so a grid of icons costs no script.
        if active { _ = start(active: true) }
    }

    /// The icon's controller in the engine, made on first use.
    private func start(active: Bool = false) -> Bool {
        if id != 0 { return true }
        let engine = LayeredEngine.shared
        guard engine.available else { return false }
        // The engine keeps the same markup; colours never change attributes it writes.
        id = engine.create(name, markup: markup, active: active)
        apply(engine.call("frame", [id, 0]))
        return id != 0
    }

    // A class owned by a view; the engine instance goes with it.
    func release() {
        if id != 0 { LayeredEngine.shared.destroy(id); id = 0 }
    }

    private func apply(_ r: LayeredEngine.Result) {
        running = r.running
        for c in r.changes where c.index < renderer.doc.nodes.count {
            if let v = c.value { renderer.doc.nodes[c.index].attrs[c.key] = v } else { renderer.doc.nodes[c.index].attrs[c.key] = nil }
        }
    }

    /// Brings the pose to `now` (ms); cheap when nothing moves.
    func frame(_ now: Double) {
        guard id != 0, running, now != lastFrame else { return }
        lastFrame = now
        apply(LayeredEngine.shared.call("frame", [id, now]))
    }

    func hover(_ on: Bool, at now: Double, reduceMotion: Bool) {
        guard start() else { return }
        apply(LayeredEngine.shared.call("hover", [id, on, now, reduceMotion]))
    }

    func setActive(_ on: Bool, at now: Double, reduceMotion: Bool) {
        guard start() else { return }
        apply(LayeredEngine.shared.call("state", [id, on, now, reduceMotion]))
    }

    func still(_ progress: Double) {
        // At 0 a still is the rest pose, which needs no script.
        if progress <= 0 && id == 0 { return }
        guard start() else { return }
        apply(LayeredEngine.shared.call("still", [id, progress]))
    }
}

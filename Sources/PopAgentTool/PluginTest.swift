import Foundation
import PopAllInOneAgentWire
import PopAllInOnePluginKit

/// `plugin_test`, after the app said yes: it checks the user's switches, and asks before a plugin gets folders or the network.
/// The plugin runs here, in a process that the agent started, so it has its sandbox but none of the app's system permissions.
/// It gets no saved options or keys, and `pop` only writes down what it would do.
enum PluginTest {
    static func run(_ arguments: [String: String], note: String) throws -> AgentReply {
        let plugin = try PluginPackageIO.parse(Data((arguments["source"] ?? "").utf8))
        guard !plugin.hasFullAccess else { throw AgentSocketError(L("This plugin has no sandbox", "该插件不在沙盒中运行")) } // the app said so before
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("popagent-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: data) }

        var run = PluginRun(dataFolder: data), notes = [note].filter { !$0.isEmpty }
        run.text = arguments["text"] ?? ""
        run.image = try arguments["image"].map(picture)
        run.isEditable = true
        run.appName = "TextEdit"
        run.appID = "com.apple.TextEdit"
        run.pageTitle = "Example Domain"
        run.pageURL = "https://example.com/"
        run.inputs = PluginInputs(options: try options(of: plugin, from: arguments["options"]), answer: arguments["ask"] ?? plugin.question?.defaultValue)
        let missing = plugin.options.filter { $0.isRequired && (run.inputs.options[$0.key] ?? "").isEmpty }.map(\.key)
        if !missing.isEmpty {
            notes.append(L("Empty in this test, though the app asks the user for it first: \(missing.joined(separator: ", "))", "以下选项在本次试跑中为空，实际使用时应用会先请用户填写：\(missing.joined(separator: "、"))"))
        }

        var result: [String: Any] = ["app_does": plugin.outputHandling.title]
        let started = Date(), log = Log()
        var image: Data?
        switch try PluginRunner.preview(plugin, text: run.text, inputs: run.inputs, app: run.appName, imagePath: arguments["image"]) {
        case .opens(let url):
            result["app_does"] = L("Opens this link", "打开此链接")
            result["output"] = url.absoluteString
        case .asks(let prompt):
            result["prompt"] = prompt
        case .terminal(let words):
            result["command"] = words
        case .runs(let prompt):
            run.prompt = prompt.isEmpty && plugin.answersPrompts ? L("Describe this picture.", "描述这张图片。") : prompt
            run.host = log.host(answer: arguments["ai_answer"] ?? L("(the AI's answer)", "（AI 的回答）"))
            do {
                let output = try wait(for: plugin, run)
                result["output"] = output.text
                image = output.image
            } catch {
                // A program in a sandbox cannot start another one.
                let isNested = error.localizedDescription.contains("sandbox_apply")
                let reason = isNested ? L(
                    "This command itself runs inside a sandbox, where the plugin's sandbox cannot start. Request permission to run the same command outside the sandbox.",
                    "当前命令在沙盒中运行，无法再启动插件的沙盒。请申请在沙盒外运行同一条命令。"
                ) : error.localizedDescription
                return AgentReply(text: ([reason] + log.lines + notes).joined(separator: "\n"), isError: true)
            }
            result["seconds"] = NSDecimalNumber(string: String(format: "%.2f", Date().timeIntervalSince(started))) // a Double prints as 0.65000000000000002
        }
        if !log.lines.isEmpty { result["pop"] = log.lines }
        if !notes.isEmpty { result["notes"] = notes }
        let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return AgentReply(text: String(decoding: json, as: UTF8.self), image: image, imageType: image?.first == 0xFF ? "image/jpeg" : "image/png")
    }

    /// Ends what still runs, and gives it a moment to delete its files.
    static func stop() {
        PluginRunner.endAll()
        usleep(300_000)
    }

    private static func wait(for plugin: PluginDefinition, _ run: PluginRun) throws -> PluginRunner.Output {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result = Result<PluginRunner.Output, any Error>.failure(CancellationError())
        nonisolated(unsafe) let run = run
        Task.detached {
            do { result = .success(try await PluginRunner.run(plugin, run)) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        return try result.get()
    }

    private static func picture(at path: String) throws -> Data {
        guard let data = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath), data.starts(with: [0x89, 0x50, 0x4E, 0x47]) else {
            throw AgentSocketError(L("`image` must be the path of a PNG file", "image 需要是 PNG 文件的路径"))
        }
        return data
    }

    private static func options(of plugin: PluginDefinition, from json: String?) throws -> [String: String] {
        var values = Dictionary(plugin.options.map { ($0.key, $0.defaultValue) }) { $1 }
        guard let json, !json.isEmpty else { return values }
        guard let given = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else {
            throw AgentSocketError(L("`options` must be a JSON object, such as {\"lang\": \"en\"}", "options 需要是 JSON 对象，例如 {\"lang\": \"en\"}"))
        }
        for (key, value) in given {
            let value = value as? String ?? "\(value)"
            guard let option = plugin.options.first(where: { $0.key == key }) else {
                throw AgentSocketError(L("The plugin has no option `\(key)`", "插件没有名为 \(key) 的选项"))
            }
            guard option.kind != .choice || option.choices.contains(where: { $0.value == value }) else {
                let choices = option.choices.map(\.value).joined(separator: ", ")
                throw AgentSocketError(L("`\(key)` must be one of: \(choices)", "\(key) 只能是：\(choices)"))
            }
            values[key] = value
        }
        return values
    }

    /// What the script asked of the app.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        var lines: [String] { lock.withLock { list } }
        private func add(_ line: String) { lock.withLock { list.append(line) } }

        func host(answer: String) -> PluginHost {
            var host = PluginHost()
            host.status = { self.add("pop status: \($0)") }
            host.open = { self.add("pop open: \($0.absoluteString)") }
            host.ask = { prompt, image in
                self.add("pop ask\(image == nil ? "" : " --image"): \(prompt)")
                return answer
            }
            return host
        }
    }
}

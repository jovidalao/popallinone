import Foundation
import PopAllInOneAgentWire
import PopAllInOnePluginKit

// `popagent mcp` is a stdio MCP server; `popagent <tool> key=value …` is the same tools for agents that only have a shell.
// It holds no data and decides nothing: every call goes to the running app, which checks the user's switches.
// Only `plugin_test` then goes on here (PluginTest.swift).

/// Not `Bundle.main.executableURL`: inside the .app that is the main app, not this helper.
let helperPath: String = {
    var size = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(size))
    return _NSGetExecutablePath(&buffer, &size) == 0 ? String(cString: buffer) : CommandLine.arguments[0]
}()
/// Tests point this at a throwaway server.
let socketPath = ProcessInfo.processInfo.environment["POPAGENT_SOCKET"] ?? AgentSocket.defaultPath

func perform(_ name: String, _ arguments: [String: String], client: String) -> AgentReply {
    guard let tool = AgentTool.named(name) else {
        return AgentReply(text: L("Unknown tool: \(name)", "未知工具：\(name)"), isError: true)
    }
    if let problem = tool.problem(with: arguments) { return AgentReply(text: problem, isError: true) }
    do {
        let reply = try AgentSocket.call(AgentRequest(tool: name, arguments: arguments, client: client), path: socketPath)
        return name == "plugin_test" && !reply.isError ? try PluginTest.run(arguments, note: reply.text) : reply
    } catch {
        return AgentReply(text: error.localizedDescription, isError: true)
    }
}

// MARK: - MCP

/// 2026-07-28 dropped the handshake (every request names its version in `_meta`); older clients still open with `initialize`.
let currentVersion = "2026-07-28"
let handshakeVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

final class MCPServer: @unchecked Sendable {
    private let writeLock = NSLock()
    private let calls = DispatchGroup()
    private var clientName = "MCP"

    func run() {
        while let line = readLine() {
            guard !line.isEmpty else { continue }
            guard let message = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
                continue
            }
            // No id = notification (initialized, cancelled): nothing to answer.
            guard let id = message["id"], let method = message["method"] as? String else { continue }
            handle(id: id, method: method, params: message["params"] as? [String: Any] ?? [:])
        }
        // stdin closed: the client is gone. Give calls already sent a moment to flush, then exit.
        _ = calls.wait(timeout: .now() + 2)
        PluginTest.stop()
    }

    private func handle(id: Any, method: String, params: [String: Any]) {
        let meta = params["_meta"] as? [String: Any] ?? [:]
        if let version = meta["io.modelcontextprotocol/protocolVersion"] as? String, version != currentVersion, !handshakeVersions.contains(version) {
            fail(id, -32022, "Unsupported protocol version", ["supported": [currentVersion] + handshakeVersions, "requested": version])
            return
        }
        let info = (params["clientInfo"] ?? meta["io.modelcontextprotocol/clientInfo"]) as? [String: Any]
        if let name = (info?["title"] ?? info?["name"]) as? String, !name.isEmpty { clientName = name }

        let serverInfo: [String: Any] = ["name": "popallinone", "title": "PopAllInOne", "version": "1.0.0"]
        let instructions = AgentRules.text(helperPath: helperPath)
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            succeed(id, [
                "protocolVersion": handshakeVersions.contains(requested) ? requested : handshakeVersions[0],
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": serverInfo,
                "instructions": instructions
            ])
        case "server/discover":
            succeed(id, [
                "supportedVersions": [currentVersion] + handshakeVersions,
                "capabilities": ["tools": [String: Any]()],
                "instructions": instructions,
                "ttlMs": 300_000, "cacheScope": "public",
                "_meta": ["io.modelcontextprotocol/serverInfo": serverInfo]
            ])
        case "ping":
            succeed(id, [:])
        case "tools/list":
            let tools = AgentTool.all.map { tool -> [String: Any] in
                [
                    "name": tool.name, "title": tool.title, "description": tool.description, "inputSchema": tool.inputSchema,
                    "annotations": [
                        "readOnlyHint": tool.isReadOnly, "destructiveHint": ["plugin_delete", "plugin_test"].contains(tool.name),
                        "openWorldHint": tool.name == "plugin_test" // whatever the plugin does
                    ]
                ]
            }
            succeed(id, ["tools": tools, "ttlMs": 300_000, "cacheScope": "public"])
        case "tools/call":
            guard let name = params["name"] as? String, AgentTool.named(name) != nil else {
                fail(id, -32602, "Unknown tool: \(params["name"] ?? "")")
                return
            }
            let arguments = (params["arguments"] as? [String: Any] ?? [:]).compactMapValues(Self.scalar)
            let client = clientName
            // Off the read loop: request_capture waits for a person, and pings or other calls must still be answered.
            nonisolated(unsafe) let id = id
            DispatchQueue.global().async(group: calls) {
                let reply = perform(name, arguments, client: client)
                var content: [[String: Any]] = [["type": "text", "text": reply.text]]
                if let image = reply.image {
                    content.append(["type": "image", "data": image.base64EncodedString(), "mimeType": reply.imageType ?? "image/png"])
                }
                self.succeed(id, ["content": content, "isError": reply.isError])
            }
        default:
            fail(id, -32601, "Method not found: \(method)")
        }
    }

    /// nil for null, so an explicit `"query": null` means "not given".
    private static func scalar(_ value: Any) -> String? {
        switch value {
        case let text as String: return text
        case let number as NSNumber:
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
        case is NSNull: return nil
        default: return (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    private func succeed(_ id: Any, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result.merging(["resultType": "complete"]) { old, _ in old }])
    }

    private func fail(_ id: Any, _ code: Int, _ message: String, _ data: [String: Any]? = nil) {
        var error: [String: Any] = ["code": code, "message": message]
        error["data"] = data
        send(["jsonrpc": "2.0", "id": id, "error": error])
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
        writeLock.withLock { try? AgentSocket.writeAll(data + Data("\n".utf8), to: STDOUT_FILENO) }
    }
}

// MARK: - Command line

func printUsage() {
    print(L(
        """
        Usage:
          popagent <tool> key=value …    Call a tool; use '-' as value to read from stdin
          popagent mcp                   Run as an MCP server over stdio

        Tools:
        """,
        """
        用法：
          popagent <工具名> 参数=值 …     调用一个工具；值写为 - 表示从标准输入读取
          popagent mcp                   作为 MCP 服务运行（stdio）

        工具：
        """
    ))
    for tool in AgentTool.all {
        print("\n  \(tool.name)\n    \(tool.description)")
        for p in tool.parameters {
            let req = p.isRequired ? L(" (required)", "（必填）") : ""
            let choices = p.choices.map { L(" (\($0.joined(separator: " / ")))", "（\($0.joined(separator: " / "))）") } ?? ""
            let colon = PopLocalization.isChinese ? "：" : ": "
            print("    \(p.name)\(req)\(colon)\(p.description)\(choices)")
        }
    }
}

func runCommand(_ name: String, _ rest: [String]) -> Int32 {
    var arguments: [String: String] = [:]
    for item in rest {
        guard let equals = item.firstIndex(of: "=") else {
            FileHandle.standardError.write(Data(L("Arguments must use key=value format: \(item)\n", "参数需写成 名称=值：\(item)\n").utf8))
            return 2
        }
        let value = String(item[item.index(after: equals)...])
        arguments[String(item[..<equals])] = value == "-"
            ? String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
            : value
    }
    let reply = perform(name, arguments, client: L("CLI", "命令行"))
    if reply.isError {
        FileHandle.standardError.write(Data("\(reply.text)\n".utf8))
        return 1
    }
    print(reply.text)
    if let image = reply.image {
        // A shell can't carry an image: leave an owner-only file the agent can open. macOS clears this folder itself.
        let file = NSTemporaryDirectory() + "popagent-\(UUID().uuidString)." + (reply.imageType == "image/jpeg" ? "jpg" : "png")
        guard FileManager.default.createFile(atPath: file, contents: image, attributes: [.posixPermissions: 0o600]) else {
            FileHandle.standardError.write(Data(L("Failed to write image: \(file)\n", "图片写入失败：\(file)\n").utf8))
            return 1
        }
        print(L("Image: \(file)", "图片：\(file)"))
    }
    return 0
}

/// A plugin that is being tested has a process group of its own, so it would outlive this program.
let endings = [SIGINT, SIGTERM, SIGHUP].map { number in
    signal(number) { _ in } // not SIG_IGN, which programs started from here would inherit
    let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
    source.setEventHandler {
        PluginTest.stop()
        exit(128 + number)
    }
    source.resume()
    return source
}

setvbuf(stdout, nil, _IONBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "mcp":
    signal(SIGPIPE, SIG_IGN)
    MCPServer().run()
case nil, "help", "--help", "-h":
    printUsage()
case let name?:
    exit(runCommand(name, Array(arguments.dropFirst())))
}

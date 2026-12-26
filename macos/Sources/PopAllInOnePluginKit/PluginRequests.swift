#if os(macOS)
import Foundation
import PopAllInOneAgentWire

/// What the app does for a running script that calls `pop`.
public struct PluginHost: Sendable {
    /// `pop status "…"`: what the script is doing right now.
    public var status: @Sendable (String) -> Void = { _ in }
    /// `pop ask [--image FILE] "…"`: the answer of the user's AI.
    public var ask: @Sendable (_ prompt: String, _ image: Data?) async throws -> String = { _, _ in throw PluginRequests.unavailable }
    /// `pop open "https://…"`: a page in the browser.
    public var open: @Sendable (URL) async throws -> Void = { _ in throw PluginRequests.unavailable }

    public init() {}
}

/// Answers the `pop` command of one run, on a socket in the run's own folder: the only one the sandbox lets it reach.
/// Everything comes over that socket, so the app never opens a path that a plugin chose.
final class PluginRequests: @unchecked Sendable {
    static let maxAsks = 5, maxLinks = 3
    static let socketName = ".pop"
    static var unavailable: AgentSocketError { AgentSocketError(L("This cannot be done here", "当前环境不支持该操作")) }

    /// Reads the picture before it changes folder; the path of the socket is too long to be used in full.
    private static let helper = """
    #!/bin/zsh -f
    zmodload zsh/net/socket zsh/stat
    setopt no_multibyte
    verb=$1 image= size=0
    (( $# )) && shift
    if [[ $1 == --image ]] { image=${2:+${2:A}}; shift $(( $# > 1 ? 2 : 1 )) }
    [[ -z $image ]] || size=$(zstat +size $image) || exit 1
    if (( $# )) { text="$*" } elif [[ $verb == ask ]] { text=$(cat) }
    cd ${0:A:h:h} && zsocket \(socketName) || exit 1
    { print -r -- "$verb ${#text} $size"; print -rn -- "$text"; [[ -z $image ]] || cat $image } >&$REPLY
    IFS= read -r -u $REPLY state
    [[ $state == ok ]] && exec cat <&$REPLY
    cat <&$REPLY >&2
    exit 1

    """

    private let plugin: PluginDefinition
    private let host: PluginHost
    private let lock = NSLock()
    private var asks = 0, links = 0, connections = 0, isClosed = false
    /// By connection.
    private var running: [Int32: Task<Void, Never>] = [:]
    private var listener: DispatchSourceRead?

    /// Puts `pop` into `work/.bin` and starts to listen.
    init(plugin: PluginDefinition, host: PluginHost, work: URL) throws {
        self.plugin = plugin
        self.host = host
        let bin = work.appendingPathComponent(".bin", isDirectory: true), command = bin.appendingPathComponent("pop")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Self.helper.write(to: command, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        listener = try AgentSocket.listen(at: work.appendingPathComponent(Self.socketName).path) { [weak self] connection in
            if let self { self.serve(connection) } else { Darwin.close(connection) }
        }
    }

    /// Also ends questions the AI is still answering.
    func close() {
        listener?.cancel()
        let tasks = lock.withLock {
            isClosed = true
            return running.values
        }
        tasks.forEach { $0.cancel() }
    }

    private func end(_ connection: Int32) {
        lock.withLock {
            connections -= 1
            running[connection] = nil
        }
        Darwin.close(connection)
    }

    private func serve(_ connection: Int32) {
        let isBusy = lock.withLock {
            connections += 1
            return connections > 8 // a script must not use up the app's threads or memory
        }
        guard !isBusy, let request = try? Self.read(connection) else { return end(connection) }
        let isLate = lock.withLock {
            guard !isClosed else { return true }
            running[connection] = Task {
                var reply: String
                do {
                    reply = "ok\n" + (try await perform(request))
                } catch {
                    reply = "err\n" + error.localizedDescription
                }
                if !reply.hasSuffix("\n") { reply += "\n" }
                try? AgentSocket.writeAll(Data(reply.utf8), to: connection)
                end(connection)
            }
            return false
        }
        if isLate { end(connection) }
    }

    /// One line with the verb and two lengths, then the text and the picture.
    private static func read(_ connection: Int32) throws -> (verb: String, text: String, image: Data) {
        var line = Data()
        while line.last != 0x0A, line.count < 64 { line += try AgentSocket.read(connection, count: 1) }
        let words = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard words.count == 3, let length = Int(words[1]), let size = Int(words[2]),
              (0...1_048_576).contains(length), (0...PluginRunner.maxImageBytes).contains(size) else { throw unavailable }
        let text = String(decoding: try AgentSocket.read(connection, count: length), as: UTF8.self)
        return (String(words[0]), text, try AgentSocket.read(connection, count: size))
    }

    private func perform(_ request: (verb: String, text: String, image: Data)) async throws -> String {
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch request.verb {
        case "status":
            host.status(String(text.components(separatedBy: .newlines).joined(separator: " ").prefix(120)))
            return ""
        case "ask":
            try require(.ai)
            guard !text.isEmpty else { throw AgentSocketError(L("`pop ask` needs a question", "pop ask 后面需要写问题")) }
            try count(\.asks, max: Self.maxAsks, L("A plugin can ask \(Self.maxAsks) times per run", "插件每次运行最多提问 \(Self.maxAsks) 次"))
            return try await host.ask(request.text, request.image.isEmpty ? nil : request.image)
        case "open":
            try require(.links)
            // The rest could start any app.
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false, text.utf8.count <= 8000 else {
                throw AgentSocketError(L("`pop open` needs an address that starts with https://", "pop open 需要以 https:// 开头的网址"))
            }
            try count(\.links, max: Self.maxLinks, L("A plugin can open \(Self.maxLinks) pages per run", "插件每次运行最多打开 \(Self.maxLinks) 个网页"))
            try await host.open(url)
            return ""
        default:
            throw AgentSocketError(L("`pop` knows status, ask and open", "pop 支持 status、ask 和 open"))
        }
    }

    private func require(_ permission: PluginPermission) throws {
        guard !plugin.permissions.contains(permission) else { return }
        throw AgentSocketError(L("This plugin does not declare `permissions: \(permission.rawValue)`", "该插件未声明权限 permissions: \(permission.rawValue)"))
    }

    private func count(_ counter: ReferenceWritableKeyPath<PluginRequests, Int>, max: Int, _ message: String) throws {
        let isOver = lock.withLock {
            self[keyPath: counter] += 1
            return self[keyPath: counter] > max
        }
        if isOver { throw AgentSocketError(message) }
    }
}
#endif

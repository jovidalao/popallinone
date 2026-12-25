import Foundation

// Runs a plugin on a capture. The runner itself is in PopAllInOnePluginKit, because `popagent plugin_test` uses it too.

extension PluginInputs {
    func values(for plugin: PluginDefinition, payload: CapturePayload) -> [String: String] { values(for: plugin, app: payload.sourceAppName ?? "") }
}

/// `POP_SESSION_ID` and `POP_TURN`, for a program that remembers the conversation itself. That works only while each question
/// follows its own last answer: after an error, a retry or an answer from another AI, a new session starts with everything said so far.
struct PluginConversation {
    private(set) var session = UUID(), turn = 0
    private var answered: Int?

    mutating func willAsk(_ messages: Int) {
        if answered.map({ $0 + 2 == messages }) != true { (session, turn) = (UUID(), 0) } // + its answer and the new question
        turn += 1
        answered = nil
    }

    mutating func didAnswer(_ messages: Int) { answered = messages }
}

extension PluginRunner {
    /// The folder a plugin keeps between runs (`$POP_DATA`). Deleted with the plugin.
    static func dataDirectory(for id: String) -> URL {
        AppSettings.defaultSupportDirectory.appendingPathComponent("Plugins/Data/\(id)", isDirectory: true)
    }

    /// `host` answers the script's `pop` command.
    public static func run(
        _ plugin: PluginDefinition,
        payload: CapturePayload,
        inputs: PluginInputs = PluginInputs(),
        prompt: String = "",
        messages: [(role: String, text: String)] = [],
        session: UUID = UUID(),
        turn: Int = 1,
        host: PluginHost = PluginHost(),
        timeout: TimeInterval? = nil,
        onChunk: (@Sendable (String) -> Void)? = nil
    ) async throws -> Output {
        var run = PluginRun(dataFolder: dataDirectory(for: plugin.id))
        run.text = payload.text ?? ""
        run.image = try AIImageAttachment.read(payload.imageURL)
        run.isEditable = payload.isEditable
        run.appName = payload.sourceAppName ?? ""
        run.appID = payload.sourceBundleID ?? ""
        run.inputs = inputs
        run.prompt = prompt
        run.messages = messages
        run.session = session.uuidString.lowercased()
        run.turn = turn
        run.host = host
        if plugin.permissions.contains(.page), let page = await AXService.shared.sourceReference(for: payload.originToken),
           let url = page.url, ["http", "https"].contains(url.scheme?.lowercased()) {
            run.pageTitle = page.title ?? ""
            run.pageURL = url.absoluteString
        }
        return try await self.run(plugin, run, timeout: timeout, onChunk: onChunk)
    }
}

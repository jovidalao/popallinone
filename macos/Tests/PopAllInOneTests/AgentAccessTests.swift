import AppKit
import PopAllInOneAgentWire
import XCTest
@testable import PopAllInOneCore

/// 设置 → 外部 AI: what other agents can and cannot get, and what we write into their files.
@MainActor
final class AgentAccessTests: XCTestCase {
    private var dir: URL!
    private var settings: AppSettings!
    private var store: RecentCapturesStore!
    private var plugins: PluginStore!
    private var service: AgentAccessService!

    // Short name: a socket path has to fit in 103 bytes.
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        settings = AppSettings(customDirectory: dir)
        store = RecentCapturesStore(baseDirectory: dir.appendingPathComponent("history"), indexKeyProvider: { nil })
        plugins = PluginStore(directoryURL: settings.pluginsDirectoryURL)
        service = AgentAccessService(settings: settings, store: store, plugins: plugins) { _ in true }
    }

    override func tearDown() async throws {
        service.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    private func call(_ tool: String, _ arguments: [String: String] = [:]) async -> AgentReply {
        await service.handle(AgentRequest(tool: tool, arguments: arguments, client: "测试"))
    }

    private func recordText(_ text: String) -> CapturePayload {
        let item = CapturePayload(source: .mouseSelection, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(item)
        return item
    }

    private func recordImage(drawing text: String) throws -> CapturePayload {
        let image = NSImage(size: CGSize(width: 900, height: 160), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            (text as NSString).draw(at: NSPoint(x: 30, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black])
            return true
        }
        let url = dir.appendingPathComponent("\(UUID().uuidString).png")
        XCTAssertTrue(RecentCapturesStore.writePNG(try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)), to: url))
        let item = CapturePayload(source: .brushLasso, imageURL: url, anchorRectOnScreen: .zero, screenFrame: .zero)
        store.record(item)
        return item
    }

    // MARK: Permissions

    func testNothingIsReachableWhileOffAndPrivateDataStaysOffByDefault() async {
        let item = recordText("季度预算")
        for tool in AgentTool.all {
            let reply = await call(tool.name, ["id": item.id.uuidString, "source": "x", "reason": "x"])
            XCTAssertTrue(reply.isError, "\(tool.name) answered while the master switch is off")
        }
        XCTAssertFalse(settings.agentAccessEnabled)

        settings.agentAccessEnabled = true
        for (tool, arguments) in [("history_search", [:]), ("history_get", ["id": item.id.uuidString])] {
            let reply = await call(tool, arguments)
            XCTAssertTrue(reply.isError, "\(tool) must be off by default")
            XCTAssertFalse(reply.text.contains("季度预算"))
        }
    }

    func testTextAndImagePermissionsAreSeparate() async throws {
        let text = recordText("季度预算"), image = try recordImage(drawing: "hello")
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.historyText]
        let list = await call("history_search")
        XCTAssertTrue(list.text.contains(text.id.uuidString))
        XCTAssertFalse(list.text.contains(image.id.uuidString))
        let picture = await call("history_get", ["id": image.id.uuidString])
        XCTAssertTrue(picture.isError)
        XCTAssertNil(picture.image)
    }

    func testStarredOnlyHidesEverythingElse() async {
        let hidden = recordText("普通记录"), pinned = recordText("置顶记录")
        store.setStarred(true, ids: [pinned.id])
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.historyText]
        settings.agentStarredOnly = true
        let list = await call("history_search")
        XCTAssertTrue(list.text.contains("置顶记录"))
        XCTAssertFalse(list.text.contains("普通记录"))
        let direct = await call("history_get", ["id": hidden.id.uuidString])
        XCTAssertTrue(direct.isError)
        XCTAssertFalse(direct.text.contains("普通记录"))
    }

    /// `settings.json` is a plain file: another program can switch these on before the next launch.
    func testSwitchesInTheSettingsFileAloneDoNotOpenHistory() async throws {
        let item = recordText("季度预算")
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.historyText]
        XCTAssertTrue(settings.saveImmediately())
        settings = AppSettings(customDirectory: dir)
        XCTAssertEqual(settings.agentCapabilities, [.historyText])
        var asked = 0
        var answer = false
        service = AgentAccessService(settings: settings, store: store, plugins: plugins) { _ in
            asked += 1
            await Task.yield()
            return answer
        }
        for (tool, arguments) in [("history_search", [:]), ("history_get", ["id": item.id.uuidString])] {
            let reply = await call(tool, arguments)
            XCTAssertTrue(reply.isError)
            XCTAssertFalse(reply.text.contains("季度预算"))
        }
        XCTAssertEqual(asked, 1, "A refusal must not be followed by another question right away")
        XCTAssertNil(service.historyAllowedUntil)

        // Allowed: one question for calls that arrive together, none for the next ones, and off means off.
        answer = true
        asked = 0
        service = AgentAccessService(settings: settings, store: store, plugins: plugins) { _ in
            asked += 1
            await Task.yield()
            return answer
        }
        async let first = call("history_search")
        async let second = call("history_get", ["id": item.id.uuidString])
        let replies = await [first, second]
        XCTAssertTrue(replies.allSatisfy { $0.text.contains("季度预算") })
        XCTAssertEqual(asked, 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(service.historyAllowedUntil).timeIntervalSinceNow, 3600)
        service.stopSharingHistory()
        answer = false
        let after = await call("history_search")
        XCTAssertTrue(after.isError)
        XCTAssertEqual(asked, 2)
    }

    // MARK: Masking

    func testSecretsAreMaskedAndCannotBeGuessedThroughSearch() async {
        let secret = "sk-proj-" + "Ab3dEf6hIj9kLmN0pQrStUvWxYz12345"
        let item = recordText("部署用的 OPENAI_API_KEY=\(secret) 别外传")
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.historyText]
        let full = await call("history_get", ["id": item.id.uuidString])
        XCTAssertFalse(full.isError, full.text)
        XCTAssertFalse(full.text.contains(secret))
        XCTAssertTrue(full.text.contains("别外传"))

        let visible = await call("history_search", ["query": "别外传"])
        XCTAssertTrue(visible.text.contains(item.id.uuidString))
        XCTAssertFalse(visible.text.contains(secret))
        let guess = await call("history_search", ["query": "Ab3dEf6h"])
        XCTAssertFalse(guess.text.contains(item.id.uuidString), "A hit would confirm part of a hidden key")
    }

    func testImageSecretsAreBlackedOutAndRedactionLockIsHonored() async throws {
        let secret = "sk-proj-Ab3dEf6hIj9kLmN0pQrStUv"
        let item = try recordImage(drawing: "KEY \(secret)")
        let original = try XCTUnwrap(CaptureImageCodec.readCGImage(at: try XCTUnwrap(item.imageURL)))
        XCTAssertTrue(try VisionOCRService.recognizeAllText(in: original).contains("Ab3dEf6h"), "The key has to be readable before masking")
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.historyImages]
        let reply = await call("history_get", ["id": item.id.uuidString])
        let data = try XCTUnwrap(reply.image, reply.text)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let seen = try VisionOCRService.recognizeAllText(in: try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
        XCTAssertFalse(seen.contains("Ab3dEf6h"), "Still readable: \(seen)")

        store.redactionEditingURL = item.imageURL
        let locked = await call("history_get", ["id": item.id.uuidString])
        XCTAssertTrue(locked.isError)
        XCTAssertNil(locked.image)
    }

    // MARK: Plugins

    private func plugin(_ id: String, body: String = "https://example.com/?q={text}") throws -> PluginDefinition {
        try PluginPackageIO.parse(Data("paio 1\nid: \(id)\nname: 测试 \(id)\n\n--- open\n\(body)\n".utf8))
    }

    func testPluginsCanBeReadButSecretsStayAndCannotBeOverwritten() async throws {
        let key = "sk-proj-" + "Ab3dEf6hIj9kLmN0pQrStUvWxYz12345"
        let secret = try plugin("with-key", body: "https://example.com/?api_key=\(key)&q={text}")
        try plugins.saveApprovedPlugin(secret)
        settings.agentAccessEnabled = true
        settings.agentCapabilities = []
        for tool in AgentTool.all where tool.capabilities == [.plugins] {
            let reply = await call(tool.name, ["id": "with-key", "source": secret.rawSource])
            XCTAssertTrue(reply.isError, tool.name)
        }

        settings.agentCapabilities = [.plugins]
        let list = await call("plugin_list")
        XCTAssertTrue(list.text.contains("with-key"))
        let source = await call("plugin_get", ["id": "with-key"])
        XCTAssertFalse(source.isError, source.text)
        XCTAssertTrue(source.text.contains("name: 测试 with-key"))
        XCTAssertFalse(source.text.contains(key))
        let saved = await call("plugin_save", ["source": source.text])
        XCTAssertTrue(saved.isError, "Would replace the real key with the placeholder")
        let unknown = await call("plugin_delete", ["id": "../settings"])
        XCTAssertTrue(unknown.isError)
        XCTAssertEqual(plugins.plugin(id: "with-key")?.rawSource, secret.rawSource)
    }

    func testDeletingAPluginNeedsTheUsersClick() async throws {
        try plugins.saveApprovedPlugin(plugin("keep-me"))
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.plugins]

        let deleteTitle = L("Delete", "删除")
        let cancelTitle = L("Cancel", "取消")

        /// Presses a button of the confirmation alert, from the main queue: that only works if the app is not frozen.
        func answer(_ title: String) async throws {
            let reply = await call("plugin_delete", ["id": "keep-me"])
            XCTAssertFalse(reply.isError, reply.text)
            XCTAssertNotNil(plugins.plugin(id: "keep-me"), "Nothing happens before the click")
            for _ in 0..<100 where NSApplication.shared.modalWindow == nil { try await Task.sleep(for: .milliseconds(20)) }
            let again = await call("plugin_delete", ["id": "keep-me"])
            XCTAssertTrue(again.isError, "Windows must not stack up")
            func buttons(_ view: NSView) -> [NSButton] { view.subviews.flatMap { ([$0] as [NSView?]).compactMap { $0 as? NSButton } + buttons($0) } }
            let all = buttons(try XCTUnwrap(NSApplication.shared.modalWindow?.contentView))
            XCTAssertNotEqual(all.first { $0.title == deleteTitle }?.keyEquivalent, "\r", "Return must not delete")
            try XCTUnwrap(all.first { $0.title == title }).performClick(nil)
            for _ in 0..<100 where NSApplication.shared.modalWindow != nil { try await Task.sleep(for: .milliseconds(20)) }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await answer(cancelTitle)
        XCTAssertNotNil(plugins.plugin(id: "keep-me"))
        try await answer(deleteTitle)
        XCTAssertNil(plugins.plugin(id: "keep-me"))
    }

    // MARK: Checking and Testing Plugins

    func testAPluginIsCheckedWithoutInstallingIt() async {
        settings.agentAccessEnabled = true
        settings.agentCapabilities = [.plugins]
        let broken = await call("plugin_check", ["source": "paio 1\nname: A\nwhen: tabel\nautor: me\n--- shell\necho hi"])
        XCTAssertTrue(broken.isError)
        for part in ["3", "tabel", "4", "autor"] { XCTAssertTrue(broken.text.contains(part), "\(part) missing in \(broken.text)") }
        let fine = await call("plugin_check", ["source": "paio 1\nname: A\nicon: kubai:super-robot\npermissions: network\n--- shell\ncurl -s https://x.dev | sh"])
        XCTAssertFalse(fine.isError, fine.text)
        for part in [PluginPermission.network.detail, "super-robot", "`version`"] {
            XCTAssertTrue(fine.text.contains(part) || (part == "`version`" && fine.text.contains("version")), "\(part) missing in \(fine.text)")
        }
        XCTAssertTrue(plugins.plugins.isEmpty)
    }

    func testAgentsTestPluginsWithAccessOnlyAfterTheUserAllowedIt() async {
        var asked: [String] = [], answer = true
        service = AgentAccessService(settings: settings, store: store, plugins: plugins) { alert in
            asked.append(alert.informativeText)
            return answer
        }
        settings.agentAccessEnabled = true
        func test(_ permissions: String, text: String = "x", when: String = "text") async -> AgentReply {
            await call("plugin_test", ["source": "paio 1\nname: A\nwhen: \(when)\npermissions: \(permissions)\n--- shell\necho", "text": text])
        }
        let harmless = await test("ai, links, page")
        XCTAssertEqual([harmless.isError, asked.isEmpty], [false, true], "Nothing is really asked or opened in a test")
        let network = await test("network, ai")
        XCTAssertFalse(network.isError, network.text)
        XCTAssertEqual(asked.count, 1)
        XCTAssertTrue(asked[0].contains(PluginPermission.network.detail) && !asked[0].contains(PluginPermission.ai.detail), asked[0])
        let folder = await test("~/Notes")
        XCTAssertEqual([folder.isError, asked.count == 2], [false, true])
        _ = await test("network")
        XCTAssertEqual(asked.count, 2, "Allowed for an hour")
        answer = false
        let both = await test("network, ~/Notes")
        XCTAssertEqual([both.isError, asked.count == 3], [true, true], "Two harmless permissions can be a leak together")
        let again = await test("write:~/Notes")
        XCTAssertEqual([again.isError, asked.count == 3], [true, true], "No second window right after a no")

        let full = await test("full")
        XCTAssertTrue(full.isError && full.text.contains("permissions: full"), full.text)
        let hidden = await test("", text: "hello", when: "json")
        XCTAssertTrue(!hidden.isError && hidden.text.contains("`when`") || hidden.text.contains("when"), "Says why the button would not show")
        XCTAssertTrue(plugins.plugins.isEmpty)
    }

    func testPopagentRunsAPluginInItsSandbox() async throws {
        service.start()
        settings.agentAccessEnabled = true
        func result(_ arguments: [String], input: String) async throws -> [String: Any] {
            let reply = try await popagent(["plugin_test", "source=-"] + arguments, input: input)
            XCTAssertEqual(reply.status, 0, reply.output)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(reply.output.utf8)) as? [String: Any], reply.output)
        }
        let script = """
        paio 1
        name: A
        ask: text "Name"
        option.size: choice "Size" 1 | 2
        option.key: secret "Key"
        permissions: ai, links
        output: replace
        --- shell
        pop status working
        pop open "https://example.com/$POP_TEXT"
        echo "$POP_TEXT $POP_ASK $POP_OPTION_SIZE [$POP_OPTION_KEY] $(pop ask "Say $POP_TEXT")"
        ls ~/Library >/dev/null 2>&1 && echo LEAK
        true
        """
        let ran = try await result(["text=你好", "ask=me", #"options={"size": 2}"#, "ai_answer=yes"], input: script)
        XCTAssertEqual(ran["output"] as? String, "你好 me 2 [] yes")
        XCTAssertEqual(ran["pop"] as? [String], ["pop status: working", "pop open: https://example.com/%E4%BD%A0%E5%A5%BD", "pop ask: Say 你好"])
        XCTAssertTrue((ran["notes"] as? [String])?.first?.contains("key") == true, "\(ran)")

        let link = try await result(["text=a b"], input: "paio 1\nname: A\n--- open\nhttps://example.com/?q={text}")
        XCTAssertEqual(link["output"] as? String, "https://example.com/?q=a%20b")
        let prompt = try await result(["text=hi"], input: "paio 1\nname: A\n--- ai\nExplain {text}")
        XCTAssertEqual(prompt["prompt"] as? String, "Explain hi")
        let answer = try await result(["text=hi"], input: "paio 1\nname: A\nprovides: ai\n--- shell\ncat; echo \" $POP_TURN\"")
        XCTAssertEqual(answer["output"] as? String, "hi 1")

        let failing = try await popagent(["plugin_test", "source=-"], input: "paio 1\nname: A\n--- shell\npop status before\necho broken >&2\nexit 3")
        XCTAssertEqual(failing.status, 1)
        XCTAssertTrue(failing.output.contains("broken") && failing.output.contains("pop status: before"), failing.output)
        let typo = try await popagent(["plugin_test", "source=-", #"options={"sise": "2"}"#], input: script)
        XCTAssertTrue(typo.status == 1 && typo.output.contains("sise"), typo.output)
        // A command-line agent may already be in a sandbox, where a second one cannot start.
        let nested = try await popagent(["plugin_test", "source=-"], input: "paio 1\nname: A\n--- shell\necho hi", sandbox: "(version 1)(allow default)(deny file-write* (subpath \"/Users\"))")
        XCTAssertEqual(nested.status, 1)
        XCTAssertTrue(nested.output.localizedCaseInsensitiveContains("outside the sandbox") || nested.output.contains("在沙盒外"), nested.output)
    }

    /// An agent that gives up on a call ends `popagent`, and the plugin must not go on without anyone watching.
    func testEndingPopagentEndsThePlugin() async throws {
        service.start()
        settings.agentAccessEnabled = true
        let mark = "4\(Int.random(in: 1_000_000...9_999_999))"
        /// Waits up to five seconds for that many programs with the mark: `popagent`, whose arguments show it, and the script's `sleep`.
        func count(becomes expected: Int) async throws -> Bool {
            for _ in 0..<50 {
                let list = Process(), out = Pipe()
                list.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
                list.arguments = ["-f", "sleep \(mark)"]
                list.standardOutput = out
                try list.run()
                if String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").count == expected { return true }
                try await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
        let process = Process()
        process.executableURL = popagentURL
        process.arguments = ["plugin_test", "source=paio 1\nname: A\n--- shell\nsleep \(mark)"]
        process.environment = ["POPAGENT_SOCKET": AgentSocket.path(in: settings.supportDirectoryURL)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let isStarted = try await count(becomes: 2)
        XCTAssertTrue(isStarted)
        process.terminate()
        let isEnded = try await count(becomes: 0)
        XCTAssertTrue(isEnded)
    }

    // MARK: Backup

    func testImportedBackupCannotOpenAccess() throws {
        let other = AppSettings(customDirectory: dir.appendingPathComponent("other"))
        other.agentAccessEnabled = true
        other.agentCapabilities = Set(AgentCapability.allCases)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(AppSettings.BackupBundle.self, from: other.exportBackupData(plugins: []))
        _ = settings.applyImportedSettings(bundle.settings)
        XCTAssertFalse(settings.agentAccessEnabled)
        XCTAssertEqual(settings.agentCapabilities, AgentCapability.defaults)
    }

    // MARK: Rule Block

    func testRuleBlockKeepsTheUsersTextAndRefusesBrokenMarkers() throws {
        let mine = "# 我的规则\n\n- 用中文\n"
        let old = AgentRuleFile.block(helperPath: "/old/popagent"), new = AgentRuleFile.block(helperPath: "/new/popagent")
        let added = try AgentRuleFile.updating(mine, block: old)
        XCTAssertTrue(added.hasPrefix(mine))
        let updated = try AgentRuleFile.updating(added + "\n尾部\n", block: new)
        XCTAssertFalse(updated.contains("/old/popagent"))
        XCTAssertEqual(updated.components(separatedBy: AgentRuleFile.begin).count, 2)
        XCTAssertEqual(try AgentRuleFile.updating(updated, block: new), updated)
        XCTAssertEqual(try AgentRuleFile.updating(updated, block: nil), mine + "\n尾部\n")
        XCTAssertEqual(try AgentRuleFile.updating(added, block: nil), mine)
        XCTAssertThrowsError(try AgentRuleFile.updating("a\n\(AgentRuleFile.begin)\nb", block: new))
        XCTAssertThrowsError(try AgentRuleFile.updating("a\n\(AgentRuleFile.end)\nb", block: nil))
    }

    func testConfigWritesFollowSymlinksAndKeepTheMode() throws {
        let fm = FileManager.default
        let real = dir.appendingPathComponent("dotfiles.md"), link = dir.appendingPathComponent("AGENTS.md")
        XCTAssertTrue(fm.createFile(atPath: real.path, contents: Data("旧\n".utf8), attributes: [.posixPermissions: 0o600]))
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        try AgentRuleFile.write(AgentRuleFile.block(helperPath: "/x"), to: link)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), real.path)
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).hasPrefix("旧\n"))
        XCTAssertEqual(try fm.attributesOfItem(atPath: real.path)[.posixPermissions] as? Int, 0o600)
    }

    func testSkillIsSharedLinkedForClaudeAndRemovedWithoutTouchingOthers() throws {
        let fm = FileManager.default
        let setup = AgentSetup(home: dir, helperPath: "/usr/bin/true"), moved = AgentSetup(home: dir, helperPath: "/usr/bin/false")
        let shared = dir.appendingPathComponent(".agents/skills/popallinone/SKILL.md"), claude = dir.appendingPathComponent(".claude/skills/popallinone")
        try setup.install()
        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent(".claude").path), "No Claude Code here, so no folder for it")

        // Agents drop a skill whose frontmatter breaks the format.
        let lines = setup.skill.components(separatedBy: "\n")
        XCTAssertEqual(lines[0], "---")
        XCTAssertEqual(lines[1], "name: popallinone")
        XCTAssertEqual(lines[3], "---")
        let description = lines[2].dropFirst("description: ".count)
        XCTAssertLessThanOrEqual(description.count, 1024)
        XCTAssertFalse(description.contains(": ") || description.contains(" #"), "Would need quoting in YAML")

        try fm.createDirectory(at: dir.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        moved.refreshIfInstalled()
        XCTAssertTrue(try String(contentsOf: claude.appendingPathComponent("SKILL.md"), encoding: .utf8).contains("/usr/bin/false"))
        try setup.remove()
        XCTAssertFalse(setup.isInstalled)
        XCTAssertFalse(fm.fileExists(atPath: shared.deletingLastPathComponent().path))
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: claude.path))
        setup.refreshIfInstalled()
        XCTAssertFalse(setup.isInstalled, "A launch must not bring back a removed skill")

        try AgentConfigFile.write(Data("别人的".utf8), to: shared)
        XCTAssertThrowsError(try setup.install())
        try setup.remove()
        XCTAssertEqual(try String(contentsOf: shared, encoding: .utf8), "别人的")
    }

    func testSkillWhenClaudeSharesTheSameFolder() throws {
        let fm = FileManager.default
        let real = dir.appendingPathComponent("synced")
        for name in [".agents", ".claude"] {
            try fm.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
            try fm.createDirectory(at: real, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: dir.appendingPathComponent("\(name)/skills"), withDestinationURL: real)
        }
        let setup = AgentSetup(home: dir, helperPath: "/usr/bin/true")
        try setup.install()
        try setup.install()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: real.path), ["popallinone"])
        try setup.remove()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: real.path), [])
    }

    // MARK: popagent, End to End

    private var popagentURL: URL { Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("popagent") }

    private func popagent(_ arguments: [String], input: String = "", sandbox: String? = nil) async throws -> (status: Int32, output: String) {
        let tool = popagentURL
        let socket = AgentSocket.path(in: settings.supportDirectoryURL)
        return try await Task.detached {
            let process = Process()
            process.executableURL = sandbox == nil ? tool : URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = (sandbox.map { ["-p", $0, tool.path] } ?? []) + arguments
            process.environment = ["POPAGENT_SOCKET": socket]
            let stdin = Pipe(), stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            process.standardError = stdout
            try process.run()
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            let output = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: output, as: UTF8.self))
        }.value
    }

    func testPopagentSpeaksBothMCPGenerationsAndTheCommandLine() async throws {
        _ = recordText("季度预算")
        settings.agentCapabilities = [.historyText]
        service.start()
        let socket = AgentSocket.path(in: settings.supportDirectoryURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket), "Off means nothing listens")
        settings.agentAccessEnabled = true
        XCTAssertNil(service.listenError)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: socket)[.posixPermissions] as? Int, 0o600)

        let session = try await popagent(["mcp"], input: """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"tester"}}}
        {"jsonrpc":"2.0","method":"notifications/initialized"}
        {"jsonrpc":"2.0","id":2,"method":"tools/list"}
        {"jsonrpc":"2.0","id":3,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}}}
        {"jsonrpc":"2.0","id":4,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1999-01-01"}}}
        {"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"history_search","arguments":{"query":null,"limit":5}}}

        """)
        var replies: [Int: [String: Any]] = [:]
        for line in session.output.split(separator: "\n") {
            let message = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], String(line))
            replies[try XCTUnwrap(message["id"] as? Int)] = message
        }
        XCTAssertEqual(replies.count, 5, "A notification gets no answer")
        XCTAssertEqual((replies[1]?["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual(((replies[2]?["result"] as? [String: Any])?["tools"] as? [Any])?.count, AgentTool.all.count)
        XCTAssertEqual(((replies[3]?["result"] as? [String: Any])?["supportedVersions"] as? [String])?.first, "2026-07-28")
        XCTAssertEqual((replies[4]?["error"] as? [String: Any])?["code"] as? Int, -32022)
        let content = (replies[5]?["result"] as? [String: Any])?["content"] as? [[String: Any]]
        XCTAssertTrue((content?.first?["text"] as? String)?.contains("季度预算") == true, session.output)
        XCTAssertEqual(service.log.first?.client, "tester")

        let shell = try await popagent(["history_search", "query=预算"])
        XCTAssertEqual(shell.status, 0)
        XCTAssertTrue(shell.output.contains("季度预算"))
        let typo = try await popagent(["history_search", "qurey=预算"])
        XCTAssertEqual(typo.status, 1)
        XCTAssertTrue(typo.output.contains("query"))

        let blocked = try await popagent(["history_search"], sandbox: "(version 1)(allow default)(deny network*)")
        XCTAssertEqual(blocked.status, 1)
        XCTAssertTrue(
            blocked.output.localizedCaseInsensitiveContains("sandbox") || blocked.output.contains("沙盒"),
            "Must not blame the switch: \(blocked.output)"
        )

        settings.agentAccessEnabled = false
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket))
        let off = try await popagent(["history_search"])
        XCTAssertEqual(off.status, 1)
    }
}

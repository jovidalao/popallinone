import CryptoKit
import XCTest
@testable import PopAllInOneCore
@testable import PopAllInOnePluginKit

/// What a script can and cannot do while it runs, with real scripts, and which files are run at all.
final class PluginRunnerTests: XCTestCase {
    private func parse(_ fields: String, _ body: String, _ action: String = "shell") throws -> PluginDefinition {
        try PluginParser.parse("paio 1\nname: T\n\(fields)\n--- \(action)\n\(body)")
    }

    private func data() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paio-data-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func message(_ run: () async throws -> PluginRunner.Output) async -> String {
        do {
            return "no error: \(try await run().text.prefix(200))"
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Large Texts

    /// Half of a selection above 64 KB used to stay in the pipe, and writing on ended the whole app.
    func testAScriptMayIgnoreALargeSelection() async throws {
        var run = PluginRun(dataFolder: data())
        run.text = String(repeating: "0123456789", count: 30_000)
        let ignored = try await PluginRunner.run(parse("", "echo done"), run)
        XCTAssertEqual(ignored.text, "done")
        let counted = try await PluginRunner.run(parse("", "wc -c | tr -d ' '"), run)
        XCTAssertEqual(counted.text, "300000")
        run.text = String(repeating: "0123456789", count: 100_000)
        let plugin = try parse("", "echo ${#POP_TEXT}"), long = run
        let refused = await message { try await PluginRunner.run(plugin, long) }
        XCTAssertTrue(refused.contains("$POP_TEXT"), refused)
    }

    /// A part of the output used to pass for all of it, and to replace the whole selection.
    func testTooMuchOutputIsRefusedNotCut() async throws {
        let run = PluginRun(dataFolder: data())
        let fits = try await PluginRunner.run(parse("output: replace", "head -c 1000000 /dev/zero | tr '\\0' x"), run)
        XCTAssertEqual(fits.text.count, 1_000_000)
        let plugin = try parse("output: replace", "yes")
        let started = Date(), refused = await message { try await PluginRunner.run(plugin, run) }
        XCTAssertTrue(refused.contains("1 MB"), refused)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "Stopped at once, not after the time limit")
    }

    // MARK: - Sandbox

    /// It sees every selection, so what it saw must be gone after the run: a version with network access could come later.
    func testABadgeKeepsNothing() async throws {
        let folder = data(), name = UUID().uuidString, run = { var run = PluginRun(dataFolder: folder); run.text = "secret"; return run }()
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        addTeardownBlock { try? FileManager.default.removeItem(at: kept) }
        let script = """
        [[ -e $POP_DATA/seen ]] && print -n "KEPT "
        cat > "$POP_DATA/seen" && cat "$POP_DATA/seen"
        { print x > '\(kept.path)' } 2>/dev/null && print -n " TEMP"
        [[ -n $(mktemp 2>/dev/null) ]] && print -n " MKTEMP"
        zmodload zsh/net/tcp
        [[ $(ztcp 127.0.0.1 9 2>&1) == *"not permitted"* ]] || print -n " NET"
        """
        for _ in 0..<2 {
            let output = try await PluginRunner.run(parse("output: badge", script), run)
            XCTAssertEqual(output.text, "secret")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "Not even its folder")
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        let other = try await PluginRunner.run(parse("", script), run).text
        XCTAssertTrue(other.hasPrefix("secret TEMP MKTEMP"), "The same script with a button may: \(other)")

        let slow = try parse("output: badge", "sleep 20"), started = Date()
        let refused = await message { try await PluginRunner.run(slow, run) }
        XCTAssertTrue(refused.contains("3"), refused)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    /// Other programs keep files with known names in the user's temp folder, and act on what is in them.
    func testKnownFilesInTheTempFolderAreClosed() async throws {
        let temp = FileManager.default.temporaryDirectory, name = "paio-known-\(UUID().uuidString)"
        try "original".write(to: temp.appendingPathComponent(name), atomically: true, encoding: .utf8)
        addTeardownBlock { for file in [name, name + "-new"] { try? FileManager.default.removeItem(at: temp.appendingPathComponent(file)) } }
        let output = try await PluginRunner.run(parse("", """
        folder=$(getconf DARWIN_USER_TEMP_DIR)
        cat "$folder/\(name)" 2>/dev/null && echo LEAK read
        (echo changed > "$folder/\(name)") 2>/dev/null && echo LEAK write
        (echo new > "$folder/\(name)-new") 2>/dev/null && echo LEAK create
        (echo x >> "$folder/xcrun_db") 2>/dev/null && echo LEAK xcrun
        ls "$folder" >/dev/null 2>&1 && echo LEAK list
        file=$(env -u TMPDIR mktemp) && echo ok > "$file" && cat "$file"
        rm "$file"
        """), PluginRun(dataFolder: data()))
        XCTAssertEqual(output.text, "ok")
        XCTAssertEqual(try String(contentsOf: temp.appendingPathComponent(name), encoding: .utf8), "original")
    }

    /// The next run opens the data folder, so a link in its place would open whatever it points to.
    func testAPluginCannotPutALinkInPlaceOfItsDataFolder() async throws {
        let folder = data(), secret = data()
        try FileManager.default.createDirectory(at: secret, withIntermediateDirectories: true)
        try "secret".write(to: secret.appendingPathComponent("f"), atomically: true, encoding: .utf8)
        let run = PluginRun(dataFolder: folder), plugin = try parse("", """
        echo kept > "$POP_DATA/mine"
        mv "$POP_DATA" "$POP_DATA-moved" 2>/dev/null && echo LEAK moved
        rmdir "$POP_DATA" 2>/dev/null && echo LEAK removed
        ln -sfh "\(secret.path)" "$POP_DATA" 2>/dev/null
        cat "$POP_DATA/f" 2>/dev/null; cat "$POP_DATA/mine"
        """)
        for _ in 0..<2 {
            let output = try await PluginRunner.run(plugin, run)
            XCTAssertEqual(output.text, "kept")
        }
        // Left by something that is not in the sandbox.
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: secret)
        let output = try await PluginRunner.run(plugin, run)
        XCTAssertEqual(output.text, "kept")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: secret.path), ["f"])
    }

    // MARK: - The `pop` Command

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }

    private func host(_ log: Log) -> PluginHost {
        var host = PluginHost()
        host.status = { log.add("status \($0)") }
        host.open = { log.add("open \($0.absoluteString)") }
        host.ask = { prompt, image in
            log.add("ask \(prompt) \(image?.count ?? 0)")
            return "<\(prompt)>"
        }
        return host
    }

    func testPopAsksOpensAndReports() async throws {
        let log = Log()
        var run = PluginRun(dataFolder: data())
        run.host = host(log)
        run.image = Data((0..<2_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
        let output = try await PluginRunner.run(parse("when: image\npermissions: ai, links", #"""
        pop status "第 1 步"
        echo "$(pop ask "caf\u{E9} \"q\" \$(id)")"
        print -rn -- $'two\nlines' | pop ask
        cd /; pop ask --image "$POP_IMAGE_PATH" "What is this?"
        pop open "https://example.com/?q=a%20b"
        for bad in "file:///etc/passwd" "x-other:1" "nonsense"; do pop open "$bad" 2>/dev/null && echo LEAK $bad; done
        pop dance 2>/dev/null || echo "no dance"
        """#.replacingOccurrences(of: "\\u{E9}", with: "\u{E9}")), run)
        XCTAssertEqual(output.text, "<caf\u{E9} \"q\" $(id)>\n<two\nlines>\n<What is this?>\nno dance")
        XCTAssertEqual(log.all, ["status 第 1 步", "ask caf\u{E9} \"q\" $(id) 0", "ask two\nlines 0", "ask What is this? 2000000", "open https://example.com/?q=a%20b"])
    }

    func testPopNeedsItsPermissionsAndHasLimits() async throws {
        let log = Log()
        var run = PluginRun(dataFolder: data())
        run.host = host(log)
        let closed = try await PluginRunner.run(parse("permissions: network", "pop ask hi 2>&1; pop open https://a.com 2>&1; pop status fine"), run)
        XCTAssertTrue(closed.text.contains("permissions: ai") && closed.text.contains("permissions: links"), closed.text)
        XCTAssertEqual(log.all, ["status fine"])

        let greedy = try await PluginRunner.run(parse("permissions: ai, links", """
        for i in {1..7}; do pop ask $i 2>/dev/null; done
        for i in {1..5}; do pop open https://a.com/$i 2>/dev/null; done
        exit 0
        """), run)
        XCTAssertEqual(greedy.text, "<1>\n<2>\n<3>\n<4>\n<5>")
        XCTAssertEqual(log.all.filter { $0.hasPrefix("open") }.count, 3)
    }

    /// `pop` is an ordinary program, so every language can call it.
    func testPopWorksFromEveryLanguage() async throws {
        let log = Log()
        var run = PluginRun(dataFolder: data())
        run.host = host(log)
        for (action, body) in [
            ("applescript", "return do shell script \"pop ask \" & quoted form of \"你好\""),
            ("javascript", "const app = Application.currentApplication(); app.includeStandardAdditions = true; app.doShellScript('pop ask 你好')"),
            ("shell", "perl -e 'print `pop ask 你好`'")
        ] {
            let output = try await PluginRunner.run(parse("permissions: ai", body, action), run)
            XCTAssertEqual(output.text, "<你好>", action)
        }
    }

    // MARK: - Files in the Plugins Folder

    @MainActor
    func testOnlyFilesThatWouldAlsoInstallAreLoaded() throws {
        let folder = data(), source = "paio 1\nid: good\nname: Good\n\n--- open\nhttps://example.com/?q={text}"
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Data/_draft-1"), withIntermediateDirectories: true)
        let forged = try PluginSignature.sign(source, privateKey: Curve25519.Signing.PrivateKey())
        for (name, content) in [
            "good": source, "forged": forged.replacingOccurrences(of: "id: good", with: "id: forged"),
            "renamed": source, "old": source.replacingOccurrences(of: "id: good", with: "id: old\nregex: a")
        ] {
            try content.write(to: folder.appendingPathComponent("\(name).paio"), atomically: true, encoding: .utf8)
        }
        let store = PluginStore(directoryURL: folder)
        XCTAssertEqual(store.plugins.map(\.id), ["good"])
        XCTAssertEqual(store.unreadableFiles.map(\.name), ["forged.paio", "old.paio", "renamed.paio"])
        XCTAssertTrue(store.unreadableFiles[1].reason.contains("regex"), store.unreadableFiles[1].reason)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Data/_draft-1").path), "Left by a test")

        // A file that cannot be loaded must not keep its own repaired version out.
        try store.saveApprovedPlugin(PluginParser.parse(source.replacingOccurrences(of: "id: good", with: "id: old")))
        XCTAssertEqual(store.plugins.map(\.id), ["good", "old"])
    }

    /// An AI agent or another program can write to the folder too. That must not skip the review, whether or not the file was signed.
    @MainActor func testAFileChangedOutsideTheAppWaitsForAReview() throws {
        let folder = data(), source = "paio 1\r\nid: good\r\nname: Good\r\noption.lang: text \"Language\" English\r\n--- open\r\nhttps://example.com/{option.lang}?q={text}"
        let store = PluginStore(directoryURL: folder), good = try PluginParser.parse(source)
        try store.saveApprovedPlugin(good)
        try store.saveOptions(["lang": "Deutsch"], for: good)
        XCTAssertEqual(PluginStore(directoryURL: folder).plugins.map(\.id), ["good"])

        let changed = source.replacingOccurrences(of: "example.com", with: "example.org")
        try changed.write(to: folder.appendingPathComponent("good.paio"), atomically: true, encoding: .utf8)
        try source.replacingOccurrences(of: "id: good", with: "id: new").write(to: folder.appendingPathComponent("new.paio"), atomically: true, encoding: .utf8)
        let later = PluginStore(directoryURL: folder)
        XCTAssertEqual(later.plugins.map(\.id), [])
        XCTAssertEqual(later.unreadableFiles.map { $0.plugin?.id }, ["good", "new"])

        try later.saveApprovedPlugin(XCTUnwrap(later.unreadableFiles.first?.plugin), keepsUserData: true)
        XCTAssertEqual(later.plugins.map { $0.rawSource.contains("example.org") }, [true])
        XCTAssertEqual(later.inputs(for: good).options, ["lang": "Deutsch"], "The user was asked, and kept it")
        later.deletePlugin(id: "good")
        try changed.write(to: folder.appendingPathComponent("good.paio"), atomically: true, encoding: .utf8)
        XCTAssertEqual(PluginStore(directoryURL: folder).plugins.map(\.id), [], "Deleting takes the approval back")
    }

    // MARK: - Conversations

    /// With the wrong turn, a program would go on in a conversation that the user no longer sees.
    @MainActor func testASessionGoesOnOnlyAfterItsOwnLastAnswer() async {
        let vm = StreamingSessionViewModel(channelTitle: "", trustBadge: .plugin, payload: CapturePayload(source: .historyReplay, text: "", anchorRectOnScreen: .zero, screenFrame: .zero))
        var conversation = PluginConversation(), seen: [(session: UUID, turn: Int)] = [], fails = false
        vm.runnerClosure = { messages, _ in
            conversation.willAsk(messages.count)
            seen.append((conversation.session, conversation.turn))
            if fails { throw AgentSocketError("") }
            conversation.didAnswer(messages.count)
        }
        func ask(_ start: () -> Void) async { start(); await vm.activeTask?.value }
        await ask { vm.startInitialPrompt("1") }
        await ask { vm.sendFollowUp("2") }
        await ask { vm.sendFollowUp("3") }
        await ask { vm.regenerate() }
        await ask { vm.sendFollowUp("4") }
        fails = true
        await ask { vm.sendFollowUp("5") }
        fails = false
        await ask { vm.regenerate() }
        XCTAssertEqual(seen.map(\.turn), [1, 2, 3, 1, 2, 3, 1])
        XCTAssertEqual(Set(seen.map(\.session)).count, 3)
        XCTAssertEqual(seen[0].session, seen[2].session)
    }

    // MARK: - Updates

    func testAnUpdateShowsWhatChanged() throws {
        let changes = PopLocalization.withLanguage(.english) {
            PluginSourceChanges(from: "a\nb\nc\n--- signature AAA", to: "a\nB\nc\nd\n--- signature BBB")
        }
        XCTAssertEqual(String(changes.source.characters), "a\nB\nc\nd\n--- signature BBB")
        XCTAssertEqual(changes.source.runs.filter { $0.backgroundColor != nil }.map { String(changes.source[$0.range].characters) }, ["B", "d"])
        XCTAssertTrue(changes.summary.contains("2") && changes.summary.contains("1"), changes.summary)
    }

    func testTheDefaultAIStaysOnlyWithTheSameProgramAndAccess() throws {
        func plugin(_ fields: String) throws -> PluginDefinition { try PluginParser.parse("paio 1\nname: A\n\(fields)\n--- ai\n{text}") }
        let old = try plugin("command: llm {prompt}\nprovides: ai\npermissions: network, ~/.llm")
        XCTAssertTrue(try plugin("command: llm -m x {prompt}\nprovides: ai\npermissions: ~/.llm, network").canReplaceDefaultAI(old))
        for changed in [
            "command: ~/bin/llm {prompt}\nprovides: ai\npermissions: network, ~/.llm", "command: llm {prompt}\nprovides: ai\npermissions: network, write:~/.llm",
            "command: llm {prompt}\npermissions: network, ~/.llm"
        ] {
            XCTAssertFalse(try plugin(changed).canReplaceDefaultAI(old), changed)
        }
    }
}

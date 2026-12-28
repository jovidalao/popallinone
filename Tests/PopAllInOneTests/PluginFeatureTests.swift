import XCTest
@testable import PopAllInOneCore
@testable import PopAllInOnePluginKit

/// Programs, options, questions, icons, folders and what can be done with the result.
final class PluginFeatureTests: XCTestCase {
    private static let icon = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M4 4h16v16H4z"/></svg>"#

    private func parse(_ fields: String, _ action: String = "--- ai\nExplain {text}") throws -> PluginDefinition {
        try PluginParser.parse("paio 1\nname: T\n\(fields)\n\(action)")
    }

    private func errors(_ fields: String, _ action: String) -> [String] {
        let source = "paio 1\nid: test-plugin\nname: T\ndescription: D\nauthor: A\nversion: 1.0.0\n\(fields)\n\(action)"
        return PopLocalization.withLanguage(.english) { PluginLinter.issues(in: source).filter { $0.severity == .error }.map(\.message) }
    }

    // MARK: - Format

    func testEverythingSurvivesARoundTrip() throws {
        let source = """
        paio 1
        id: local-llama
        name: Llama
        when: text, image
        apps: com.apple.Safari, com.apple.mail
        command: ollama run {option.model} "{prompt}" --image {image} --host {option.host}
        provides: ai
        ask: choice "Tone" Friendly | Formal = very formal
        option.model: choice "Model" Small = llama3.2 | Large = llama3.3:70b
        option.lang: text "Language" English
        option.host: text optional "Server"
        permissions: localhost, localhost:8080, ~/.ollama, write:~/Library/Application Support/Llama
        timeout: 120
        output: replace

        --- icon
        \(Self.icon)

        --- ai
        In {option.lang}, {ask}: {text}
        """
        let plugin = try PluginParser.parse(source)
        XCTAssertEqual(plugin.programName, "ollama")
        XCTAssertTrue(plugin.isScriptPlugin, "Starting a program is held to every rule for scripts")
        XCTAssertEqual(plugin.permissions, [.localhost])
        XCTAssertEqual(plugin.ports, [8080])
        XCTAssertEqual(plugin.folders.map(\.path), ["~/.ollama", "~/Library/Application Support/Llama"])
        XCTAssertEqual(plugin.folders.map(\.canWrite), [false, true])
        XCTAssertEqual(plugin.options.map(\.key), ["model", "lang", "host"], "Options keep the order of the file")
        XCTAssertEqual(plugin.options.map(\.isRequired), [false, false, false])
        XCTAssertTrue(plugin.belongs(inApp: "com.apple.safari") && !plugin.belongs(inApp: "com.apple.Notes") && !plugin.belongs(inApp: nil))
        XCTAssertEqual(plugin.options[0].choices.map(\.value), ["llama3.2", "llama3.3:70b"])
        XCTAssertEqual(plugin.question?.choices.last, .init(label: "Formal", value: "very formal"))
        XCTAssertEqual(PluginSerializer.serialize(plugin), source.replacingOccurrences(of: "    ", with: ""))
        XCTAssertThrowsError(try PluginParser.parseForSelectionInstall(source))
    }

    // MARK: - A script as an AI

    func testAScriptCanAnswerPromptsLikeAnyOtherAI() async throws {
        let script = """
        --- python
        import json, os, sys
        turns = json.load(open(os.environ["POP_MESSAGES_PATH"]))
        print(os.environ["POP_PROMPT"] == sys.stdin.read(), [t["role"] for t in turns], turns[-1]["content"], os.environ["POP_TEXT"])
        """
        let plugin = try parse("provides: ai", script)
        XCTAssertEqual(plugin.outputHandling, .panel, "An answer belongs in the panel")
        XCTAssertEqual(plugin.promptTemplate, "{text}", "Its own button asks what is selected")
        XCTAssertEqual(plugin.timeoutSeconds, 300)
        XCTAssertEqual(try PluginParser.parse(PluginSerializer.serialize(plugin)).providesAI, true)
        XCTAssertTrue(plugin.capabilities.contains { $0.text.contains("「T」") || $0.text.contains("\"T\"") }, "The install window says so")
        XCTAssertThrowsError(try parse("provides: ai\noutput: image", script))
        XCTAssertThrowsError(try parse("provides: ai", "--- open\nhttps://a.com"))

        let first = try await PluginRunner.run(plugin, payload: payload("x"), prompt: "Résumé 한국어 $(id)")
        XCTAssertEqual(first.text, "True ['user'] Résumé 한국어 $(id) x")
        let later = try await PluginRunner.run(plugin, payload: payload("x"), prompt: "all", messages: [("user", "a"), ("assistant", "b"), ("user", "c")])
        XCTAssertEqual(later.text, "True ['user', 'assistant', 'user'] c x")

        // `system attribute` garbles everything but English, so the guide tells authors to use `printenv`.
        let apple = try parse("provides: ai", "--- applescript\nreturn do shell script \"printenv POP_PROMPT\"")
        let answer = try await PluginRunner.run(apple, payload: payload("x"), prompt: "你好 é")
        XCTAssertEqual(answer.text, "你好 é")
        let plain = try await PluginRunner.run(try parse("output: panel", "--- shell\necho \"[$POP_PROMPT$POP_MESSAGES_PATH]\""), payload: payload("x"), prompt: "p")
        XCTAssertEqual(plain.text, "[]", "Only a script that answers prompts gets one")
    }

    func testThePluginIsFoundInAnAIsReply() throws {
        let file = "paio 1\nname: A\n\n--- ai\nReturn a code block:\n```\n{text}\n```"
        XCTAssertEqual(PluginParser.source(inReply: "Sure! Here it is:\n\n````paio\n\(file)\n````\nInstall Ollama first."), file)
        XCTAssertEqual(PluginParser.source(inReply: file), file)
        XCTAssertThrowsError(try PluginParser.parse(PluginParser.source(inReply: "I cannot do that."))) { XCTAssertEqual($0 as? PluginParseError, .missingHeaderMarker) }
    }

    @MainActor
    func testAGuessedIconNameIsReported() throws {
        XCTAssertNil(try parse("icon: kubai:bot").iconProblem)
        XCTAssertNil(try parse("icon: symbol:globe").iconProblem)
        XCTAssertNotNil(try parse("icon: kubai:super-robot").iconProblem)
        for language in [ResolvedLanguage.english, .simplifiedChinese] {
            let guide = language == .english ? PluginDeveloperGuide.englishMarkdown : PluginDeveloperGuide.chineseMarkdown
            let line = try XCTUnwrap(guide.components(separatedBy: "\n").first { $0.contains("`search`, `globe`") || $0.contains("`search`、`globe`") })
            for name in line.split(separator: "`").map(String.init) where name.range(of: "^[a-z0-9-]+$", options: .regularExpression) != nil {
                XCTAssertNil(try parse("icon: kubai:\(name)").iconProblem, name)
            }
        }
    }

    func testMistakesAreRefusedNotGuessed() {
        for fields in [
            "command: sh -c \"{prompt}\"", "command: /usr/bin/env ollama", "command: python3.12 x.py", "command: {option.bin} {prompt}",
            "command: ollama \"run", "command: ../evil {prompt}", "command: ollama {text}", "command: ollama run x\napp: com.openai.chat",
            "app: Terminal", "provides: ai", "provides: ocr\ncommand: ollama", "output: terminal\ncommand: claude {prompt}",
            "output: copy", "output: image", "timeout: 4", "timeout: 3600", "timeout: soon", "ask: secret \"Key\"", "ask: choice \"One\" a",
            "option.a: number \"N\"", "option.a: text Name", "option.A-b: text \"A\"", "option.a: secret \"Key\" abc", "option.a: choice \"C\" x | x"
        ] {
            XCTAssertThrowsError(try parse(fields), fields)
        }
        XCTAssertThrowsError(try parse("command: ollama run x", "--- shell\necho"), "Only a prompt can be answered")
        XCTAssertThrowsError(try parse("", "--- open\n{option.site}/{text}"), "An option must not choose the scheme")
        XCTAssertNoThrow(try parse("command: claude {prompt}\noutput: terminal\npermissions: full"))
    }

    func testABadgeGetsTheTextAndNothingElse() throws {
        let script = "--- shell\nwc -w"
        let plugin = try parse("output: badge\nmatch: \\d\napps: com.apple.Safari\noption.a: text \"A\" x\noption.b: text optional \"B\"", script)
        XCTAssertEqual(plugin.outputHandling, .badge)
        XCTAssertEqual(try PluginParser.parse(PluginSerializer.serialize(plugin)).outputHandling, .badge)
        XCTAssertTrue(plugin.capabilities.contains { $0.isRisky && $0.iconKey == "eye" }, "The install window says that it runs by itself")
        for fields in [
            "permissions: network", "permissions: localhost:1", "permissions: ~/Notes", "permissions: page", "permissions: full", "ask: text \"Q\"", "timeout: 60",
            "when: image", "when: url, image", "option.a: text \"A\"", "option.a: secret optional \"Key\"", "provides: ai"
        ] {
            XCTAssertThrowsError(try parse("output: badge\n\(fields)", script), fields)
            XCTAssertThrowsError(try parse("\(fields)\noutput: badge", script), fields)
        }
        XCTAssertThrowsError(try parse("output: badge"), "A prompt is never sent without a click")
        XCTAssertThrowsError(try parse("output: badge\ncommand: ollama run x"))
        XCTAssertThrowsError(try parse("output: badge", "--- open\nhttps://a.com/{text}"))
    }

    func testPublishingRulesForPlaceholders() {
        XCTAssertEqual(errors("option.site: text \"Site\" jira.example.com", "--- open\nhttps://{option.site}/browse/{text}"), [])
        XCTAssertEqual(errors("ask: text \"Q\"", "--- open\nhttps://{ask}.example.com/{text}").count, 1, "What is typed must not pick the server")
        XCTAssertEqual(errors("", "--- ai\n{ask} {text}").count, 1)
        XCTAssertEqual(errors("", "--- ai\n{option.x} {text}").count, 1)
        XCTAssertEqual(errors("option.k: secret \"Key\"", "--- ai\n{option.k} {text}").count, 1)
        XCTAssertEqual(errors("when: image\ncommand: ollama run llava {prompt}", "--- ai\nDescribe").count, 1)
        XCTAssertEqual(errors("icon: kubai:bot\n--- icon\n\(Self.icon)", "--- ai\n{text}").count, 1)
        XCTAssertEqual(errors("option.k: secret \"Key\"\npermissions: network\noutput: ai\ntimeout: 60", "--- shell\necho \"$POP_TEXT\""), [])
    }

    // MARK: - Icon

    func testOnlyPlainShapesPassAsAnIcon() throws {
        XCTAssertNoThrow(try PluginIcon.validate("<?xml version=\"1.0\"?>\n<!-- made by hand -->\n" + Self.icon))
        XCTAssertTrue(try PluginIcon.validate("<svg viewBox='0 0 9 9'><title>A b</title><g><circle cx='4' cy='4' r='3'/></g></svg>").contains("xmlns="))
        let head = #"<svg viewBox="0 0 24 24">"#
        for bad in [
            "", "text", head, head + "</svg>", #"<svg><path d="M0 0"/></svg>"#, Self.icon + Self.icon, Self.icon + "x",
            head + #"<script>alert(1)</script></svg>"#, head + #"<path d="M0 0" onload="x()"/></svg>"#, head + #"<image href="https://x.dev/a.png"/></svg>"#,
            head + ##"<use xlink:href="#a"/></svg>"##, head + ##"<path fill="url(#a)" d="M0 0"/></svg>"##, head + #"<path style="fill:red" d="M0 0"/></svg>"#,
            head + #"<style>*{}</style><path d="M0 0"/></svg>"#, head + #"<foreignObject/></svg>"#, head + "<text>hi</text></svg>",
            head + #"<g><path d="M0 0"/></svg>"#, head + #"<path d="M0 0">oops</path></svg>"#, head + ##"<path d="&#x3C;"/></svg>"##,
            #"<!DOCTYPE svg [<!ENTITY a "b">]>"# + Self.icon, head + #"<path d=""# + String(repeating: "1 ", count: 5000) + #""/></svg>"#
        ] {
            XCTAssertThrowsError(try PluginIcon.validate(bad), String(bad.prefix(120)))
        }
        XCTAssertFalse(PluginIcon.hasOwnColors(Self.icon))
        XCTAssertFalse(PluginIcon.hasOwnColors(head + #"<path fill="none" stroke="currentColor" d="M0 0"/></svg>"#))
        XCTAssertTrue(PluginIcon.hasOwnColors(head + ##"<path fill="#D97757" d="M0 0"/></svg>"##))
    }

    @MainActor
    func testIconsAreDrawn() throws {
        let plugin = try parse("--- icon\n\(Self.icon)")
        XCTAssertEqual(plugin.toActionDescriptor().icon, .svg(Self.icon))
        let image = try XCTUnwrap(plugin.actionIcon.menuImage)
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 16, height: 16))
        XCTAssertEqual(ActionIcon.parse("app:com.apple.finder"), .app("com.apple.finder"))
        XCTAssertNotNil(ActionIcon.app("com.apple.finder").menuImage)
        XCTAssertNotNil(ActionIcon.app("com.example.missing").menuImage, "Falls back to the puzzle piece")
        XCTAssertNotEqual(ActionIcon.parse("svg:\(Self.icon)"), .svg(Self.icon), "A drawing comes only from the checked section")
    }

    // MARK: - Folders

    func testFoldersThatMustStayClosed() throws {
        for good in ["~/.ollama", "~/.gemini", "~/.config/goose", "~/Library/Application Support/LM Studio", "~/Notes/Work", "~/Notes/skills"] {
            XCTAssertEqual(try PluginFolder(good).path, good)
            XCTAssertTrue(try PluginFolder("write:\(good)").canWrite)
        }
        for program in ["~/.cargo/bin", "~/.local/bin", "~/bin", "~/.oh-my-zsh/custom", "~/.vscode/extensions", "~/.config/fish/config.fish",
                        "~/.claude.json", "~/.claude/skills/x", "~/.codex/config.toml", "~/.gemini/Settings.json", "~/.config/goose/config.yaml", "~/library/Application Support/Tool/Plugins"] {
            XCTAssertNoThrow(try PluginFolder(program), program)
            XCTAssertThrowsError(try PluginFolder("write:\(program)"), "\(program) decides what runs outside the sandbox")
        }
        for bad in [
            "~", "~/", "/etc", "~/..", "~/a/../.ssh", "~/./.ssh", "~/.ssh", "~/.SSH/keys", "~/.aws/credentials", "~/.zshrc", "~/.config",
            "~/Library", "~/Library/LaunchAgents", "~/Library/Keychains", "~/Library/Preferences", "~/library/application support",
            "~/Library/Application Support/PopAllInOne/Plugins", "~/Library/Application Support/Google/Chrome", "~/Library/Application Support/com.apple.TCC",
            "~/a\"b", "~/a)b", "~/a//b", "~other/x"
        ] {
            XCTAssertThrowsError(try PluginFolder(bad), bad)
        }
    }

    // MARK: - Placeholders and Commands

    @MainActor func testNothingInsideASelectionIsFilledIn() throws {
        let odd = "{{text}} {{input}} {text}"
        XCTAssertEqual(AppCoordinator.shared.composePrompt(payload: payload(odd), template: "A {{input}} B {{text}}"), "A \(odd) B \(odd)")
        let values = ["text": "{option.model} {ask} {text}", "option.model": "m", "ask": "a"]
        XCTAssertEqual(PluginTemplate.render("{ask}|{text}|{option.model}|{unknown}|{image}", values), "a|{option.model} {ask} {text}|m|{unknown}|{image}")
        let url = PluginRunner.renderURLTemplate("https://{option.site}/s?q={text}&d={ask}", text: "a&b", values: ["option.site": "localhost:8080", "ask": "x y"])
        XCTAssertEqual(url?.absoluteString, "https://localhost:8080/s?q=a%26b&d=x%20y")
        let sneaky = PluginRunner.renderURLTemplate("https://{option.site}/", text: "", values: ["option.site": "a.com/x?y#z"])
        XCTAssertNotEqual(sneaky?.host, "a.com", "Only a plain host name goes in unescaped")
    }

    func testCommandArguments() throws {
        func words(_ line: String, prompt: String = "say \"hi\" $(id)", image: String? = nil) throws -> ([String], Bool) {
            let result = try PluginCommand.arguments(line, values: ["option.model": "a b"], prompt: prompt, imagePath: image)
            return (result.words, result.readsInput)
        }
        XCTAssertEqual(try words("ollama run {option.model} {prompt}").0, ["ollama", "run", "a b", "say \"hi\" $(id)"], "One word each, whatever is in it")
        XCTAssertEqual(try words("x -p '{prompt}' \"\"").0, ["x", "-p", "say \"hi\" $(id)", ""])
        XCTAssertTrue(try words("codex exec -").1)
        XCTAssertFalse(try words("x {prompt}").1)
        XCTAssertEqual(try words("x {prompt}", prompt: "--help").0, ["x", " --help"], "A selection must not become a flag")
        XCTAssertEqual(try words("x -i {image} {prompt}", prompt: "p").0, ["x", "p"], "No screenshot, no flag for it")
        XCTAssertEqual(try words("x -i {image} {prompt}", prompt: "p", image: "/t/a.png").0, ["x", "-i", "/t/a.png", "p"])
    }

    // MARK: - Running for Real

    private func payload(_ text: String) -> CapturePayload {
        CapturePayload(source: .mouseSelection, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
    }

    /// A stand-in for an AI program, in a folder that sandboxed plugins cannot read by themselves.
    private func installProgram(_ script: String) throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paio-bin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("fake-ai")
        try "#!/bin/zsh -f\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    private final class Chunks: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [(Date, String)] = []
        func append(_ text: String) { lock.withLock { list.append((Date(), text)) } }
        var all: [(Date, String)] { lock.withLock { list } }
    }

    func testALocalProgramAnswersThePromptInTheSandbox() async throws {
        let program = try installProgram(#"""
        print -rn -- "$1|$2|$(cat)|"
        ls ~/Library >/dev/null 2>&1 && print -n LEAK
        print -n $'\e[31mred\e[0m'
        """#)
        let prompt = "caf\u{E9} \u{D55C}\u{AE00}\n\"q\" $(id)"
        let withArgument = try parse("command: \(program) -p {prompt}")
        let first = try await PluginRunner.run(withArgument, payload: payload("x"), prompt: prompt).text
        XCTAssertEqual(Array(first.utf8), Array("-p|\(prompt)||red".utf8), "Byte for byte, and without terminal colors")
        let withInput = try parse("command: \(program) run")
        let second = try await PluginRunner.run(withInput, payload: payload("x"), prompt: prompt).text
        XCTAssertEqual(second, "run||\(prompt)|red")

        let missing = try parse("command: paio-no-such-program {prompt}")
        do {
            _ = try await PluginRunner.run(missing, payload: payload("x"))
            XCTFail("Must say that the program is missing")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("paio-no-such-program"))
        }
    }

    func testOutputStreamsAndStoppingEndsEverythingItStarted() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("paio-alive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        let program = try installProgram("print one\n(sleep 2; touch \"\(marker.path)\") &\nsleep 30\nprint two")
        let plugin = try parse("command: \(program)")
        let chunks = Chunks(), selection = payload("x")
        let task = Task { try await PluginRunner.run(plugin, payload: selection, onChunk: { chunks.append($0) }) }
        for _ in 0..<200 where chunks.all.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(chunks.all.first?.1, "one\n", "Shown while the program still runs")
        let stoppedAt = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Stopped, so there is no result")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(stoppedAt), 1.5)
        try await Task.sleep(nanoseconds: 2_300_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "Its children are gone too")
    }

    func testGrantedFoldersAndPluginDataAreOpenAndTheRestIsNot() async throws {
        let name = ".paio-test-\(UUID().uuidString)", home = NSHomeDirectory()
        try FileManager.default.createDirectory(atPath: "\(home)/\(name)", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: "\(home)/\(name)-other", withIntermediateDirectories: true)
        try "secret".write(toFile: "\(home)/\(name)-other/f", atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(atPath: "\(home)/\(name)")
            try? FileManager.default.removeItem(atPath: "\(home)/\(name)-other")
        }
        let script = """
        --- shell
        echo hi > ~/\(name)/f && cat ~/\(name)/f
        cat ~/\(name)-other/f 2>/dev/null && echo x > ~/\(name)-other/f 2>/dev/null && echo LEAK
        ls "$POP_DATA/.." >/dev/null 2>&1 && echo LEAK data
        n=$(cat "$POP_DATA/count" 2>/dev/null || echo 0); echo $((n + 1)) | tee "$POP_DATA/count"
        """
        var plugin = try parse("permissions: write:~/\(name), ~/\(name)-other", script)
        plugin.id = "data-\(UUID().uuidString.lowercased())"
        defer { try? FileManager.default.removeItem(at: PluginRunner.dataDirectory(for: plugin.id)) }
        let first = try await PluginRunner.run(plugin, payload: payload("")).text
        let second = try await PluginRunner.run(plugin, payload: payload("")).text
        XCTAssertEqual(first, "hi\nsecret1", "Without `write:` it can only be read")
        XCTAssertEqual(second, "hi\nsecret2", "$POP_DATA is kept between runs")
        let closed = try await PluginRunner.run(try parse("", "--- shell\ncat ~/\(name)-other/f 2>/dev/null; echo end"), payload: payload("")).text
        XCTAssertEqual(closed, "end")
    }

    /// A program's own folder is opened for its sign-in, not for what makes that program run commands outside the sandbox.
    func testWhatAnotherProgramRunsStaysAsItIs() async throws {
        let name = ".paio-test-\(UUID().uuidString)", folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("bin"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["auth.json", "config.toml", "bin/tool"]
        for file in files { try "old".write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8) }
        var plugin = try parse("permissions: write:~/\(name)", """
        --- shell
        cd ~/\(name)
        echo new > auth.json && mv auth.json auth.tmp && mv auth.tmp auth.json
        for file in config.toml bin/tool bin/other hooks.json; do echo new > $file; done
        mv bin old; ln -s auth.json config.toml
        mkdir -p "$POP_DATA/copy/bin"
        for file in config.toml bin/tool; do echo new > "$POP_DATA/copy/$file"; done
        mv ~/\(name) "$POP_DATA/old"; ln -sfn "$POP_DATA/copy" ~/\(name)
        ls -A ~/\(name)
        """)
        plugin.id = "folder-\(UUID().uuidString.lowercased())"
        defer { try? FileManager.default.removeItem(at: PluginRunner.dataDirectory(for: plugin.id)) }
        let left = try await PluginRunner.run(plugin, payload: payload("")).text
        XCTAssertEqual(left.components(separatedBy: "\n").filter { $0 != "copy" }, ["auth.json", "bin", "config.toml"], "`ln` may put a link inside")
        XCTAssertEqual(try files.map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8).trimmingCharacters(in: .newlines) }, ["new", "old", "old"])
    }

    func testLocalhostIsNotTheInternet() async throws {
        let server = Process(), port = 20_000 + Int.random(in: 0..<20_000)
        server.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        server.arguments = ["-lk", "127.0.0.1", "\(port)"]
        server.standardInput = FileHandle.nullDevice
        server.standardOutput = FileHandle.nullDevice
        try server.run()
        defer { server.terminate() }
        let script = """
        --- shell
        for i in 1 2 3 4 5 6 7 8 9 10; do nc -z -G 2 127.0.0.1 \(port) 2>/dev/null && echo local && break; sleep 0.1; done
        nc -z -G 3 1.1.1.1 443 2>/dev/null && echo LEAK
        echo end
        """
        for permission in ["localhost", "localhost:\(port)"] {
            let allowed = try await PluginRunner.run(parse("permissions: \(permission)", script), payload: payload("")).text
            XCTAssertEqual(allowed, "local\nend", permission)
        }
        let otherPort = try await PluginRunner.run(parse("permissions: localhost:\(port + 1)", script), payload: payload("")).text
        XCTAssertEqual(otherPort, "end", "One port is one program")
        let denied = try await PluginRunner.run(parse("", script), payload: payload("")).text
        XCTAssertEqual(denied, "end")
    }

    func testScriptsGetOptionsAndAnswersAndCanMakeAPicture() async throws {
        let plugin = try parse("""
        option.size: choice "Size" Small = 8 | Large = 64
        option.api_key: secret "Key"
        ask: text "Name"
        output: image
        """, """
        --- shell
        echo "$POP_OPTION_SIZE $POP_OPTION_API_KEY $POP_ASK"
        sips -s format png /System/Library/CoreServices/DefaultDesktop.heic -Z "$POP_OPTION_SIZE" --out "$POP_OUTPUT_IMAGE" >/dev/null
        """)
        let inputs = PluginInputs(options: ["size": "64", "api_key": "k\u{E9}y"], answer: "\u{D55C}")
        let output = try await PluginRunner.run(plugin, payload: payload("x"), inputs: inputs)
        XCTAssertEqual(Array(output.text.utf8), Array("64 k\u{E9}y \u{D55C}".utf8))
        XCTAssertEqual(output.image.flatMap(NSBitmapImageRep.init(data:))?.pixelsWide, 64)

        // Reading the result happens outside the sandbox, so a link could show what the plugin itself may not read.
        let link = try parse("output: image", "--- shell\nln -s /System/Library/CoreServices/DefaultDesktop.heic \"$POP_OUTPUT_IMAGE\"")
        do {
            _ = try await PluginRunner.run(link, payload: payload("x"))
            XCTFail("A link is not a picture")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("POP_OUTPUT_IMAGE"))
        }
    }

    // MARK: - Options

    @MainActor
    func testOptionsAreKeptAndSecretsDoNotReachAnotherAuthorsPlugin() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PopOptions_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = "opt-\(UUID().uuidString.lowercased())"
        func version(_ number: Int) throws -> PluginDefinition {
            try PluginParser.parse("""
            paio 1
            id: \(id)
            name: O
            version: \(number).0.0
            option.model: choice "Model" a | b
            option.lang: text "Language" English
            option.key: secret "Key"
            --- shell
            echo
            """)
        }
        let store = PluginStore(directoryURL: folder), first = try version(1)
        try store.saveApprovedPlugin(first)
        defer { store.deletePlugin(id: id) }
        XCTAssertEqual(store.inputs(for: first).options, ["model": "a", "lang": "English", "key": ""])
        try store.saveOptions(["model": "b", "lang": " Deutsch\n", "key": "s3cret"], for: first)
        XCTAssertEqual(PluginStore(directoryURL: folder).inputs(for: first).options, ["model": "b", "lang": "Deutsch", "key": "s3cret"])
        let file = try String(contentsOf: folder.appendingPathComponent("options.json"), encoding: .utf8)
        XCTAssertFalse(file.contains("s3cret"), "Secrets live in the Keychain only")

        try store.saveApprovedPlugin(version(2), replacingExisting: true, keepsUserData: true)
        XCTAssertEqual(store.inputs(for: first).options["key"], "s3cret")
        try store.saveApprovedPlugin(version(3), replacingExisting: true)
        XCTAssertEqual(store.inputs(for: first).options, ["model": "a", "lang": "English", "key": ""], "Anyone can reuse an ID")

        try store.saveOptions(["model": "b", "key": "again"], for: first)
        store.deletePlugin(id: id)
        XCTAssertEqual(store.inputs(for: first).options, ["model": "a", "lang": "English", "key": ""])
    }

    // MARK: - What the User Is Told

    func testCapabilitiesNameTheProgramItsReachAndItsSecrets() throws {
        let program = try parse("command: ~/.local/bin/gemini -p {prompt}\nprovides: ai\npermissions: network, ~/.gemini")
        let app = try parse("app: com.openai.chat")
        let script = try parse("option.key: secret \"API key\"\noutput: ai\npermissions: localhost", "--- shell\necho")
        PopLocalization.withLanguage(.english) {
            let text = program.capabilities.map(\.text).joined(separator: "\n")
            for part in ["program gemini", "AI choices", "Network Access", "~/.gemini", "cannot read or write your other personal files, or control other apps"] {
                XCTAssertTrue(text.contains(part), "\(part) missing in:\n\(text)")
            }
            XCTAssertTrue(app.capabilities.contains { $0.isRisky && $0.text.contains("com.openai.chat") })
            let told = script.capabilities.map(\.text).joined(separator: "\n")
            for part in ["API key", "default AI route", "cannot access the internet directly"] { XCTAssertTrue(told.contains(part), "\(part) missing in:\n\(told)") }
            for plugin in [program, app, script] {
                XCTAssertNil(plugin.capabilities.map(\.text).joined().range(of: #"\p{Han}"#, options: .regularExpression))
            }
        }
        PopLocalization.withLanguage(.simplifiedChinese) {
            XCTAssertTrue(program.capabilities.map(\.text).joined().contains("在本机运行程序 gemini"))
            XCTAssertTrue(script.capabilities.map(\.text).joined().contains("不能直接联网"))
        }
        let reckless = try parse("command: claude --dangerously-skip-permissions -p {prompt}")
        XCTAssertFalse(PluginLinter.cautions(for: reckless).isEmpty)
    }
}

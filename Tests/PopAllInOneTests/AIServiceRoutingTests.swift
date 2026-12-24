import XCTest
@testable import PopAllInOneCore

final class AIServiceRoutingTests: XCTestCase {

    /// Claude's `--tools` / `--allowedTools` are variadic: a prompt in argv gets swallowed and the CLI exits 1.
    /// A fake `claude` echoes its argv and stdin back as stream-json so we can check where the prompt went.
    func testClaudeCLIPromptGoesInOnStdinNotArgv() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FakeClaude_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fake = dir.appendingPathComponent("claude")
        try """
        #!/usr/bin/python3
        import json, sys
        print(json.dumps({"type": "result", "result": json.dumps({"argv": sys.argv[1:], "stdin": sys.stdin.read()})}))
        """.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)

        let cli = CLIToolConfig(id: "cli.fake_claude", name: "Fake", kind: .claudeCode, executableNameOrPath: fake.path, isEnabled: true)
        let prompt = "- 以连字符开头的选中文字\n第二行"
        let box = Box()
        try await CLIAIRunner.streamHeadless(cli: cli, prompt: prompt, imageURL: nil) { box.append($0) }

        let echoed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(box.value.utf8)) as? [String: Any])
        let argv = try XCTUnwrap(echoed["argv"] as? [String])
        XCTAssertEqual(echoed["stdin"] as? String, prompt)
        XCTAssertFalse(argv.contains(prompt), "prompt must not trail the variadic --tools flag")
        XCTAssertEqual(argv.suffix(2), ["--tools", ""])
    }

    /// Streamed text, the answer given only at the end, a break in the middle and a failure without an answer.
    func testCommandLineToolsStreamFallBackAndReportFailures() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FakeCLI_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func run(_ kind: CLIBuiltinKind, _ script: String) async throws -> (text: String, error: String?) {
            let fake = dir.appendingPathComponent("tool")
            try ("#!/bin/zsh\n" + script).write(to: fake, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
            let box = Box()
            let cli = CLIToolConfig(id: "cli.fake", name: "Fake", kind: kind, executableNameOrPath: fake.path, isEnabled: true)
            do { try await CLIAIRunner.streamHeadless(cli: cli, prompt: "hi", imageURL: nil) { box.append($0) } } catch {
                return (box.value, error.localizedDescription)
            }
            return (box.value, nil)
        }
        func delta(_ text: String) -> String {
            #"print -r -- '{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"\#(text)"}}}'"# + "\n"
        }
        let result = #"print -r -- '{"type":"result","result":"whole"}'"# + "\n"
        let message = #"print -r -- '{"type":"item.completed","item":{"type":"agent_message","text":"answer"}}'"# + "\n"
        let lastFile = #"while [[ $1 != -o ]]; do shift; done; print -rn -- "from file" > $2"# + "\n"

        var got = try await run(.claudeCode, "print noise\n" + delta("你") + delta("好") + result)
        XCTAssertEqual(got.text, "你好"); XCTAssertNil(got.error)
        got = try await run(.claudeCode, result)
        XCTAssertEqual(got.text, "whole"); XCTAssertNil(got.error)
        got = try await run(.claudeCode, delta("half") + "print -u2 'quota used up'; exit 3")
        XCTAssertEqual(got.text, "half"); XCTAssertTrue(try XCTUnwrap(got.error).contains("quota used up"))
        got = try await run(.claudeCode, "print -u2 'not signed in'; exit 1")
        XCTAssertEqual(got.text, ""); XCTAssertEqual(got.error, "not signed in")

        got = try await run(.codexCLI, message + lastFile)
        XCTAssertEqual(got.text, "answer"); XCTAssertNil(got.error)
        got = try await run(.codexCLI, lastFile)
        XCTAssertEqual(got.text, "from file"); XCTAssertNil(got.error)
        got = try await run(.codexCLI, "exit 7")
        XCTAssertEqual(got.text, ""); XCTAssertTrue(try XCTUnwrap(got.error).contains("7"))
    }

    func testGoogleResponseShapes() {
        XCTAssertEqual(TranslationServiceRouter.parseGoogleResponse(Data(#"[["你好世界","en"]]"#.utf8)), "你好世界")
        XCTAssertEqual(TranslationServiceRouter.parseGoogleResponse(Data(#"["你好"]"#.utf8)), "你好")
        XCTAssertEqual(
            TranslationServiceRouter.parseGoogleResponse(Data(#"[[["你好，","Hello, ",null],["世界","world",null]],null,"en"]"#.utf8)),
            "你好，世界"
        )
        XCTAssertNil(TranslationServiceRouter.parseGoogleResponse(Data("<html>Sorry...</html>".utf8)))
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = ""
        func append(_ s: String) { lock.withLock { storage += s } }
        var value: String { lock.withLock { storage } }
    }
}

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

import XCTest
@testable import PopAllInOneCore

final class FolderOpenerTests: XCTestCase {
    private func installed(
        _ apps: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.todesktop.230313mzl4w4u92"],
        schemes: Set<String> = ["claude", "codex"],
        cliTools: [CLIToolConfig] = CLIToolConfig.defaultConfigs
    ) -> [FolderOpener] {
        FolderOpener.installed(
            cliTools: cliTools,
            app: { apps.contains($0) ? URL(fileURLWithPath: "/Applications/\($0).app") : nil },
            opensLink: { schemes.contains($0.scheme ?? "") },
            program: { $0 == "claude" ? "/opt/homebrew/bin/claude" : nil }
        )
    }

    func testOnlyWhatIsInstalledAndAllowedIsOffered() {
        XCTAssertEqual(installed().map(\.id), ["cli.claude", "app.claude", "app.codex", "app.cursor", "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable"])
        XCTAssertEqual(installed(["com.apple.Terminal"], schemes: []).map(\.id), ["cli.claude", "com.apple.Terminal"])
        var off = CLIToolConfig.defaultConfigs
        off[0].isEnabled = false
        let own = CLIToolConfig(id: "cli.custom.x", name: "X", kind: .custom, executableNameOrPath: "claude")
        XCTAssertEqual(installed(["com.apple.Terminal"], schemes: [], cliTools: off + [own]).map(\.id), ["com.apple.Terminal"], "switched off, or made for a prompt and not for a session")
    }

    func testTheTerminalFromTheSettingsComesFirstAndThenTheLastOnePicked() {
        let all = installed()
        XCTAssertEqual(FolderOpener.preferred(in: all, last: nil, terminal: "com.googlecode.iterm2")?.id, "com.googlecode.iterm2")
        XCTAssertEqual(FolderOpener.preferred(in: all, last: nil, terminal: "com.mitchellh.ghostty")?.id, "com.apple.Terminal", "not installed")
        XCTAssertEqual(FolderOpener.preferred(in: all, last: "app.cursor", terminal: "com.apple.Terminal")?.id, "app.cursor")
        XCTAssertEqual(FolderOpener.preferred(in: all, last: "gone", terminal: "com.apple.Terminal")?.id, "com.apple.Terminal")
        XCTAssertNil(FolderOpener.preferred(in: [], last: nil, terminal: "com.apple.Terminal"))
    }

    func testLinksCarryTheWholePath() throws {
        let path = "/Users/me/我的 项目 a&b+c#d;e?f=g%20"
        for opener in installed() {
            guard case .link(let link) = opener.way else { continue }
            let url = try XCTUnwrap(FolderOpener.url(link, folder: URL(fileURLWithPath: path, isDirectory: true)))
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(items.map(\.value), [path], opener.id)
            XCTAssertTrue(url.absoluteString.hasPrefix(link))
            XCTAssertFalse(url.absoluteString.dropFirst(link.count).contains("+"), "read as a space by some")
        }
        XCTAssertEqual(FolderOpener.url("claude://code/new?folder=", folder: URL(fileURLWithPath: "/tmp/a b"))?.absoluteString, "claude://code/new?folder=%2Ftmp%2Fa%20b")
    }

    func testAnAgentStartsInTheFolderWithNothingElse() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("it's a $(touch x) `y` \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func run(in folder: URL) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", CLIAIRunner.sessionScript(executable: "/bin/pwd", folder: folder)]
            process.currentDirectoryURL = URL(fileURLWithPath: "/")
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines)
        }
        XCTAssertEqual(URL(fileURLWithPath: try run(in: folder)).lastPathComponent, folder.lastPathComponent)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "the project stays as it was")
        XCTAssertEqual(try run(in: folder.appendingPathComponent("gone")), "", "an agent never starts in another folder")
    }

    @MainActor
    func testAFolderTakesTheSlotAndAFileKeepsItsOwn() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PopFolders_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = AppSettings(customDirectory: directory)
        func bar(_ text: String, in app: String = "com.apple.Safari") -> [ActionDescriptor] {
            AppCoordinator.shared.buildOrderedActions(
                for: CapturePayload(source: .keyboardSelection, text: text, sourceBundleID: app, sourceAppName: "TestApp", anchorRectOnScreen: .zero, screenFrame: .zero),
                using: settings
            )
        }
        let open = bar("/tmp")[3]
        XCTAssertEqual(open.category, .folderMenu)
        XCTAssertEqual(open.children.last?.id, "special.reveal_file")
        XCTAssertFalse(bar("/tmp").contains { $0.id == "special.reveal_file" }, "it is in that menu")
        let terminal = try XCTUnwrap(open.children.first { $0.id == FolderOpener.prefix + "com.apple.Terminal" })
        XCTAssertEqual(terminal.title, L("Open in Terminal", "用 系统终端 打开"))
        XCTAssertEqual(ActionSearch.filter(bar("/tmp"), query: terminal.title), [terminal], "who types gets the tool, and not the button as well")

        XCTAssertEqual(bar("/etc/hosts")[3].id, "special.reveal_file")
        let around = try XCTUnwrap(bar("/etc/hosts").first { $0.category == .folderMenu })
        XCTAssertFalse(around.children.contains { $0.id == "special.reveal_file" })

        // Finder shows it already.
        XCTAssertFalse(bar("/tmp", in: "com.apple.finder")[3].children.contains { $0.id == "special.reveal_file" })
        XCTAssertEqual(bar("/etc/hosts", in: "com.apple.finder")[3].category, .folderMenu)
        XCTAssertFalse(bar("/etc/hosts", in: "com.apple.finder").contains { $0.id == "special.reveal_file" })
    }
}

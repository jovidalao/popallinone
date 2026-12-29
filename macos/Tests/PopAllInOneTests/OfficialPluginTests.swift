import XCTest
@testable import PopAllInOneCore

/// Check all files for publishing. Scripts run in the sandbox, with a stand-in for Bob.
/// Send to Muse types into another app and is tried by hand.
final class OfficialPluginTests: XCTestCase {
    /// The scripts answer in the language of the Mac.
    private static let zh = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    private static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Plugins")

    private func plugin(_ id: String) throws -> PluginDefinition {
        try PluginPackageIO.parse(Data(contentsOf: Self.folder.appendingPathComponent("\(id).paio")))
    }

    private func run(_ id: String, _ text: String) async throws -> String {
        let plugin = try plugin(id)
        XCTAssertTrue(plugin.matches(text, analysis: SmartContentDetector.analyze(text: text)), "\(id) is not offered for this text")
        let payload = CapturePayload(source: .mouseSelection, text: text, anchorRectOnScreen: .zero, screenFrame: .zero)
        return try await PluginRunner.run(plugin, payload: payload, timeout: 20).text
            .trimmingCharacters(in: .newlines)
    }

    func testAllPassPublishingChecks() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "paio" }
        XCTAssertGreaterThanOrEqual(files.count, 18)
        for file in files {
            let plugin = try PluginPackageIO.parse(Data(contentsOf: file))
            XCTAssertEqual(PluginLinter.issues(in: plugin.rawSource), [], file.lastPathComponent)
            XCTAssertEqual("\(plugin.id).paio", file.lastPathComponent)
            let automatesApp = ["send-to-muse", "bob-translate"].contains(plugin.id)
            XCTAssertEqual(plugin.declaredPermissions, automatesApp ? ["full"] : [], file.lastPathComponent)
            XCTAssertNotEqual(plugin.execution.actionName, "python", "macOS does not include Python")
            let icon = plugin.actionIcon
            if case .svg(let svg) = icon { XCTAssertFalse(PluginIcon.hasOwnColors(svg), file.lastPathComponent) } else {
                guard case .kubai = icon else { XCTFail("\(file.lastPathComponent): official plugins use line icons, as the guide asks"); continue }
            }
        }
    }

    func testBobSendsOnlyTheSelectedContent() async throws {
        var bob = try plugin("bob-translate")
        XCTAssertEqual(bob.supportedKinds, [.text, .image])
        XCTAssertEqual(bob.outputHandling, .none)
        guard case .javaScript(let script) = bob.execution else { return XCTFail("Expected JXA") }
        // Keep real Apple events blocked. Capture the request at the boundary with Bob.
        bob.permissions = []
        bob.execution = .javaScript(script: script.replacingOccurrences(of: "Application(", with: "mockApplication(") + """

        function mockApplication(id) {
          if (id !== "com.hezongyidev.Bob") throw Error("Unexpected target")
          return { request(json) {
            $.NSFileHandle.fileHandleWithStandardOutput.writeData($(json).dataUsingEncoding($.NSUTF8StringEncoding))
            return '{}'
          }}
        }
        """)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var run = PluginRun(dataFolder: folder)
        run.text = "  你好 👋\n\"quoted\" \\ $(date) & {text}  "
        for image in [nil, Data([0x89, 0x50, 0x4e, 0x47, 0, 255])] {
            run.image = image
            let output = try await PluginRunner.run(bob, run)
            let body = image.map { ["action": "translateImage", "imageBase64": $0.base64EncodedString()] }
                ?? ["action": "translateText", "text": run.text]
            let request = try JSONSerialization.jsonObject(with: Data(output.text.utf8)) as? NSDictionary
            XCTAssertEqual(request, ["path": "translate", "body": body])
        }
        run.image = nil
        run.text = " \n "
        do {
            _ = try await PluginRunner.run(bob, run)
            XCTFail("An empty selection should never reach Bob")
        } catch {
            XCTAssertEqual(error.localizedDescription, Self.zh ? "请先选择文字或圈选截图。" : "Select text or capture an image first.")
        }
    }

    func testHalfSizeMakesASmallerPicture() async throws {
        let plugin = try plugin("half-size")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("half-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: file)
        let payload = CapturePayload(source: .brushLasso, imageURL: file, anchorRectOnScreen: .zero, screenFrame: .zero)
        let result = try await PluginRunner.run(plugin, payload: payload)
        let small = try XCTUnwrap(result.image.flatMap(NSBitmapImageRep.init(data:)))
        XCTAssertEqual([small.pixelsWide, small.pixelsHigh], [60, 30])
    }

    func testMatching() throws {
        for (id, yes, no) in [
            ("npm-package", ["react", "@types/node", "lodash.merge"], ["hello world", "@scope/", "/etc"]),
            ("open-doi", ["10.1038/nature12373"], ["10.5", "doi 10.1038/nature12373"]),
            ("sum-numbers", ["12, 7.5", "a 1\nb 2"], ["hello 12", "1234"])
        ] {
            let plugin = try plugin(id)
            for text in yes { XCTAssertTrue(plugin.matches(text), "\(id) should match \(text)") }
            for text in no { XCTAssertFalse(plugin.matches(text), "\(id) should not match \(text)") }
        }
    }

    func testScripts() async throws {
        let cases = [
            ("clean-link", "https://example.com/a?utm_source=x&id=7&fbclid=abc#top", "https://example.com/a?id=7#top"),
            ("csv-to-markdown", "Name\tQty\nTea | green\t2", "| Name | Qty |\n| --- | --- |\n| Tea \\| green | 2 |"),
            ("sum-numbers", "Rent 1,200.50\nFood -300\nBus 99.5", Self.zh ? "合计 1,000 · 平均 333.3333 · -300 至 1,200.5 · 共 3 个数" : "Sum 1,000 · Average 333.3333 · -300 to 1,200.5 · 3 numbers"),
            ("clean-link", "https://example.com/a?sig=a%20b&utm_medium=x", "https://example.com/a?sig=a%20b"),
            ("json-minify", "{ \"a\": 0.12345678901234567890,\n \"名\": [true, null, \" \\\" x\"] }", "{\"a\":0.12345678901234567890,\"名\":[true,null,\" \\\" x\"]}"),
            ("sum-numbers", "午餐30元，晚餐 0.1，水 0.2", Self.zh ? "合计 30.3 · 平均 10.1 · 0.1 至 30 · 共 3 个数" : "Sum 30.3 · Average 10.1 · 0.1 to 30 · 3 numbers"),
            ("slugify", "Crème Brûlée: it's 10 Tips!", "creme-brulee-its-10-tips"),
            ("inspect-characters", "a\u{200D}é", "| | \(Self.zh ? "码位 | 名称" : "Code point | Name") |\n| --- | --- | --- |\n| a | U+0061 | LATIN SMALL LETTER A |\n|   | U+200D | ZERO WIDTH JOINER |\n| é | U+00E9 | LATIN SMALL LETTER E WITH ACUTE |"),
            ("json-to-typescript", #"{"id":1,"tags":["a"],"items":[{"sku":"x","n":1},{"sku":"y","sale-price":2.5}]}"#, """
            ```ts
            export interface Root {
              id: number;
              tags: string[];
              items: Item[];
            }

            export interface Item {
              sku: string;
              n?: number;
              "sale-price"?: number;
            }
            ```
            """)
        ]
        for (id, input, expected) in cases {
            let output = try await run(id, input)
            XCTAssertEqual(output, expected, id)
        }
    }

    func testScriptsFailClearly() async throws {
        do {
            _ = try await run("csv-to-markdown", "one\ntwo")
            XCTFail("one column is not a table")
        } catch {
            XCTAssertEqual(error.localizedDescription, Self.zh ? "请选择至少两列，以制表符、逗号或分号分隔" : "Select at least two columns separated by tabs, commas or semicolons")
        }
    }
}

import XCTest
import PopAllInOneAgentWire
@testable import PopAllInOneCore

final class LocalizationTests: XCTestCase {

    func testSystemLanguageResolutionDefaultsToEnglish() {
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["en-US", "zh-Hans-CN"]), .english)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["zh-Hans-CN", "en-US"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["zh-Hant-TW"]), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: ["ja-JP", "fr-FR", "de-DE"]), .english)
        XCTAssertEqual(AppLanguage.resolveSystemLanguage(preferredLanguages: []), .english)

        XCTAssertEqual(AppLanguage.parse("en"), .english)
        XCTAssertEqual(AppLanguage.parse("en-US"), .english)
        XCTAssertEqual(AppLanguage.parse("zh-Hans"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.parse("zh_CN"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.parse("system"), .system)
        XCTAssertEqual(AppLanguage.parse("unexpected"), .system)
    }

    func testTaskLocalOverrideSyncAndAsync() async {
        let en = PopLocalization.withLanguage(.english) {
            L("Action Bar", "动作栏")
        }
        let zh = PopLocalization.withLanguage(.simplifiedChinese) {
            L("Action Bar", "动作栏")
        }
        XCTAssertEqual(en, "Action Bar")
        XCTAssertEqual(zh, "动作栏")

        let asyncEn = await PopLocalization.withLanguage(.english) {
            await Task.yield()
            return L("Screen Brush", "屏幕画笔")
        }
        let asyncZh = await PopLocalization.withLanguage(.simplifiedChinese) {
            await Task.yield()
            return L("Screen Brush", "屏幕画笔")
        }
        XCTAssertEqual(asyncEn, "Screen Brush")
        XCTAssertEqual(asyncZh, "屏幕画笔")
    }

    func testBothEnglishAndChinesePluginGuidesPassLinterAndDocumentAllFields() {
        XCTAssertFalse(PluginDeveloperGuide.englishMarkdown.isEmpty)
        XCTAssertFalse(PluginDeveloperGuide.chineseMarkdown.isEmpty)

        for lang in [ResolvedLanguage.english, .simplifiedChinese] {
            PopLocalization.withLanguage(lang) {
                let guide = PluginDeveloperGuide.markdown
                XCTAssertEqual(
                    guide,
                    lang == .simplifiedChinese ? PluginDeveloperGuide.chineseMarkdown : PluginDeveloperGuide.englishMarkdown
                )

                let examples = guide.components(separatedBy: "```paio\n")
                    .dropFirst()
                    .compactMap { $0.components(separatedBy: "\n```").first }
                XCTAssertGreaterThanOrEqual(examples.count, 4, "Expected >= 4 paio examples in \(lang.rawValue) guide")
                for example in examples {
                    XCTAssertEqual(PluginLinter.issues(in: example), [], "Lint issue in \(lang.rawValue) guide example:\n\(example)")
                }

                for field in PluginLinter.fields {
                    XCTAssertTrue(guide.lowercased().contains(field), "Undocumented field `\(field)` in \(lang.rawValue) guide")
                }
                for type in PluginContentType.allCases {
                    XCTAssertTrue(guide.contains("`\(type.rawValue)`"), "Undocumented content type `\(type.rawValue)` in \(lang.rawValue) guide")
                }
                for permission in PluginPermission.allCases {
                    XCTAssertTrue(guide.contains("`\(permission.rawValue)`"), "Undocumented permission `\(permission.rawValue)` in \(lang.rawValue) guide")
                }

                let prompt = PluginDeveloperGuide.buildExternalAIPrompt(userRequirement: "Dictionary lookup")
                XCTAssertTrue(prompt.contains(guide))
                if lang == .english {
                    XCTAssertFalse(containsHanCharacters(guide), "English PluginGuide.md must not contain CJK characters")
                }
            }
        }
    }

    @MainActor
    func testEnglishModeHasZeroResidualChineseAcrossCoreSurfaces() {
        PopLocalization.withLanguage(.english) {
            var samples: [(label: String, text: String)] = []

            for action in ActionDescriptor.standardBuiltinActions {
                samples.append(("action.\(action.id).title", action.title))
            }
            for sc in AppShortcutAction.allCases {
                samples.append(("shortcut.\(sc.rawValue).title", sc.title))
                samples.append(("shortcut.\(sc.rawValue).subtitle", sc.subtitle))
            }
            for preset in AppearancePreset.allCases {
                samples.append(("appearance.\(preset.rawValue)", preset.title))
            }
            for ret in HistoryRetention.allCases {
                samples.append(("retention.\(ret.rawValue)", ret.title))
            }
            for cap in AgentCapability.allCases {
                samples.append(("agentCap.\(cap.rawValue).title", cap.title))
            }
            for tool in AgentTool.all {
                samples.append(("agentTool.\(tool.name).title", tool.title))
                samples.append(("agentTool.\(tool.name).desc", tool.description))
                for param in tool.parameters {
                    samples.append(("agentTool.\(tool.name).\(param.name)", param.description))
                }
            }
            samples.append(("agentRules", AgentRules.text(helperPath: "/Applications/PopAllInOne.app/Contents/MacOS/popagent")))

            for perm in PluginPermission.allCases {
                samples.append(("perm.\(perm.rawValue).title", perm.title))
                samples.append(("perm.\(perm.rawValue).detail", perm.detail))
            }
            for ct in PluginContentType.allCases {
                samples.append(("contentType.\(ct.rawValue)", ct.title))
            }
            for out in PluginOutputHandling.allCases {
                samples.append(("output.\(out.rawValue).title", out.title))
                samples.append(("output.\(out.rawValue).short", out.shortLabel))
            }
            for tpl in PluginPackageIO.starterTemplates {
                samples.append(("template.\(tpl.id).title", tpl.title))
                samples.append(("template.\(tpl.id).subtitle", tpl.subtitle))
                samples.append(("template.\(tpl.id).badge", tpl.badge))
                samples.append(("template.\(tpl.id).source", tpl.source))
            }
            for note in NoteTargetConfig.defaultTargets {
                samples.append(("note.\(note.id).displayName", note.displayName))
                samples.append(("note.\(note.id).statusLabel", note.statusLabel))
            }
            for ocr in OCRProviderConfig.defaultProviders {
                samples.append(("ocr.\(ocr.id).displayName", ocr.displayName))
            }
            for tr in TranslationProviderConfig.defaultProviders {
                samples.append(("trans.\(tr.id).displayName", tr.displayName))
            }
            for tts in TTSProviderConfig.defaultProviders {
                samples.append(("tts.\(tts.id).displayName", tts.displayName))
            }
            for pr in CustomPromptAction.defaultPrompts {
                samples.append(("prompt.\(pr.id).displayTitle", pr.displayTitle))
            }
            samples.append(("diagnosticsReport", AppCoordinator.shared.contentFreeDiagnosticsReport()))

            for (label, text) in samples {
                XCTAssertFalse(
                    containsHanCharacters(text),
                    "Found residual CJK text in English mode for \(label): \(text)"
                )
            }
        }
    }

    @MainActor
    func testAppSettingsLanguagePersistenceAndBackupRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PopLangTest_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dirA = dir.appendingPathComponent("A", isDirectory: true)
        let settingsA = AppSettings(customDirectory: dirA)
        XCTAssertEqual(settingsA.appLanguage, .system)

        settingsA.appLanguage = .simplifiedChinese
        XCTAssertTrue(settingsA.saveImmediately())
        let reloaded = AppSettings(customDirectory: dirA)
        XCTAssertEqual(reloaded.appLanguage, .simplifiedChinese)

        let backupData = try reloaded.exportBackupData(plugins: [])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(AppSettings.BackupBundle.self, from: backupData)

        let dirB = dir.appendingPathComponent("B", isDirectory: true)
        let settingsB = AppSettings(customDirectory: dirB)
        _ = settingsB.applyImportedSettings(bundle.settings)
        XCTAssertEqual(settingsB.appLanguage, .simplifiedChinese)
    }

    private func containsHanCharacters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
                || (0x3400...0x4DBF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
    }
}

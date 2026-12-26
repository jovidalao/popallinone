#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Glibc)
import Glibc
#endif
import Foundation
import PopAllInOnePluginKit

// Maintainer tool for the plugin directory (PLUGIN_REVIEW.md). The directory server runs the same binary, built for
// Linux, through `check --json -` and `sign -`. Not bundled in the Mac app; the Windows app has it built for Windows.

var usage: String {
    L(
        """
        Usage:
          swift run paio check <file…>            Validate against publishing rules (exits 1 on errors)
          swift run paio check --json -           Validate stdin and print a JSON report (used by the directory server)
          swift run paio read <file…>             Print everything in the files as a JSON array (used by the Windows app; `-` reads stdin)
          swift run paio sign <file> <key-file>   Validate and append official Ed25519 signature (`-` reads stdin, writes stdout)
          swift run paio keygen <key-file>        Generate a signing keypair (one-time) and print the public key
        """,
        """
        用法：
          swift run paio check <文件…>             检查是否符合发布要求，未通过时退出码为 1
          swift run paio check --json -            检查标准输入并输出 JSON 报告（供插件目录服务使用）
          swift run paio read <文件…>              以 JSON 数组输出文件中的全部内容（供 Windows 版使用；- 表示读标准输入）
          swift run paio sign <文件> <私钥文件>     检查通过后，在文件末尾追加官方签名（- 表示读标准输入、写标准输出）
          swift run paio keygen <私钥文件>          生成签名密钥（仅首次执行），并打印需写入 App 的公钥
        """
    )
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

func problems(in error: any Error) -> [any Error] { (error as? PluginParseError)?.all ?? [error] }

/// Prints what the plugin does and every issue. Returns false when it cannot be listed.
func check(_ path: String) -> Bool {
    let colon = PopLocalization.isChinese ? "：" : ": "
    let source: String
    do {
        source = try PluginPackageIO.parse(Data(contentsOf: URL(fileURLWithPath: path))).rawSource
    } catch {
        print("✗ \(path)")
        for problem in problems(in: error) { print("  \(L("Error", "需修改"))\(colon)\(problem.localizedDescription)") }
        return false
    }
    let issues = PluginLinter.issues(in: source)
    let passed = !issues.contains { $0.severity == .error }
    print("\(passed ? "✓" : "✗") \(path)")
    if let plugin = try? PluginParser.parse(source) {
        print("  \(plugin.name)  \(plugin.id)  \(plugin.version ?? "")  \(plugin.author ?? "")")
        for item in plugin.capabilities { print("  \(item.isRisky ? "!" : "·") \(item.text)") }
    }
    for issue in issues {
        let label = issue.severity == .error ? L("Error", "需修改") : L("Review", "需留意")
        print("  \(label)\(colon)\(issue.message)")
    }
    return passed
}

// MARK: - JSON Report

struct Bilingual: Encodable { let en: String; let zh: String }
struct Capability: Encodable { let en: String; let zh: String; let risky: Bool }
struct Report: Encodable {
    struct Plugin: Encodable {
        let id, name, icon, action, output: String
        let description, author, version, homepage, category, minAppVersion, match, iconSVG, command, app: String?
        let apps: [String]
        /// False when the drawing in `iconSVG` should take the color of the text around it.
        let iconHasColors: Bool
        let when, permissions, hosts: [String]
    }
    var ok = false
    var errors: [Bilingual] = []
    var cautions: [Bilingual] = []
    var capabilities: [Capability] = []
    var signature = "unsigned"
    var plugin: Plugin?
    /// What would be signed: our own format, without a signature line.
    var source: String?
}

/// Runs `body` in both languages and pairs the results up. The checks are deterministic, so the order matches.
/// `text` runs inside the language too: error descriptions are worded when they are read, not when they are thrown.
func bilingual<T>(_ body: () -> [T], _ text: (T) -> String) -> [(T, Bilingual)] {
    let english = PopLocalization.withLanguage(.english) { body().map { ($0, text($0)) } }
    let chinese = PopLocalization.withLanguage(.simplifiedChinese) { body().map(text) }
    return zip(english, chinese).map { ($0.0, Bilingual(en: $0.1, zh: $1)) }
}

func hosts(of plugin: PluginDefinition) -> [String] {
    if case .openURL(let template) = plugin.execution {
        return [PluginRunner.renderURLTemplate(template, text: "x", values: plugin.sampleValues)?.host].compactMap { $0 }
    }
    let inputs = (plugin.options + [plugin.question].compactMap { $0 }).flatMap { [$0.defaultValue] + $0.choices.map(\.value) }
    let script = ([plugin.execution.scriptBody, plugin.command].compactMap { $0 } + inputs).joined(separator: "\n")
    guard plugin.isScriptPlugin,
          let regex = try? NSRegularExpression(pattern: #"https?://([A-Za-z0-9.-]+)"#) else { return [] }
    let found = regex.matches(in: script, range: NSRange(script.startIndex..., in: script))
        .compactMap { Range($0.range(at: 1), in: script).map { script[$0].lowercased() } }
    return Set(found).sorted()
}

func report(_ data: Data) -> Report {
    var report = Report()
    let plugin: PluginDefinition
    do {
        plugin = try PluginPackageIO.parse(data)
    } catch {
        report.errors = bilingual({ problems(in: error) }, \.localizedDescription).map(\.1)
        return report
    }
    let source = PluginSignature.stripped(plugin.rawSource)
    let issues = bilingual({ PluginLinter.issues(in: source) }, \.message)
    report.errors = issues.filter { $0.0.severity == .error }.map(\.1)
    report.cautions = issues.filter { $0.0.severity == .caution }.map(\.1)
    report.ok = report.errors.isEmpty
    report.capabilities = bilingual({ plugin.capabilities }, \.text).map { Capability(en: $1.en, zh: $1.zh, risky: $0.isRisky) }
    report.signature = plugin.isOfficiallyReviewed ? "reviewed" : "unsigned"
    report.source = source
    let when = plugin.contentTypes.map(\.rawValue)
        + (plugin.contentTypes.isEmpty && plugin.supportedKinds.contains(.text) ? ["text"] : [])
        + (plugin.supportedKinds.contains(.image) ? ["image"] : [])
    report.plugin = Report.Plugin(
        id: plugin.id, name: plugin.name, icon: plugin.iconRaw, action: plugin.execution.actionName,
        output: plugin.outputHandling.rawValue, description: plugin.summary, author: plugin.author,
        version: plugin.version, homepage: plugin.homepage, category: plugin.category,
        minAppVersion: plugin.minAppVersion, match: plugin.matchRegex,
        iconSVG: plugin.iconSVG, command: plugin.command, app: plugin.appBundleID, apps: plugin.apps, iconHasColors: plugin.iconSVG.map(PluginIcon.hasOwnColors) ?? false,
        when: when, permissions: plugin.declaredPermissions, hosts: hosts(of: plugin)
    )
    return report
}

// MARK: - For the Windows App

/// Everything the Windows app has to know about a plugin file. It runs plugins itself, but never reads one: this parser does.
struct Reading: Encodable {
    struct Line: Encodable { let icon, en, zh: String; let risky: Bool }
    /// Why the file cannot be used at all.
    var errors: [Bilingual] = []
    /// Fine for one's own plugin, but not in the directory.
    var publishing: [Bilingual] = []
    var cautions: [Bilingual] = []
    var capabilities: [Line] = []
    var isReviewed = false
    var action, body, program, prompt: String?
    var subtitle: Bilingual?
    var hasFullAccess = false, answersImages = false, iconHasColors = false
    var outputs: [PluginOutputHandling] = []
    var definition: PluginDefinition?
}

func reading(_ data: Data) -> Reading {
    /// The texts of the Mac app, said about a PC.
    func pc(_ text: Bilingual) -> Bilingual {
        Bilingual(en: text.en.replacingOccurrences(of: "this Mac", with: "this computer").replacingOccurrences(of: "your Mac", with: "your computer"),
                  zh: text.zh.replacingOccurrences(of: "控制 Mac", with: "控制电脑"))
    }
    var result = Reading()
    do {
        let plugin = try PluginPackageIO.parse(data)
        let issues = bilingual({ PluginLinter.issues(in: plugin.rawSource) }, \.message)
        result.publishing = issues.filter { $0.0.severity == .error }.map { pc($0.1) }
        result.cautions = issues.filter { $0.0.severity == .caution }.map { pc($0.1) }
        result.capabilities = bilingual({ plugin.capabilities }, \.text).map { item, text in
            Reading.Line(icon: item.iconKey, en: pc(text).en, zh: pc(text).zh, risky: item.isRisky)
        }
        result.isReviewed = plugin.isOfficiallyReviewed
        (result.action, result.body) = (plugin.execution.actionName, plugin.execution.body)
        (result.program, result.prompt) = (plugin.programName, plugin.promptTemplate)
        result.subtitle = bilingual({ [plugin] }, \.displaySubtitle).first?.1
        (result.hasFullAccess, result.answersImages) = (plugin.hasFullAccess, plugin.answersImages)
        result.iconHasColors = plugin.iconSVG.map(PluginIcon.hasOwnColors) ?? false
        result.outputs = plugin.allowedOutputs
        result.definition = plugin
    } catch {
        result.errors = bilingual({ problems(in: error) }, \.localizedDescription).map { pc($0.1) }
    }
    return result
}

func printJSON(_ value: some Encodable) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    guard let json = try? encoder.encode(value) else { fail("Could not encode the report") }
    FileHandle.standardOutput.write(json)
}

/// One byte past the limit is enough for `parse` to say "too large"; the rest is never buffered.
func readStandardInput() -> Data {
    FileHandle.standardInput.readData(ofLength: PluginPackageIO.maxFileBytes + 1)
}

// MARK: - Signing

func signedSource(_ source: String, keyFile: String) -> String {
    do {
        let encoded = try String(contentsOfFile: keyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: encoded) else { fail(L("Invalid private key file.", "私钥文件格式无效")) }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        guard PluginSignature.officialPublicKeys.contains(key.publicKey.rawRepresentation.base64EncodedString()) else {
            fail(L(
                "Not signed: the matching public key is not in PluginSignature.officialPublicKeys, so the app would reject it.",
                "未签名：该私钥对应的公钥不在 PluginSignature.officialPublicKeys 中，App 会拒绝安装"
            ))
        }
        return try PluginSignature.sign(source, privateKey: key)
    } catch {
        fail(L("Signing failed: \(error.localizedDescription)", "签名失败：\(error.localizedDescription)"))
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("check", 3) where arguments[1] == "--json" && arguments[2] == "-":
    let result = report(readStandardInput())
    printJSON(result)
    exit(result.ok ? 0 : 1)

case ("read", 2...):
    printJSON(arguments.dropFirst().map { path in
        reading(path == "-" ? readStandardInput() : (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data())
    })

case ("check", 2...):
    let results = arguments.dropFirst().map(check)
    exit(results.allSatisfy { $0 } ? 0 : 1)

case ("sign", 3) where arguments[1] == "-":
    let result = report(readStandardInput())
    guard result.ok, let source = result.source else {
        fail(result.errors.map(\.en).joined(separator: "\n"))
    }
    FileHandle.standardOutput.write(Data(signedSource(source, keyFile: arguments[2]).utf8))

case ("sign", 3):
    let file = URL(fileURLWithPath: arguments[1])
    guard check(arguments[1]) else { fail(L("Not signed: resolve the errors above first.", "未签名：请先修复上述问题")) }
    do {
        let signed = signedSource(try String(contentsOf: file, encoding: .utf8), keyFile: arguments[2])
        try signed.write(to: file, atomically: true, encoding: .utf8)
        print(L("Signed: \(file.path)", "已签名：\(file.path)"))
    } catch {
        fail(L("Signing failed: \(error.localizedDescription)", "签名失败：\(error.localizedDescription)"))
    }

#if !os(Windows)
case ("keygen", 2):
    let path = arguments[1]
    let key = Curve25519.Signing.PrivateKey()
    // O_EXCL: never overwrite an existing key; 0600 from the first byte.
    let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard fd >= 0 else { fail(L("Not generated: \(path) already exists or is not writable.", "未生成：\(path) 已存在或无法写入")) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    handle.write(Data((key.rawRepresentation.base64EncodedString() + "\n").utf8))
    let pub = key.publicKey.rawRepresentation.base64EncodedString()
    print(L(
        """
        Private key written to \(path). Back it up offline and never commit it to the repository.
        Add this public key to PluginSignature.officialPublicKeys in PluginSecurity.swift and ship a new app release first:
        \(pub)
        """,
        """
        私钥已写入 \(path)，请离线妥善备份，切勿放入代码仓库。
        请将下方公钥加入 PluginSecurity.swift 的 officialPublicKeys 并先发布新版 App：
        \(pub)
        """
    ))
#endif

default:
    fail(usage)
}

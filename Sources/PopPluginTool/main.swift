import CryptoKit
import Foundation
import PopAllInOneCore

// Maintainer tool for the plugin library (PLUGIN_REVIEW.md). Not bundled in the app.

var usage: String {
    L(
        """
        Usage:
          swift run paio check <file…>            Validate against publishing rules (exits 1 on errors)
          swift run paio sign <file> <key-file>   Validate and append official Ed25519 signature
          swift run paio keygen <key-file>        Generate a signing keypair (one-time) and print the public key
        """,
        """
        用法：
          swift run paio check <文件…>             检查是否符合发布要求，未通过时退出码为 1
          swift run paio sign <文件> <私钥文件>     检查通过后，在文件末尾追加官方签名
          swift run paio keygen <私钥文件>          生成签名密钥（仅首次执行），并打印需写入 App 的公钥
        """
    )
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
    exit(1)
}

/// Prints what the plugin does and every issue. Returns false when it cannot be listed.
func check(_ path: String) -> Bool {
    let colon = PopLocalization.isChinese ? "：" : ": "
    let source: String
    do {
        source = try PluginPackageIO.parse(Data(contentsOf: URL(fileURLWithPath: path))).rawSource
    } catch {
        print("✗ \(path)\n  \(L("Error", "需修改"))\(colon)\(error.localizedDescription)")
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

let arguments = Array(CommandLine.arguments.dropFirst())
switch (arguments.first, arguments.count) {
case ("check", 2...):
    let results = arguments.dropFirst().map(check)
    exit(results.allSatisfy { $0 } ? 0 : 1)

case ("sign", 3):
    let file = URL(fileURLWithPath: arguments[1])
    guard check(arguments[1]) else { fail(L("Not signed: resolve the errors above first.", "未签名：请先修复上述问题")) }
    do {
        let encoded = try String(contentsOfFile: arguments[2], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: encoded) else { fail(L("Invalid private key file.", "私钥文件格式无效")) }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        guard PluginSignature.officialPublicKeys.contains(key.publicKey.rawRepresentation.base64EncodedString()) else {
            fail(L(
                "Not signed: the matching public key is not in PluginSignature.officialPublicKeys, so the app would reject it.",
                "未签名：该私钥对应的公钥不在 PluginSignature.officialPublicKeys 中，App 会拒绝安装"
            ))
        }
        let signed = try PluginSignature.sign(String(contentsOf: file, encoding: .utf8), privateKey: key)
        try signed.write(to: file, atomically: true, encoding: .utf8)
        print(L("Signed: \(file.path)", "已签名：\(file.path)"))
    } catch {
        fail(L("Signing failed: \(error.localizedDescription)", "签名失败：\(error.localizedDescription)"))
    }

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

default:
    fail(usage)
}

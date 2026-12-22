# Plugin Review & Publishing Workflow

This guide is for PopAllInOne maintainers. Plugin authors should read the [Plugin Developer Guide](Sources/PopAllInOneCore/Plugins/PluginGuide.md) ([简体中文](Sources/PopAllInOneCore/Plugins/PluginGuide.zh-Hans.md)).

An officially reviewed plugin carries a single cryptographic signature line (`--- signature <base64>`) at the end of the `.paio` file. PopAllInOne verifies that signature offline using its built-in Ed25519 public keys, regardless of where the file was hosted or shared:

- Valid signature: displays the **Officially Reviewed** badge.
- Modified after signing (or signed by an unknown key): **rejected and cannot be installed**.
- Unsigned: displays **Not Officially Reviewed** so the user can inspect the source and decide.

## One-Time Setup: Generate a Signing Keypair

1. Generate the private key on a secure offline or maintainer machine. Never commit the private key to the repository, cloud drives, or web servers:

   ```bash
   swift run paio keygen ~/paio-signing.key
   ```

2. Add the printed Base64 public key string to `PluginSignature.officialPublicKeys` in `Sources/PopAllInOneCore/Plugins/PluginSecurity.swift`.
3. Ship a new PopAllInOne app release **before** publishing signed plugins. Older app versions that do not recognize the new public key will reject files signed with it.

If a signing private key is ever compromised, generate a replacement keypair, remove the old public key from `officialPublicKeys`, re-sign all published `.paio` files, and ship an updated app release.

## Reviewing Every Submission

### 1. Automated Check (`paio check`)

```bash
swift run paio check submission.paio
```

- Any **Error** item blocks publishing; send the printed output directly back to the author.
- Any **Review** caution item flags sensitive behavior for manual inspection in Step 2.

### 2. Full Manual Code Audit

Automated checks catch formatting issues and common patterns, not intent. Read every line of the `.paio` file and verify:

- [ ] `name`, `icon`, and `description` match what the plugin actually does and do not impersonate other products or official built-ins.
- [ ] `id` does not collide with another author's published plugin. For updates, confirm the submitter is the original author.
- [ ] Every declared permission is strictly required. Reject script plugins when `open` or `ai` achieves the same result.
- [ ] Plugins requesting `full` or combining `network` and `files` include a clear justification with no narrower alternative.
- [ ] Network destinations are fixed and disclosed in `description`, with zero unrelated telemetry.
- [ ] Source code is straightforward and readable: no obfuscation, download-and-execute (`curl | sh`), encoded payload execution, or opaque long strings.
- [ ] Selected text (`$POP_TEXT`, `os.environ["POP_TEXT"]`) is treated strictly as untrusted data: properly quoted, never interpolated into shell commands, and never passed to `eval` or `exec`.
- [ ] `ai` prompt templates contain no prompt-injection traps designed to leak user secrets.
- [ ] For version updates, diff line-by-line against the previous release, focusing on newly added permissions or URLs.

### 3. Sandbox & Edge-Case Testing

Open the `.paio` file in **Settings > Plugins** and use the **Test** dock to run:

- Normal input
- Empty input
- Very long multi-line input
- Input containing quotes, backticks, and `$(...)`

Because `permissions: full` bypasses `sandbox-exec`, always test `full` plugins inside a dedicated VM or secondary macOS user account.

### 4. Sign the Plugin (`paio sign`)

```bash
swift run paio sign submission.paio ~/paio-signing.key
```

`paio sign` re-runs `PluginLinter` first and refuses to sign if any publishing error exists. Once signed, do not edit the file or allow web hosts to alter its line endings or character encoding.

### 5. Publish

Host the signed `.paio` file unchanged. Recommended HTTP response headers:

```text
Content-Type: application/vnd.popallinone.plugin
Content-Disposition: attachment; filename="<id>.paio"
```

When the official plugin directory goes live, set `PluginPackageIO.officialCatalogURL` so **Browse Directory** appears automatically in **Settings > Plugins**.

## Takedowns

Remove the `.paio` file from the directory and post a short explanation on the listing page.

PopAllInOne does not currently poll a remote revocation list or auto-disable already installed plugins; an Ed25519 signature attests that a specific file version passed human review at signing time.

## Future Directory Infrastructure

- Web catalog listing and submission portal
- Submitter identity verification and `id` ownership registry (currently verified manually)
- Signed revocation list and opt-in plugin update checks

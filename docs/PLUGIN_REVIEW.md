# Reviewing plugins

For PopAllInOne maintainers. Authors should read the [plugin docs](https://popallin.one/plugins/guide) ([简体中文](https://popallin.one/zh/plugins/guide)).

A reviewed plugin ends with one signature line (`--- signature <base64>`). The app verifies it offline with its built-in Ed25519 public keys, wherever the file came from:

- **Valid**: shown as officially reviewed. Only these install in one click from the website.
- **Changed after signing, or signed with an unknown key**: rejected.
- **Unsigned**: shown as not reviewed. The user can read the source and decide.

## How a submission moves

1. **Automatic checks.** The author pastes or drops the file at [popallin.one/plugins/submit](https://popallin.one/plugins/submit) and sees the result while typing. The server runs the same `paio check` as the app. A file with an error never enters the queue.
2. **Ownership and version.** The first author to have an `id` accepted owns it. An update must raise the version. Names and ids that look like PopAllInOne itself are reserved.
3. **Queue.** `/admin` lists submissions, simple ones first. Each has a level: *low risk* for links and AI prompts, *script* for scripts without permissions, *needs care* for anything that asks for a permission or that the checker flagged, such as a new permission or address in an update.
4. **Reading.** The review page shows what the plugin can do, what to look at, the author's record, and the source or the line-by-line changes. Every item of the checklist must be ticked before the button works.
5. **Decision.** *Sign and publish* sends the file to the signer and lists it. *Ask for changes* and *Reject* need a reason, which the author sees under My plugins.

Everything is written to the log at `/admin/audit`, and each signature to `signer-log/signed.jsonl` on the server.

## What to look for

The automatic check finds format problems and known patterns. It does not understand intent. Read every line:

- The name, icon and description match what the code does. It does not pretend to be another product.
- Every permission is needed. If `open` or `ai` can do the job, a script should not.
- `full`, or `network` together with `files`, has a clear reason and no narrower way. `localhost` without a port is only for a plugin that lets the user choose the port.
- With `ai`, the user's own AI answers whatever the script asks, up to 5 times per run. The description says what is asked, and nothing asks for more than the job needs.
- With `links` or `page`, the address of the page or the selection leaves the Mac only where the description says so.
- With `provides: ai`, everything the user asks through that menu entry passes through the script. The description must name where it goes.
- `command` starts a well-known program, the description names it, and `homepage` leads to where to get it. No flag lets an AI program act without asking (`--yolo`, `--dangerously-skip-permissions`).
- A folder such as `write:~/.codex` in `permissions` belongs to the program that is started. The sandbox keeps the well-known settings that start commands closed (`PluginFolder.startsCommands`), but not those of every program, so a plugin that only needs to read text has no business there. `write:` is for plugins that really change something.
- No `--- python`, unless the job needs it and the description says so. macOS does not include Python.
- `option.*` and `ask` are named so that a user knows what to enter, and a `secret` goes only to the service it belongs to.
- Network addresses are fixed, and the description says that text is sent there.
- The code is readable. No hidden or encoded code, no download and run.
- The selection is data. It is quoted, never pasted into a command, never passed to `eval` or `exec`.
- AI prompts contain nothing that tries to get secrets out of the user's text or tools.
- In an update, the changes match the stated reason.

Then try it: use *Download to test* on the review page, open the file in the app and run it in the Test dock with normal text, nothing, very long text, and text with quotes, backticks and `$(...)`. `permissions: full` has no sandbox, so test those only in a virtual machine or a separate macOS user.

## Removing a plugin

Use **Remove** on `/admin/plugins`. The file and page stop being served at once, with a reason on the page. The author can also remove their own plugin. An account that submits harmful plugins can be blocked on the review page.

The app does not disable copies that are already installed. If one is dangerous, say so on its page and in the changelog.

## The signing key

The private key is on the server in `secrets/signer/plugin-signing.key`, readable only by the `signer` container. That container has no network and accepts one request over a unix socket: sign this text. It repeats every publishing check first. The web container cannot read the key. This was chosen over signing on the maintainer's Mac so that review works from any device.

Keep one offline copy of the key. Never put it in the repository, in CI or in a chat.

**If the key may have leaked:**

1. Stop the signer: `docker compose stop signer`.
2. Create a new key with `cd macos && swift run paio keygen <file>` and replace the public key in `PluginSignature.officialPublicKeys` ([PluginSecurity.swift](../macos/Sources/PopAllInOnePluginKit/PluginSecurity.swift)).
3. Release the app. Older versions reject files signed with the new key, so release first.
4. Put the new key on the server, start the signer and publish the listed plugins again.

## Official plugins

They live in [`Plugins/`](../Plugins) and are published by `web/deploy.sh`, which runs `publish.js` with the same checks and the same signer. To change one, edit the file, raise its version and deploy. A file has its name and description in one language; the website has the other in `OFFICIAL` (`web/views.js`). One that uses fields the released app does not know carries `minAppVersion` and must wait for that release.

Two plugins need full access for macOS automation. Test each by hand after changes. `send-to-muse` pastes into Muse. `bob-translate` uses [Bob's scripting interface](https://bobtranslate.com/guide/integration/applescript.html) to send text or a screenshot. Check both inputs in Bob 1.5 or later, with the clipboard and original selection unchanged.

## By hand

```bash
cd macos
swift run paio check submission.paio
swift run paio sign submission.paio <private-key-file>
```

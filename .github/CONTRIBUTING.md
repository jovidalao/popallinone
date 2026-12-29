# Contributing

Thanks for helping. Issues and pull requests are welcome in English or Chinese.

## Ways to help

- **Make a plugin.** No Swift needed: a plugin is one text file. Read the [guide](https://popallin.one/plugins/guide) and [submit it on the website](https://popallin.one/plugins/submit).
- **Report a bug.** Include the app you were using and the text from Settings > General > Selection Diagnostics > Copy Diagnostics. It contains no selected content.
- **Fix something.** For anything bigger than a small fix, open an issue first so nobody works in vain.

## Build and test

You need a Mac with Xcode 26 or later. The app itself runs on macOS 14 and later.

```bash
cd macos && swift test
```

```bash
cd macos && ./Scripts/bundle_app.sh && open dist/PopAllInOne.app
```

The script needs an Apple Development certificate. A free Apple ID is enough: add it in Xcode > Settings > Accounts, then create the certificate under Manage Certificates. The app is never signed ad hoc, because macOS would forget the Accessibility and Screen Recording permissions after every build.

The website needs Node 26 and has no packages to install:

```bash
(cd macos && swift build --product paio) && cd web && npm run dev
```

## Before you open a pull request

1. Read [AGENTS.md](../AGENTS.md). Those rules exist because each one broke once. [DEVELOPMENT.md](../DEVELOPMENT.md) explains the reasons.
2. Put every user-facing text in both languages: `L("English", "简体中文")`. English is the main text.
3. `swift test` passes with no warnings. For the website, `node --test` passes in `web/`.
4. Add a test for behavior that could break.
5. Add a line to `CHANGELOG.md` and `CHANGELOG.zh-CN.md` if users will notice the change.

By contributing you agree that your work is licensed under [GPL-3.0](../LICENSE).

## Releasing (maintainer)

1. Once only: run `macos/Scripts/setup_release_secrets.sh` to store the Developer ID certificate and the notarization key in the `release` environment.
2. Once only: run `macos/Scripts/setup_update_key.sh`, then commit `macos/Resources/sparkle-public-key.txt`. Without it a release is built with automatic updates left out. Back up the private key from your Keychain: if it is lost, installed copies can no longer update themselves.
3. Once only: at [developer.apple.com](https://developer.apple.com/account/resources/profiles/list) register the App ID `com.popallinone.app`, create a **Developer ID** profile for it with the same certificate, and commit the download as `macos/Resources/DeveloperID.provisionprofile` (it holds nothing secret, and every copy of the app carries it). A profile belongs to one certificate: when you renew the certificate, make a new one. Without it people have to copy the iCloud sync key between Macs by hand.
4. Add a section such as `## 26.12.1` to both changelogs and merge it to `main`. The version is year.month.number: two digits for the year, no leading zero (`27.1.1`), and the number starts at 1 again each month. Use the month you tag in. Never go back to `1.x`: installed copies would take it for an older version.
5. Push the tag:

   ```bash
   git tag v26.12.1 && git push origin v26.12.1
   ```

GitHub Actions tests, builds a universal app, signs it, has Apple notarize it and publishes the DMG with checksums, build provenance and the signed update feed (`appcast.xml`). The website picks up the new version within ten minutes.

# Security

## Reporting a problem

Please [report it privately on GitHub](https://github.com/jovidalao/popallinone/security/advisories/new), not in a public issue. Include the version, what an attacker could do, and the steps or a sample `.paio` file. English and Chinese are both fine.

You will get a first answer within a week. Fixes ship in the next release, and you are credited in the changelog if you want to be.

Only the latest release gets security fixes.

## What counts

PopAllInOne reads selected text and the screen, so these matter most:

- text or screenshots leaving the Mac without the user choosing it
- a plugin escaping its sandbox, using a permission it did not declare, or installing without the review window
- a changed plugin that still passes the signature check
- a local process reading history or screenshots through `popagent` without permission
- redaction that leaves readable content behind
- replaced text going to the wrong app or field
- on popallin.one: publishing without review, signing in as someone else, or reaching the signing key

A plugin in the directory that behaves badly is also a security problem. Report it the same way and it can be taken down right away.

## How the plugin directory is protected

Each file is checked automatically, read by a person and then signed. The signing key lives in a container with no network access that accepts only one request: sign this text, after running the checks again. The app verifies the signature itself, so the website cannot hand out a changed file. Details are in [PLUGIN_REVIEW.md](../docs/PLUGIN_REVIEW.md).

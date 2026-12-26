#!/bin/zsh
# One-time maintainer setup: makes the key that signs app updates. The private half stays in your login Keychain and in
# the `release` environment on GitHub; the public half goes into Resources/sparkle-public-key.txt, to be committed.
# Keep a backup of the private key (Keychain item "Private key for signing Sparkle updates"): without it, the app
# people already have can never be updated again.
set -euo pipefail

cd "$(dirname "$0")/.."
REPO="${1:-jovidalao/popallinone}"
gh auth status >/dev/null || { echo "✗ Run 'gh auth login' first." >&2; exit 1; }
swift package resolve
KEYS=.build/artifacts/sparkle/Sparkle/bin/generate_keys

"$KEYS" --account popallinone >/dev/null
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$KEYS" --account popallinone -x "$TMP/private" >/dev/null
gh secret set SPARKLE_PRIVATE_KEY --repo "$REPO" --env release < "$TMP/private"
"$KEYS" --account popallinone -p > Resources/sparkle-public-key.txt

echo "✓ Done. Commit Resources/sparkle-public-key.txt; the next release can then update itself."

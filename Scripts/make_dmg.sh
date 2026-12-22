#!/bin/zsh
# Packs dist/PopAllInOne.app into dist/PopAllInOne.dmg with an Applications shortcut.
set -euo pipefail
cd "$(dirname "$0")/.."

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R dist/PopAllInOne.app "$STAGING/"
ln -s /Applications "$STAGING/Applications"
hdiutil create -quiet -volname PopAllInOne -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov dist/PopAllInOne.dmg
echo "==> dist/PopAllInOne.dmg"

#!/bin/zsh
# Packs dist/PopAllInOne.app into dist/PopAllInOne.dmg with an Applications shortcut.
# Resources/dmg holds the window's picture and icon positions (see web/tools/media/README.md). They only fit the volume
# name, app name and file names used here.
set -euo pipefail
cd "$(dirname "$0")/.."

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R dist/PopAllInOne.app "$STAGING/"
ln -s /Applications "$STAGING/Applications"
cp Resources/dmg/DS_Store "$STAGING/.DS_Store"
cp Resources/dmg/background.tiff "$STAGING/.background.tiff"
hdiutil create -quiet -volname PopAllInOne -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov dist/PopAllInOne.dmg
echo "==> dist/PopAllInOne.dmg"

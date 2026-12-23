#!/bin/zsh
# Packs dist/PopAllInOne.app into dist/PopAllInOne.dmg with an Applications shortcut.
# Resources/dmg holds the window's picture and icon positions (see web/tools/media/README.md). They only fit the volume
# name, app name and file names used here.
set -euo pipefail
cd "$(dirname "$0")/.."

WORK="$(mktemp -d)"
STAGING="$WORK/files"
mkdir "$STAGING"
trap 'hdiutil detach -quiet "$WORK/volume" 2> /dev/null || true; rm -rf "$WORK"' EXIT
cp -R dist/PopAllInOne.app "$STAGING/"
ln -s /Applications "$STAGING/Applications"
cp Resources/dmg/DS_Store "$STAGING/.DS_Store"
cp Resources/dmg/background.tiff "$STAGING/.background.tiff"
cp Resources/AppIcon.icns "$STAGING/.VolumeIcon.icns"
# The mounted volume shows .VolumeIcon.icns once its root has the "custom icon" flag (0x0400). hdiutil does not take that
# flag over from the folder, so it is set on a writable image, which is then compressed.
hdiutil create -quiet -volname PopAllInOne -srcfolder "$STAGING" -fs HFS+ -format UDRW "$WORK/rw.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$WORK/volume" "$WORK/rw.dmg"
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$WORK/volume"
hdiutil detach -quiet "$WORK/volume"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -ov -o dist/PopAllInOne.dmg
# The same icon on the file itself. It is an extended attribute, so it stays on this Mac: browsers do not download it.
osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.setIconForFileOptions($.NSImage.alloc.initWithContentsOfFile("Resources/AppIcon.icns"), "dist/PopAllInOne.dmg", 0)' > /dev/null || true
echo "==> dist/PopAllInOne.dmg"

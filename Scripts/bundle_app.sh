#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

BUILD_CONFIG="${1:-release}"

# DISTRIBUTION=1 (release.yml): universal build signed for people who download it. Otherwise: a local build for this Mac.
if [[ -n "${DISTRIBUTION:-}" ]]; then
    CERTIFICATE="Developer ID Application"
    TIMESTAMP=(--timestamp)
    BUILD_FLAGS=(-c "$BUILD_CONFIG" --arch arm64 --arch x86_64)
else
    CERTIFICATE="Apple Development"
    TIMESTAMP=()
    BUILD_FLAGS=(-c "$BUILD_CONFIG")
fi

# The newest changelog entry is the version. The build number only ever grows.
VERSION="${VERSION:-$(sed -nE 's/^## ([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' CHANGELOG.md | head -1)}"
BUILD_NUMBER="$(git rev-list --count HEAD)"

# Real certificate only (AGENTS.md rule 1): an ad-hoc signature changes the CDHash on every build
# and silently drops the Accessibility / Screen Recording grants. Check before touching dist/.
SIGN_HASH="$(security find-identity -v -p codesigning 2>/dev/null | awk -v cert="$CERTIFICATE:" 'index($0, cert) {print $2; exit}')"
if [[ -z "$SIGN_HASH" ]]; then
    echo "==> Error: no $CERTIFICATE certificate in the Keychain; refusing to ad-hoc sign. dist/ left untouched." >&2
    exit 1
fi

echo "==> Building PopAllInOne $VERSION ($BUILD_NUMBER, $BUILD_CONFIG)..."
swift build "${BUILD_FLAGS[@]}"

BIN_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
EXECUTABLE="$BIN_DIR/PopAllInOne"

APP_DIR="$ROOT_DIR/dist/PopAllInOne.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "$MACOS_DIR/PopAllInOne"
chmod +x "$MACOS_DIR/PopAllInOne"
# Short-lived Vision OCR helper: must sit beside the main executable (VisionHelperClient looks there).
cp "$BIN_DIR/PopAllInOneVisionHelper" "$MACOS_DIR/PopAllInOneVisionHelper"
chmod +x "$MACOS_DIR/PopAllInOneVisionHelper"
# MCP server / command line that other AI agents run; agents' configs point at this exact path.
cp "$BIN_DIR/popagent" "$MACOS_DIR/popagent"
chmod +x "$MACOS_DIR/popagent"

# Copy SwiftPM resource bundles (KubaiIcons_KubaiIcons.bundle, etc.) into Contents/Resources so Bundle.module resolves cleanly!
for bundle in "$BIN_DIR"/*.bundle(N); do
    cp -R "$bundle" "$RESOURCES_DIR/"
done

# Generate & embed multi-resolution macOS squircle AppIcon.icns and .paio document icon PluginIcon.icns
ICON_ASSET="$ROOT_DIR/Resources/AppIcon.icns"
if [[ ! -f "$ICON_ASSET" || "$ROOT_DIR/Resources/AppIcon.png" -nt "$ICON_ASSET" || "$ROOT_DIR/Scripts/generate_app_icon.swift" -nt "$ICON_ASSET" ]]; then
    echo "==> Generating macOS AppIcon.icns..."
    swift "$ROOT_DIR/Scripts/generate_app_icon.swift" "$ICON_ASSET"
fi
cp "$ICON_ASSET" "$RESOURCES_DIR/AppIcon.icns"

PLUGIN_ICON_ASSET="$ROOT_DIR/Resources/PluginIcon.icns"
if [[ ! -f "$PLUGIN_ICON_ASSET" || "$ROOT_DIR/Scripts/generate_plugin_icon.swift" -nt "$PLUGIN_ICON_ASSET" ]]; then
    echo "==> Generating .paio document icon PluginIcon.icns..."
    swift "$ROOT_DIR/Scripts/generate_plugin_icon.swift" "$PLUGIN_ICON_ASSET"
fi
cp "$PLUGIN_ICON_ASSET" "$RESOURCES_DIR/PluginIcon.icns"

mkdir -p "$RESOURCES_DIR/en.lproj" "$RESOURCES_DIR/zh-Hans.lproj"

cat > "$RESOURCES_DIR/en.lproj/InfoPlist.strings" << 'EN_STRINGS'
"CFBundleDisplayName" = "PopAllInOne";
"CFBundleName" = "PopAllInOne";
"NSScreenCaptureUsageDescription" = "PopAllInOne uses Screen Recording to freeze the screen for Screen Brush, extract highlighted text (OCR), and capture circled regions.";
"NSAppleEventsUsageDescription" = "PopAllInOne uses Automation on demand to hand off prompts to desktop AI apps or terminal sessions.";
"PopAllInOne Plugin" = "PopAllInOne Plugin";
EN_STRINGS

cat > "$RESOURCES_DIR/zh-Hans.lproj/InfoPlist.strings" << 'ZH_STRINGS'
"CFBundleDisplayName" = "PopAllInOne";
"CFBundleName" = "PopAllInOne";
"NSScreenCaptureUsageDescription" = "PopAllInOne 使用屏幕录制权限提供屏幕画笔冻屏、涂抹提取文字（OCR）与圈选局部截图功能。";
"NSAppleEventsUsageDescription" = "PopAllInOne 按需使用自动化权限向桌面 AI 客户端或终端转交内容。";
"PopAllInOne Plugin" = "PopAllInOne 插件";
ZH_STRINGS

cat > "$CONTENTS_DIR/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>PopAllInOne</string>
    <key>CFBundleExecutable</key>
    <string>PopAllInOne</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.popallinone.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>PopAllInOne</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>PopAllInOne uses Screen Recording to freeze the screen for Screen Brush, extract highlighted text (OCR), and capture circled regions.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>PopAllInOne uses Automation on demand to hand off prompts to desktop AI apps or terminal sessions.</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>PopAllInOne Plugin</string>
            <key>CFBundleTypeIconFile</key>
            <string>PluginIcon</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.popallinone.plugin</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.popallinone.plugin</string>
            <key>UTTypeDescription</key>
            <string>PopAllInOne Plugin</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
                <string>public.content</string>
            </array>
            <key>UTTypeIconFile</key>
            <string>PluginIcon</string>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>paio</string>
                </array>
                <key>public.mime-type</key>
                <array>
                    <string>application/vnd.popallinone.plugin</string>
                </array>
            </dict>
        </dict>
    </array>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.popallinone.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>popallinone</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "==> Signing PopAllInOne.app with the $CERTIFICATE certificate ($SIGN_HASH)..."
# Inside out, and with the hardened runtime in local builds too, so a local build behaves like the one people download.
# The helpers get no entitlements and have no TCC identity of their own.
SIGN=(codesign --force --options runtime "${TIMESTAMP[@]}" --sign "$SIGN_HASH")
"${SIGN[@]}" "$MACOS_DIR/PopAllInOneVisionHelper" "$MACOS_DIR/popagent"
"${SIGN[@]}" --entitlements "$ROOT_DIR/Resources/PopAllInOne.entitlements" "$APP_DIR"

codesign --verify --deep --strict --verbose=2 "$APP_DIR"
echo "==> Done! Packaged app at: $APP_DIR"

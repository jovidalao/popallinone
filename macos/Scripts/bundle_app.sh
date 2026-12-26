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
VERSION="${VERSION:-$(sed -nE 's/^## ([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' ../CHANGELOG.md | head -1)}"
BUILD_NUMBER="$(git rev-list --count HEAD)"
# Only a published build updates itself, and only once Scripts/setup_update_key.sh has made the key.
UPDATE_KEYS=""
if [[ -n "${DISTRIBUTION:-}" && -s Resources/sparkle-public-key.txt ]]; then
    UPDATE_KEYS="<key>SUFeedURL</key>
    <string>https://github.com/jovidalao/popallinone/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>$(tr -d '[:space:]' < Resources/sparkle-public-key.txt)</string>
    <key>SURequireSignedFeed</key>
    <true/>
    <key>SUVerifyUpdateBeforeExtraction</key>
    <true/>"
fi

# Real certificate only (AGENTS.md rule 1): an ad-hoc signature changes the CDHash on every build
# and silently drops the Accessibility / Screen Recording grants. Check before touching dist/.
SIGN_HASH="$(security find-identity -v -p codesigning 2>/dev/null | awk -v cert="$CERTIFICATE:" 'index($0, cert) {print $2; exit}')"
if [[ -z "$SIGN_HASH" ]]; then
    echo "==> Error: no $CERTIFICATE certificate in the Keychain; refusing to ad-hoc sign. dist/ left untouched." >&2
    exit 1
fi

# iCloud Keychain (it carries the sync key between Macs) needs entitlements that only a provisioning profile may grant:
# macOS refuses to start an app that claims them without one. So they are added only with a profile that fits this
# app, certificate and Mac. Without one everything else works and the sync key is copied by hand.
RELEASE_PROFILE="Resources/DeveloperID.provisionprofile"
PROFILE=""
TEAM_ID=""
use_profile_if_it_fits() {
    local plist app_id cert i=0
    plist="$(security cms -D -i "$1" 2>/dev/null)" || return 1
    field() { plutil -extract "$1" raw -o - - 2>/dev/null <<< "$plist"; }
    app_id="$(field 'Entitlements.com\.apple\.application-identifier')" || return 1
    [[ "${app_id#*.}" == "com.popallinone.app" || "${app_id#*.}" == "*" ]] || return 1
    [[ "$(field ExpirationDate)" > "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ]] || return 1
    if [[ "$(field ProvisionsAllDevices)" != "true" ]]; then
        [[ -n "$THIS_MAC" ]] || return 1
        plutil -extract ProvisionedDevices json -o - - <<< "$plist" | grep -qF "\"$THIS_MAC\"" || return 1
    fi
    while cert="$(field "DeveloperCertificates.$i")"; do
        if [[ "$(base64 --decode <<< "$cert" | shasum | cut -c1-40 | tr a-f A-F)" == "$SIGN_HASH" ]]; then
            PROFILE="$1"
            TEAM_ID="${app_id%%.*}"
            return 0
        fi
        i=$((i + 1))
    done
    return 1
}
if [[ -n "${DISTRIBUTION:-}" ]]; then
    if [[ -f "$RELEASE_PROFILE" ]]; then
        use_profile_if_it_fits "$RELEASE_PROFILE" || { echo "==> Error: $RELEASE_PROFILE has expired or does not fit this app and certificate." >&2; exit 1; }
    fi
else
    THIS_MAC="$(system_profiler SPHardwareDataType | awk '/Provisioning UDID/ {print $3}')"
    for candidate in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"/*.provisionprofile(N) \
                     "$HOME/Library/MobileDevice/Provisioning Profiles"/*.provisionprofile(N); do
        use_profile_if_it_fits "$candidate" && break
    done
fi
[[ -n "$PROFILE" ]] || echo "==> Note: no provisioning profile fits, so this build cannot use iCloud Keychain for the sync key."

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

# Sparkle, without its XPC services: only a sandboxed app needs them.
mkdir -p "$CONTENTS_DIR/Frameworks"
SPARKLE="$CONTENTS_DIR/Frameworks/Sparkle.framework"
ditto "$ROOT_DIR"/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-*/Sparkle.framework "$SPARKLE"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices" "$SPARKLE"/{Headers,PrivateHeaders,Modules} "$SPARKLE"/Versions/B/{Headers,PrivateHeaders,Modules}
install_name_tool -add_rpath @executable_path/../Frameworks "$MACOS_DIR/PopAllInOne"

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

cat > "$RESOURCES_DIR/zh-Hans.lproj/Localizable.strings" << 'ZH_STRINGS'
"Translate Text" = "翻译文字";
"Translates text with the engine and language chosen in PopAllInOne." = "用 PopAllInOne 中选定的引擎和目标语言翻译。";
"Ask AI" = "问 AI";
"Sends a request, and text to work on, to the AI chosen in PopAllInOne." = "把要求和待处理的文字交给 PopAllInOne 中选定的 AI。";
"Save to Notes App" = "存入笔记";
"Saves text to the notes app chosen in PopAllInOne." = "把文字存入 PopAllInOne 中选定的笔记工具。";
"Redact Image" = "图片打码";
"Covers keys, card and ID numbers, addresses, faces and codes in an image, on this Mac. Names are not recognized." = "在本机遮盖图片里的密钥、卡号、证件号、地址、人脸和二维码。不识别姓名。";
"Open Screen Brush" = "打开屏幕画笔";
"Freezes the screen so you can mark text or circle an area." = "冻结屏幕，涂抹文字或圈选区域。";
"Text" = "文字";
"Request" = "要求";
"Image" = "图片";
ZH_STRINGS

echo "==> Describing the Shortcuts actions..."
# Xcode does this for its own projects; `swift build` does not. The description is the same for every architecture.
INTENTS_DIR="$(mktemp -d)"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
echo '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider"]' > "$INTENTS_DIR/protocols.json"
xcrun swiftc -c -wmo -parse-as-library -module-name PopAllInOne -target arm64-apple-macos14.0 -sdk "$SDK" \
    -I "$BIN_DIR" -I "$BIN_DIR/Modules" -F "$ROOT_DIR"/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-*(N[1]) \
    -emit-const-values -emit-const-values-path "$INTENTS_DIR/PopAllInOne.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$INTENTS_DIR/protocols.json" \
    -o "$INTENTS_DIR/intents.o" Sources/PopAllInOne/ShortcutIntents.swift
echo "$ROOT_DIR/Sources/PopAllInOne/ShortcutIntents.swift" > "$INTENTS_DIR/sources.txt"
echo "$INTENTS_DIR/PopAllInOne.swiftconstvalues" > "$INTENTS_DIR/values.txt"
xcrun appintentsmetadataprocessor --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --module-name PopAllInOne \
    --sdk-root "$SDK" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" --platform-family macOS --deployment-target 14.0 \
    --target-triple arm64-apple-macos14.0 --source-file-list "$INTENTS_DIR/sources.txt" --swift-const-vals-list "$INTENTS_DIR/values.txt" \
    --binary-file "$MACOS_DIR/PopAllInOne" --output "$RESOURCES_DIR" --compile-time-extraction --force
rm -rf "$INTENTS_DIR"
grep -q RedactImageIntent "$RESOURCES_DIR/Metadata.appintents/extract.actionsdata"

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
    $UPDATE_KEYS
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
"${SIGN[@]}" "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"
"${SIGN[@]}" "$MACOS_DIR/PopAllInOneVisionHelper" "$MACOS_DIR/popagent"
ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$ENTITLEMENTS"' EXIT
cp "$ROOT_DIR/Resources/PopAllInOne.entitlements" "$ENTITLEMENTS"
if [[ -n "$PROFILE" ]]; then
    cp "$PROFILE" "$CONTENTS_DIR/embedded.provisionprofile"
    chmod 644 "$CONTENTS_DIR/embedded.provisionprofile"
    xattr -c "$CONTENTS_DIR/embedded.provisionprofile"
    /usr/libexec/PlistBuddy \
        -c "Add :com.apple.application-identifier string $TEAM_ID.com.popallinone.app" \
        -c "Add :com.apple.developer.team-identifier string $TEAM_ID" \
        -c "Add :keychain-access-groups array" \
        -c "Add :keychain-access-groups:0 string $TEAM_ID.com.popallinone.app" "$ENTITLEMENTS"
fi
"${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP_DIR"

codesign --verify --deep --strict --verbose=2 "$APP_DIR"
echo "==> Done! Packaged app at: $APP_DIR"

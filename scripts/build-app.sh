#!/bin/bash
# Builds WinSnap.app and, with --install, copies it to /Applications and opens it.
#
#   ./scripts/build-app.sh            build into ./build/WinSnap.app
#   ./scripts/build-app.sh --install  build, install to /Applications, launch
#
# Signing: uses your "Apple Development" certificate if one exists (created when you sign
# in to Xcode > Settings > Accounts), otherwise the private "WinSnap Local Signing"
# certificate from scripts/make-signing-cert.sh. Either keeps the Accessibility and Screen
# Recording permissions across rebuilds. Without both it falls back to ad-hoc signing, and
# macOS will ask for the permissions again after every rebuild.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="WinSnap"
BUNDLE_ID="com.panav.winsnap"
OUT="build/${APP_NAME}.app"
# Assemble and sign outside the repo: when the repo is in an iCloud-synced folder
# (Desktop & Documents), the sync tags the bundle with Finder info and codesign refuses it.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="${STAGE}/${APP_NAME}.app"

echo "==> Compiling (release)"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/${APP_NAME}"

echo "==> Assembling ${OUT}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/${APP_NAME}"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# App icon: Resources/AppIcon.png (1024 px, drawn from Resources/AppIcon.svg) -> .icns.
ICON_SRC="Resources/AppIcon.png"
if [[ ! -f "$ICON_SRC" && -f Resources/AppIcon.svg ]]; then
    swift scripts/render-icon.swift Resources/AppIcon.svg "$ICON_SRC" || true
fi
if [[ -f "$ICON_SRC" ]] && command -v iconutil >/dev/null; then
    echo "==> Making app icon"
    ICONSET="${STAGE}/AppIcon.iconset"
    mkdir -p "$ICONSET"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
        sips -z $((size * 2)) $((size * 2)) "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'Apple Development' | sed -E 's/.*"(.*)"/\1/' || true)"
LOCAL_IDENTITY="WinSnap Local Signing"
if [[ -n "$IDENTITY" ]]; then
    echo "==> Signing with: $IDENTITY"
    codesign --force --options runtime --sign "$IDENTITY" "$APP"
elif security find-certificate -c "$LOCAL_IDENTITY" >/dev/null 2>&1; then
    echo "==> Signing with: $LOCAL_IDENTITY"
    codesign --force --sign "$LOCAL_IDENTITY" "$APP"
else
    echo "==> No Apple Development certificate found; signing ad-hoc."
    echo "    You will need to re-grant Accessibility after each rebuild."
    codesign --force --sign - "$APP"
fi

rm -rf "$OUT"
mkdir -p build
cp -R "$APP" "$OUT"

if [[ "${1:-}" == "--install" ]]; then
    echo "==> Installing to /Applications"
    pkill -x "$APP_NAME" 2>/dev/null || true
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP" /Applications/
    touch "/Applications/${APP_NAME}.app"      # nudge Finder to pick up a new icon
    open "/Applications/${APP_NAME}.app"
fi

echo "==> Done: $OUT"

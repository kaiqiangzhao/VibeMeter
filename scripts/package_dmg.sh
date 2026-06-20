#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ $# -gt 0 ]]; then
    APP_PATH="$1"
else
    APP_PATH="$(find "$HOME/Library/Developer/Xcode/DerivedData" -path "*/Build/Products/Release/VibeMeter.app" -type d -print -quit)"
fi
VERSION="${VERSION:-1.0}"
VOLUME_NAME="VibeMeter"
DIST_DIR="$ROOT_DIR/dist"
STAGING_DIR="$DIST_DIR/dmg-root"
RW_DMG="$DIST_DIR/VibeMeter-rw.dmg"
FINAL_DMG="$DIST_DIR/VibeMeter-$VERSION.dmg"
MOUNT_DIR="$(mktemp -d /tmp/vibemeter-dmg.XXXXXX)"
SWIFT_CACHE_DIR="$(mktemp -d /tmp/vibemeter-swift-cache.XXXXXX)"

if [[ ! -d "$APP_PATH" ]]; then
    echo "App not found. Build Release first or pass /path/to/VibeMeter.app." >&2
    exit 66
fi

cleanup() {
    hdiutil detach "$MOUNT_DIR" -quiet >/dev/null 2>&1 || true
    rm -rf "$MOUNT_DIR"
    rm -rf "$SWIFT_CACHE_DIR"
}
trap cleanup EXIT

rm -rf "$STAGING_DIR" "$RW_DMG" "$FINAL_DMG"
mkdir -p "$STAGING_DIR/.background"

ditto "$APP_PATH" "$STAGING_DIR/VibeMeter.app"
ln -s /Applications "$STAGING_DIR/Applications"
swift -module-cache-path "$SWIFT_CACHE_DIR" \
    "$ROOT_DIR/scripts/make_dmg_background.swift" \
    "$STAGING_DIR/.background/background.png"

hdiutil create \
    -volname "$VOLUME_NAME" \
    -srcfolder "$STAGING_DIR" \
    -fs HFS+ \
    -format UDRW \
    -size 64m \
    "$RW_DMG" \
    -quiet

hdiutil attach "$RW_DMG" -mountpoint "$MOUNT_DIR" -quiet

osascript <<APPLESCRIPT
tell application "Finder"
    activate
    set installerWindow to make new Finder window to folder (POSIX file "$MOUNT_DIR" as alias)
    set current view of installerWindow to icon view
    set toolbar visible of installerWindow to false
    set statusbar visible of installerWindow to false
    set bounds of installerWindow to {120, 120, 760, 520}

    set viewOptions to icon view options of installerWindow
    set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
    set text size of viewOptions to 13
    set background picture of viewOptions to (POSIX file "$MOUNT_DIR/.background/background.png" as alias)

    set position of item "VibeMeter.app" of installerWindow to {190, 218}
    set position of item "Applications" of installerWindow to {450, 218}

    delay 2
    close installerWindow
end tell
APPLESCRIPT

for _ in {1..20}; do
    [[ -f "$MOUNT_DIR/.DS_Store" ]] && break
    sleep 0.5
done

if [[ ! -f "$MOUNT_DIR/.DS_Store" ]]; then
    echo "Finder did not persist DMG layout (.DS_Store missing)." >&2
    exit 1
fi

rm -rf "$MOUNT_DIR/.fseventsd" "$MOUNT_DIR/.Trashes" "$MOUNT_DIR/.TemporaryItems"
sync
hdiutil detach "$MOUNT_DIR" -quiet
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$FINAL_DMG" -quiet
rm -f "$RW_DMG"

echo "$FINAL_DMG"

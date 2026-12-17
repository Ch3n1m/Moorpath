#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
DMG="${1:?Usage: verify-dmg.sh path/to/Moorpath.dmg}"
case "$DMG" in /*) ;; *) DMG="$ROOT/$DMG";; esac
hdiutil verify "$DMG"
(cd "$(dirname "$DMG")" && shasum -a 256 -c "$(basename "$DMG").sha256")
CHECK=$(mktemp -d "$ROOT/build/install-check.XXXXXX")
MOUNT="$CHECK/volume"; mkdir -p "$MOUNT"
MOUNTED=0
cleanup() {
    if [ "$MOUNTED" = 1 ]; then hdiutil detach "$MOUNT" >/dev/null || return; fi
    rm -rf "$CHECK"
}
trap cleanup EXIT
hdiutil attach -readonly -nobrowse -mountpoint "$MOUNT" "$DMG"
MOUNTED=1
[ -L "$MOUNT/Applications" ]
[ "$(readlink "$MOUNT/Applications")" = /Applications ]
ditto "$MOUNT/Moorpath.app" "$CHECK/Moorpath.app"
APP="$CHECK/Moorpath.app"
codesign --verify --deep --strict "$APP"
for binary in Contents/MacOS/FileManager Contents/Helpers/FileManagerAskpass Contents/Helpers/filemanager-helper; do
    lipo "$APP/$binary" -verify_arch arm64
    lipo "$APP/$binary" -verify_arch x86_64
done
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")" = "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)" ]
[ "$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$APP/Contents/Info.plist")" = 14.0 ]
# This invokes only the copied app's own demo renderer, without user profiles or servers.
"$APP/Contents/MacOS/FileManager" --demo --light --snapshot="$ROOT/build/installed-app.png"
[ -s "$ROOT/build/installed-app.png" ]
echo 'Verified: image, checksum, copy-install, signatures, both architectures, and copied app launch.'

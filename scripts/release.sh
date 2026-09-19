#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
if [ "${ALLOW_DIRTY:-0}" != 1 ] && [ -n "$(git status --porcelain)" ]; then
    echo 'Commit the working tree before a release. Use ALLOW_DIRTY=1 only for packaging checks.' >&2; exit 1
fi
if [ -n "${NOTARY_PROFILE:-}" ] && [ "${SIGNING_IDENTITY:--}" = - ]; then
    echo 'NOTARY_PROFILE requires a Developer ID SIGNING_IDENTITY; ad-hoc signing cannot be notarized.' >&2; exit 1
fi
scripts/build.sh release universal
APP="$ROOT/build/FileManager.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
FLAVOR=local-unnotarized
if [ "${SIGNING_IDENTITY:--}" != - ]; then FLAVOR=signed-unnotarized; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
    ditto -c -k --keepParent "$APP" "$ROOT/build/notarization.zip"
    xcrun notarytool submit "$ROOT/build/notarization.zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
    FLAVOR=notarized
fi
STAGE=$(mktemp -d "$ROOT/build/dmg-stage.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/FileManager.app"
ln -s /Applications "$STAGE/Applications"
cp docs/INSTALL.zh-CN.md "$STAGE/安装说明.md"
printf 'FileManager %s\nBuild: %s\nCommit: %s\n' "$VERSION" "$FLAVOR" "$(git rev-parse HEAD)" > "$STAGE/BUILD-INFO.txt"
mkdir -p dist
DMG="$ROOT/dist/FileManager-$VERSION-universal-$FLAVOR.dmg"
hdiutil create -volname "FileManager $VERSION" -srcfolder "$STAGE" -format UDZO -ov "$DMG"
if [ "${SIGNING_IDENTITY:--}" != - ]; then codesign --force --sign "$SIGNING_IDENTITY" --timestamp "$DMG"; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
fi
hdiutil verify "$DMG"
(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "Release artifact: $DMG"

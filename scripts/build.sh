#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export GOCACHE="$ROOT/.cache/go-build"
export GOMODCACHE="$ROOT/.cache/go-mod"
GO="${GO_BINARY:-$ROOT/.tools/go/bin/go}"
if [ ! -x "$GO" ]; then GO="$(command -v go || true)"; fi
if [ -z "$GO" ] || [ ! -x "$GO" ]; then
    echo 'Go 1.25+ is required. Set GO_BINARY or install Go from https://go.dev/dl/.' >&2
    exit 1
fi
MODE="${1:-debug}"
case "$MODE" in debug|release) ;; *) echo 'Usage: build.sh [debug|release] [native|universal]' >&2; exit 1;; esac
ARCH_MODE="${2:-native}"
case "$ARCH_MODE" in
    native) ARCHES=("$(uname -m)");;
    universal) ARCHES=(arm64 x86_64);;
    *) echo 'Architecture must be native or universal' >&2; exit 1;;
esac
APP="$ROOT/build/Moorpath.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
APP_PARTS=(); ASKPASS_PARTS=(); HELPER_PARTS=()
for ARCH in "${ARCHES[@]}"; do
    SWIFT_FLAGS=(--disable-sandbox --cache-path "$ROOT/.cache/swiftpm" --config-path "$ROOT/.cache/swift-config" --security-path "$ROOT/.cache/swift-security" --scratch-path "$ROOT/.build/$ARCH" --triple "$ARCH-apple-macosx14.0")
    swift build "${SWIFT_FLAGS[@]}" -c "$MODE"
    BIN="$(swift build "${SWIFT_FLAGS[@]}" -c "$MODE" --show-bin-path)"
    APP_PARTS+=("$BIN/FileManagerApp"); ASKPASS_PARTS+=("$BIN/FileManagerAskpass")
    GO_ARCH="$ARCH"; if [ "$ARCH" = x86_64 ]; then GO_ARCH=amd64; fi
    HELPER="$ROOT/build/helpers/$ARCH/filemanager-helper"; mkdir -p "$(dirname "$HELPER")"
    (cd helper && CGO_ENABLED=0 GOOS=darwin GOARCH="$GO_ARCH" "$GO" build -trimpath -ldflags='-s -w' -o "$HELPER" .)
    HELPER_PARTS+=("$HELPER")
done
lipo -create "${APP_PARTS[@]}" -output "$APP/Contents/MacOS/FileManager"
lipo -create "${ASKPASS_PARTS[@]}" -output "$APP/Contents/Helpers/FileManagerAskpass"
lipo -create "${HELPER_PARTS[@]}" -output "$APP/Contents/Helpers/filemanager-helper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
if [ -f Resources/AppIcon.icns ]; then cp Resources/AppIcon.icns "$APP/Contents/Resources/"; fi
if [ -d "$APP/Contents/Resources/Licenses" ]; then chmod -R u+w "$APP/Contents/Resources/Licenses"; fi
cp -R Resources/Licenses "$APP/Contents/Resources/"
SIGN_IDENTITY="${SIGNING_IDENTITY:--}"
SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != - ]; then SIGN_FLAGS+=(--options runtime --timestamp); fi
codesign "${SIGN_FLAGS[@]}" "$APP/Contents/Helpers/FileManagerAskpass"
codesign "${SIGN_FLAGS[@]}" "$APP/Contents/Helpers/filemanager-helper"
codesign "${SIGN_FLAGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP ($ARCH_MODE; identity: $SIGN_IDENTITY). Notarization is a separate release step."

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
    echo 'Go is required for development. Set GO_BINARY or install Go from https://go.dev/dl/.' >&2
    exit 1
fi
MODE="${1:-debug}"
SWIFT_FLAGS=(--disable-sandbox --cache-path "$ROOT/.cache/swiftpm" --config-path "$ROOT/.cache/swift-config" --security-path "$ROOT/.cache/swift-security")
swift build "${SWIFT_FLAGS[@]}" -c "$MODE"
BIN="$(swift build "${SWIFT_FLAGS[@]}" -c "$MODE" --show-bin-path)"
APP="$ROOT/build/FileManager.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/FileManagerApp" "$APP/Contents/MacOS/FileManager"
cp "$BIN/FileManagerAskpass" "$APP/Contents/Helpers/FileManagerAskpass"
(cd helper && "$GO" build -trimpath -ldflags='-s -w' -o "$APP/Contents/Helpers/filemanager-helper" .)
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
if [ -d Resources/Licenses ]; then
    if [ -d "$APP/Contents/Resources/Licenses" ]; then chmod -R u+w "$APP/Contents/Resources/Licenses"; fi
    cp -R Resources/Licenses "$APP/Contents/Resources/"
fi
codesign --force --sign - "$APP/Contents/Helpers/FileManagerAskpass"
codesign --force --sign - "$APP/Contents/Helpers/filemanager-helper"
codesign --force --sign - "$APP"
echo "Built $APP (local ad-hoc signing; not notarized)"

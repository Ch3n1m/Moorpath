#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.cache/clang"
export GOCACHE="$PWD/.cache/go-build"
export GOMODCACHE="$PWD/.cache/go-mod"
GO="${GO_BINARY:-$PWD/.tools/go/bin/go}"
if [ ! -x "$GO" ]; then GO="$(command -v go)"; fi
swift test --disable-sandbox --cache-path "$PWD/.cache/swiftpm" --config-path "$PWD/.cache/swift-config" --security-path "$PWD/.cache/swift-security"
(cd helper && "$GO" test -race ./...)

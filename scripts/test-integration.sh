#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export GOCACHE="$PWD/.cache/go-build"
export GOMODCACHE="$PWD/.cache/go-mod"
GO="${GO_BINARY:-$PWD/.tools/go/bin/go}"
if [ ! -x "$GO" ]; then GO="$(command -v go)"; fi
# Only temporary loopback SSH/SFTP fixtures; never requires a real server account.
"$GO" -C helper test -tags=integration -race -v ./...

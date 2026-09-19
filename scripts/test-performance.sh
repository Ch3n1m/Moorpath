#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export GOCACHE="$PWD/.cache/go-build"
export GOMODCACHE="$PWD/.cache/go-mod"
GO="${GO_BINARY:-$PWD/.tools/go/bin/go}"
if [ ! -x "$GO" ]; then GO="$(command -v go)"; fi
cd helper
"$GO" test -tags=performance -run '^TestReleaseScale$' -count=1 -v ./...

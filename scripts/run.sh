#!/usr/bin/env bash
# Build xcbg.app and launch it. Pass --attach to run it in this terminal instead,
# so its own stdout/stderr (crashes, print debugging) show here.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/bundle.sh"

if [[ "${1:-}" == "--attach" ]]; then
    exec "$ROOT/build/xcbg.app/Contents/MacOS/xcbg"
else
    open "$ROOT/build/xcbg.app"
fi

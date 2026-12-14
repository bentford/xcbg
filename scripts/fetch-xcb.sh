#!/usr/bin/env bash
# Download the released universal xcb binary pinned in XCB_VERSION and verify its checksum.
#   fetch-xcb.sh [dest-dir]        default: .build/xcb-release
# Prints the path to the xcb binary. Used by the release workflow; bundle.sh takes it as XCB_BIN.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:-$ROOT/.build/xcb-release}"
VERSION="$(tr -d '[:space:]' < "$ROOT/XCB_VERSION")"
ASSET="xcb-macos-universal.tar.gz"
URL="https://github.com/bentford/xcb/releases/download/v$VERSION"

rm -rf "$DEST" && mkdir -p "$DEST"
curl -fsSL -o "$DEST/$ASSET" "$URL/$ASSET"
curl -fsSL -o "$DEST/$ASSET.sha256" "$URL/$ASSET.sha256"
(cd "$DEST" && shasum -a 256 -c "$ASSET.sha256" >&2)
tar -xzf "$DEST/$ASSET" -C "$DEST"

if ! "$DEST/xcb" --version | grep -qx "xcb $VERSION"; then
    echo "Error: downloaded xcb is not version $VERSION" >&2
    exit 1
fi
echo "$DEST/xcb"

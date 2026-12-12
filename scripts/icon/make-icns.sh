#!/usr/bin/env bash
# Regenerate Resources/AppIcon.icns from scripts/icon/render-icon.swift.
# Run this after changing the drawing; bundle.sh only copies the committed .icns.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

swift "$ROOT/scripts/icon/render-icon.swift" "$WORK/icon-1024.png"

SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"
for pt in 16 32 128 256 512; do
    sips -z "$pt" "$pt" "$WORK/icon-1024.png" --out "$SET/icon_${pt}x${pt}.png" >/dev/null
    px=$((pt * 2))
    sips -z "$px" "$px" "$WORK/icon-1024.png" --out "$SET/icon_${pt}x${pt}@2x.png" >/dev/null
done

mkdir -p "$ROOT/Resources"
iconutil -c icns "$SET" -o "$ROOT/Resources/AppIcon.icns"
cp "$WORK/icon-1024.png" "$ROOT/Resources/AppIcon-1024.png"
echo "Wrote Resources/AppIcon.icns"

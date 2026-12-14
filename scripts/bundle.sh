#!/usr/bin/env bash
# Build xcbg.app: the SwiftUI app plus an xcb binary (built from source, or XCB_BIN).
#
#   scripts/bundle.sh              # debug build of xcbg, release build of xcb
#   CONFIG=release scripts/bundle.sh
#   XCB_SRC=/path/to/xcb scripts/bundle.sh
#   XCB_BIN=/path/to/xcb scripts/bundle.sh       # use a prebuilt xcb instead of building it
#   UNIVERSAL=1 CONFIG=release scripts/bundle.sh # arm64 + x86_64 (what releases ship)
#   BUILD_NUMBER=42 scripts/bundle.sh            # CFBundleVersion (default 1)
#
# Output: build/xcbg.app, with xcb at Contents/Helpers/xcb.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
XCB_SRC="${XCB_SRC:-$HOME/Devel/xcb}"
CONFIG="${CONFIG:-debug}"
APP="$ROOT/build/xcbg.app"
XCBG_VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUILD_NUMBER="${BUILD_NUMBER:-1}"

ARCH_FLAGS=()
ARCH_NOTE=""
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
    ARCH_FLAGS=(--arch arm64 --arch x86_64)
    ARCH_NOTE=", universal"
fi

echo "Building xcbg $XCBG_VERSION ($CONFIG$ARCH_NOTE)..."
swift build -c "$CONFIG" --package-path "$ROOT" --product xcbg ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
XCBG_BIN="$(swift build -c "$CONFIG" --package-path "$ROOT" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/xcbg"

if [[ -n "${XCB_BIN:-}" ]]; then
    # Prebuilt xcb (the release workflow passes the binary from xcb's GitHub Release)
    if [[ ! -x "$XCB_BIN" ]]; then
        echo "Error: XCB_BIN '$XCB_BIN' is not an executable" >&2
        exit 1
    fi
    XCB_VERSION="$("$XCB_BIN" --version | sed 's/^xcb //')"
else
    if [[ ! -f "$XCB_SRC/Package.swift" ]]; then
        echo "Error: xcb source not found at $XCB_SRC (set XCB_SRC or XCB_BIN)" >&2
        exit 1
    fi

    # Build xcb in our own scratch folder so its source tree's .build is left alone
    XCB_SCRATCH="$ROOT/.build/xcb"
    XCB_CONFIG="${XCB_CONFIG:-release}"
    echo "Building xcb ($XCB_CONFIG) from $XCB_SRC..."
    if ! swift build -c "$XCB_CONFIG" --package-path "$XCB_SRC" --scratch-path "$XCB_SCRATCH" --product xcb; then
        if [[ "$XCB_CONFIG" == "release" ]]; then
            # Some toolchains (seen with Xcode 27.2) fail to link xcb's release build
            # (undefined symbol _echo); a debug build of xcb works the same for xcbg.
            echo "Warning: xcb release build failed; using a debug build instead." >&2
            XCB_CONFIG=debug
            swift build -c debug --package-path "$XCB_SRC" --scratch-path "$XCB_SCRATCH" --product xcb
        else
            exit 1
        fi
    fi
    XCB_BIN="$(swift build -c "$XCB_CONFIG" --package-path "$XCB_SRC" --scratch-path "$XCB_SCRATCH" --show-bin-path)/xcb"
    XCB_VERSION="$(cat "$XCB_SRC/VERSION" 2>/dev/null || echo unknown)"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$XCBG_BIN" "$APP/Contents/MacOS/xcbg"
cp "$XCB_BIN" "$APP/Contents/Helpers/xcb"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>xcbg</string>
    <key>CFBundleIdentifier</key><string>com.xcbg.app</string>
    <key>CFBundleName</key><string>xcbg</string>
    <key>CFBundleDisplayName</key><string>xcbg</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$XCBG_VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>XCBBundledVersion</key><string>$XCB_VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Ad-hoc sign, helper first, so Gatekeeper and the OS treat it as one app
codesign --force --sign - "$APP/Contents/Helpers/xcb"
codesign --force --sign - "$APP"

# Launch Services caches each app's icon by path, so a rebuild at the same path keeps
# showing the old one. Touch the bundle and re-register it so the Dock and Finder notice.
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"

echo "Built $APP (xcbg $XCBG_VERSION, xcb $XCB_VERSION)"

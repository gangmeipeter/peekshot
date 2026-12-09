#!/bin/bash
# Builds Peekshot.app into ./build. Pass "run" to launch it afterwards.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Peekshot.app"

swift build -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Peekshot "$APP/Contents/MacOS/Peekshot"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# A stable signing identity keeps the Screen Recording permission across rebuilds.
# Falls back to ad-hoc signing when no development certificate is installed.
IDENTITY="${PEEKSHOT_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
fi
if [ -z "$IDENTITY" ]; then
    IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" "$APP"

echo "Built $APP"

if [ "${1:-}" = "run" ]; then
    pkill -x Peekshot 2>/dev/null || true
    open "$APP"
fi

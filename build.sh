#!/bin/bash
# Builds Peekshot.app into ./build.
#   ./build.sh           build only
#   ./build.sh run       build and open it from ./build
#   ./build.sh install   build, copy to /Applications, open it, and start it at login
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

if [ "${1:-}" = "install" ]; then
    pkill -x Peekshot 2>/dev/null || true
    sleep 1
    rm -rf /Applications/Peekshot.app
    cp -R "$APP" /Applications/Peekshot.app
    open /Applications/Peekshot.app --args --launch-at-login on
    echo "Installed /Applications/Peekshot.app and set it to open at login"
fi

if [ "${1:-}" = "run" ]; then
    pkill -x Peekshot 2>/dev/null || true
    open "$APP"
fi

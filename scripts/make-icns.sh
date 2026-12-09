#!/bin/bash
# Builds Resources/AppIcon.icns. Pass the icon variant (a, b or c); default is 2.
set -euo pipefail
cd "$(dirname "$0")/.."

VARIANT="${1:-2}"
WORK="$(mktemp -d)"
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET" Resources

swift scripts/make-icon.swift "$VARIANT" "$WORK/icon.png"

for SIZE in 16 32 128 256 512; do
    DOUBLE=$((SIZE * 2))
    sips -z "$SIZE" "$SIZE" "$WORK/icon.png" --out "$SET/icon_${SIZE}x${SIZE}.png" >/dev/null
    sips -z "$DOUBLE" "$DOUBLE" "$WORK/icon.png" --out "$SET/icon_${SIZE}x${SIZE}@2x.png" >/dev/null
done

iconutil -c icns "$SET" -o Resources/AppIcon.icns
cp "$WORK/icon.png" Resources/AppIcon.png
rm -rf "$WORK"
echo "Wrote Resources/AppIcon.icns"

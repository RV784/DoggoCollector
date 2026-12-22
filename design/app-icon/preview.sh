#!/bin/bash
# Usage: preview.sh <icon> <output-dir>. Renders every iOS appearance with Icon Composer's own renderer.
T="${ICTOOL:-$HOME/Downloads/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool}"
cd "$(dirname "$0")" && mkdir -p "$2"
for r in Default Dark ClearLight ClearDark TintedLight TintedDark; do
  "$T" "$1" --export-image --output-file "$2/$r.png" --platform iOS --rendition $r --width 512 --height 512 --scale 1 --tint-color 0.1 --tint-strength 0.7 >/dev/null || echo "failed: $r"
done

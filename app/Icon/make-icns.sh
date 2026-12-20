#!/bin/bash
# Makes Resources/AppIcon.icns from a 1024 x 1024 PNG of the finished icon (tile and transparent margin included).
#   Icon/make-icns.sh Icon/AppIcon-1024.png
set -euo pipefail
src=${1:?usage: make-icns.sh <1024px png>}
here=$(cd "$(dirname "$0")/.." && pwd)
set_dir=$(mktemp -d)/AppIcon.iconset
mkdir -p "$set_dir"
for s in 16 32 128 256 512; do
  sips -z $s $s "$src" --out "$set_dir/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$src" --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set_dir" -o "$here/Resources/AppIcon.icns"
echo "wrote $here/Resources/AppIcon.icns"

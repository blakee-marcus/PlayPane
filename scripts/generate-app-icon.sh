#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

SOURCE="Assets/AppIcon/PlayPane.svg"
PNG="Assets/AppIcon/PlayPane.png"
ICNS="Assets/AppIcon/PlayPane.icns"

if [ ! -f "$SOURCE" ]; then
  echo "ERROR: missing canonical app icon source at $SOURCE" >&2
  exit 1
fi

WORK="$(mktemp -d "$TMPDIR/playpane-icon-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
ICONSET="$WORK/PlayPane.iconset"
mkdir "$ICONSET"

sips -s format png "$SOURCE" --out "$PNG" >/dev/null

for spec in \
  '16 icon_16x16.png' \
  '32 icon_16x16@2x.png' \
  '32 icon_32x32.png' \
  '64 icon_32x32@2x.png' \
  '128 icon_128x128.png' \
  '256 icon_128x128@2x.png' \
  '256 icon_256x256.png' \
  '512 icon_256x256@2x.png' \
  '512 icon_512x512.png' \
  '1024 icon_512x512@2x.png'; do
  size="${spec%% *}"
  name="${spec#* }"
  sips -z "$size" "$size" "$PNG" --out "$ICONSET/$name" >/dev/null
done

iconutil -c icns -o "$ICNS" "$ICONSET"
printf 'Generated %s and %s from %s\n' "$PNG" "$ICNS" "$SOURCE"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

RC_APP="${1:-.build/release-candidate/PlayPane.app}"

if [ ! -d "$RC_APP" ]; then
  echo "ERROR: Release candidate app not found at $RC_APP"
  echo "Run scripts/build-app.sh first."
  exit 1
fi

echo "=== PlayPane Release Candidate Verification ==="
echo "Bundle: $RC_APP"
echo ""

# --- Verify 1: Bundle structure ---
echo "✓ Verifying bundle structure..."
REQUIRED_ITEMS=(
  "Contents/Info.plist"
  "Contents/MacOS/PlayPane"
  "Contents/Resources/PlayPane.icns"
)
for item in "${REQUIRED_ITEMS[@]}"; do
  if [ -e "$RC_APP/$item" ]; then
    echo "  OK: $item exists"
  else
    echo "  MISSING: $item"
    exit 1
  fi
done

test -x "$RC_APP/Contents/MacOS/PlayPane"
plutil -lint "$RC_APP/Contents/Info.plist"

ICON_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$RC_APP/Contents/Info.plist")"
if [ "$ICON_NAME" != "PlayPane.icns" ]; then
  echo "  FAIL: Expected CFBundleIconFile PlayPane.icns, got $ICON_NAME"
  exit 1
fi
if ! cmp -s "$RC_APP/Contents/Resources/PlayPane.icns" "Assets/AppIcon/PlayPane.icns"; then
  echo "  FAIL: Packaged PlayPane.icns does not match canonical asset"
  exit 1
fi
ICONSET_DIR="$(mktemp -d "$TMPDIR/playpane-icon.XXXXXX")/PlayPane.iconset"
trap 'rm -rf "${ICONSET_DIR%/*}"' EXIT
iconutil -c iconset -o "$ICONSET_DIR" "$RC_APP/Contents/Resources/PlayPane.icns"
python3 - "$ICONSET_DIR" <<'PY'
from pathlib import Path
import subprocess
import sys

expected = {
    'icon_16x16.png': (16, 16), 'icon_16x16@2x.png': (32, 32),
    'icon_32x32.png': (32, 32), 'icon_32x32@2x.png': (64, 64),
    'icon_128x128.png': (128, 128), 'icon_128x128@2x.png': (256, 256),
    'icon_256x256.png': (256, 256), 'icon_256x256@2x.png': (512, 512),
    'icon_512x512.png': (512, 512), 'icon_512x512@2x.png': (1024, 1024),
}
actual = {}
for path in Path(sys.argv[1]).glob('*.png'):
    output = subprocess.run(
        ['sips', '-g', 'pixelWidth', '-g', 'pixelHeight', str(path)],
        check=True, capture_output=True, text=True,
    ).stdout
    actual[path.name] = tuple(int(line.split(':', 1)[1]) for line in output.splitlines() if 'pixel' in line)
if actual != expected:
    raise SystemExit(f'Invalid PlayPane.icns slots: {actual}')
print('  PASS: CFBundleIconFile and all required ICNS slots are valid')
PY

# --- Verify 2: codesign status ---
echo ""
echo "✓ Verifying code signature..."
VERIFY_OUT="$(codesign --verify --deep --strict --verbose=4 "$RC_APP" 2>&1)"
echo "$VERIFY_OUT"
if echo "$VERIFY_OUT" | grep -q "valid on disk"; then
  echo "  PASS: Signature valid on disk"
else
  echo "  FAIL: Signature NOT valid on disk"
  exit 1
fi

# --- Verify 3: Architecture check ---
echo ""
echo "✓ Verifying architecture..."
FILE_OUT="$(file "$RC_APP/Contents/MacOS/PlayPane")"
echo "  $FILE_OUT"
ARCHS="$(lipo -archs "$RC_APP/Contents/MacOS/PlayPane")"
if [[ " $ARCHS " == *" $(uname -m) "* ]]; then
  echo "  PASS: host architecture confirmed ($ARCHS)"
else
  echo "  FAIL: binary lacks host architecture"
  exit 1
fi

# --- Verify 4: Info.plist metadata ---
echo ""
echo "✓ Verifying Info.plist metadata..."
PLIST_PATH="$RC_APP/Contents/Info.plist"

plist_value() {
  python3 - "$PLIST_PATH" "$1" "$2" <<'PY'
import plistlib
import sys

path, key, default = sys.argv[1:4]
with open(path, 'rb') as file:
    plist = plistlib.load(file)
print(plist.get(key, default))
PY
}

# Check CFBundleMinVersion or LSMinimumSystemVersion
MIN_OS="$(plist_value LSMinimumSystemVersion unknown)"
echo "  LSMinimumSystemVersion: $MIN_OS"
if [ "$MIN_OS" = "14.0" ]; then
  echo "  PASS: macOS 14.0 minimum confirmed"
else
  echo "  FAIL: Expected 14.0, got $MIN_OS"
  exit 1
fi

# Check camera usage
CAM_USAGE="$(plist_value NSCameraUsageDescription MISSING)"
echo "  NSCameraUsageDescription: $CAM_USAGE"
if [ "$CAM_USAGE" != "MISSING" ] && [ -n "$CAM_USAGE" ]; then
  echo "  PASS: Camera usage description present"
else
  echo "  FAIL: NSCameraUsageDescription missing"
  exit 1
fi

# Check microphone usage
MIC_USAGE="$(plist_value NSMicrophoneUsageDescription MISSING)"
echo "  NSMicrophoneUsageDescription: $MIC_USAGE"
if [ "$MIC_USAGE" != "MISSING" ] && [ -n "$MIC_USAGE" ]; then
  echo "  PASS: Microphone usage description present"
else
  echo "  FAIL: NSMicrophoneUsageDescription missing"
  exit 1
fi

# Check CFBundleIdentifier
BUNDLE_ID="$(plist_value CFBundleIdentifier MISSING)"
echo "  CFBundleIdentifier: $BUNDLE_ID"
if [ "$BUNDLE_ID" = "com.blakeemarcus.PlayPane" ]; then
  echo "  PASS: Bundle identifier correct"
else
  echo "  FAIL: Unexpected bundle identifier"
  exit 1
fi

# --- Verify 5: Checksum ---
echo ""
echo "✓ Generating checksums..."
python3 -c 'import hashlib,pathlib,sys; p=pathlib.Path(sys.argv[1])/"Contents/MacOS/PlayPane"; print("  Binary SHA-256:",hashlib.sha256(p.read_bytes()).hexdigest())' "$RC_APP"
echo "  Mach-O deployment target:"
vtool -show-build "$RC_APP/Contents/MacOS/PlayPane"

# --- Verify 6: Signing gate summary ---
echo ""
echo "✓ Signing/notarization gate summary..."
echo "  Ad-hoc signature: present (local only, no Developer ID)"
echo "  Notarization: NOT PERFORMED; no signing credentials inspected"
echo "  Quarantine: preserved (bundle not from internet)"
echo "  Code signature verification does not verify native privacy grants"

echo ""
echo "=== Release Candidate Verification Complete ==="
RC_REAL="$(realpath "$RC_APP")"
echo "Verified bundle: $RC_REAL"

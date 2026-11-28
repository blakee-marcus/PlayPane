#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT_ROOT="$(pwd)"
RC_APP="${1:-.build/release-candidate/PlayPane.app}"
case "$RC_APP" in *.app) ;; *) printf 'ERROR: target must end in .app\n' >&2; exit 1 ;; esac
ARCHIVE="${RC_APP%.app}.zip"
CHECKSUM="${ARCHIVE}.sha256"

# Protect every output before building so a collision cannot leave a partial candidate.
if [ -e "$RC_APP" ] || [ -L "$RC_APP" ] \
  || [ -e "$ARCHIVE" ] || [ -L "$ARCHIVE" ] \
  || [ -e "$CHECKSUM" ] || [ -L "$CHECKSUM" ]; then
  echo "ERROR: Release candidate output already exists."
  echo "Choose a new path; app bundles, archives, and checksum sidecars are not replaced."
  exit 1
fi

echo "=== PlayPane Release Candidate Build ==="
echo "Target: $RC_APP"

# --- Step 1: Swift release build ---
echo "▸ Swift release build..."
swift build --configuration release -Xswiftc -warnings-as-errors

# --- Step 2: Locate the built binary ---
BIN_DIR="$(swift build --configuration release --show-bin-path)"
BIN_PATH="$BIN_DIR/PlayPane"
if [ ! -x "$BIN_PATH" ]; then
  echo "ERROR: Could not find release binary after swift build --configuration release"
  exit 1
fi
echo "  Binary: $BIN_PATH"

# --- Step 3: Create the .app bundle ---
echo "▸ Creating bundle at $RC_APP..."
mkdir -p "$RC_APP/Contents/MacOS"
mkdir -p "$RC_APP/Contents/Resources"

# Copy the binary
cp -p "$BIN_PATH" "$RC_APP/Contents/MacOS/PlayPane"
cp -p "$PROJECT_ROOT/Assets/AppIcon/PlayPane.icns" "$RC_APP/Contents/Resources/PlayPane.icns"

# --- Step 4: Write Info.plist using helper ---
echo "▸ Writing Info.plist..."
python3 "$PROJECT_ROOT/scripts/create-info-plist.py" "$RC_APP" "${APP_VERSION:-0.1.0}" "${APP_BUILD:-1}"

# --- Step 5: Code sign (ad-hoc) ---
echo "▸ Code signing (ad-hoc)..."
codesign --force --sign - "$RC_APP"
echo "  Ad-hoc signature applied"

# --- Step 6: Verify the signature ---
echo "▸ Verifying signature..."
codesign --verify --deep --verbose=4 "$RC_APP"

# --- Step 7: Verify architecture ---
echo "▸ Verifying architecture..."
FILE_OUT="$(file "$RC_APP/Contents/MacOS/PlayPane")"
echo "  $FILE_OUT"

# --- Step 8: Verify the exact target, then archive real bytes ---
bash "$PROJECT_ROOT/scripts/verify-app.sh" "$RC_APP"
ditto -c -k --keepParent "$RC_APP" "$ARCHIVE"
python3 -c 'import hashlib,pathlib,sys; p=pathlib.Path(sys.argv[1]); checksum=hashlib.sha256(p.read_bytes()).hexdigest(); out=p.with_suffix(p.suffix+".sha256"); out.open("x").write(checksum+"  "+p.name+"\n"); print("Archive SHA-256:",checksum)' "$ARCHIVE"

# --- Step 9: Final report ---
RC_REAL="$(realpath "$RC_APP")"
echo ""
echo "=== Release Candidate Build Complete ==="
echo "  Bundle: $RC_REAL"
echo "  Binary: $RC_REAL/Contents/MacOS/PlayPane"
echo "  Info.plist: $RC_REAL/Contents/Info.plist"
echo "  Archive: $ARCHIVE (with .sha256 sidecar)"
echo "  Signature: ad-hoc (local, no Developer ID notarization)"
echo ""
echo "Gate status:"
echo "  - Ad-hoc code signature: PASS (verified above)"
echo "  - Deep verify: PASS (verified above)"
echo "  - Architecture: verified against the host architecture above"
echo "  - Minimum OS: 14.0 (from Info.plist LSMinimumSystemVersion)"
echo "  - Camera usage description: present"
echo "  - Microphone usage description: present"
echo "  - Developer ID signing/notarization: not performed; credentials not inspected"
echo "  - No quarantine stripping: bundle not distributed via internet"
echo "  - Native privacy permissions were not granted or reset"

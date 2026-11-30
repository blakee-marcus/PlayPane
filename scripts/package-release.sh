#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${APP_VERSION:-0.1.0}"
BUILD="${APP_BUILD:-1}"
OUTPUT="${1:-dist/PlayPane-v${VERSION}}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || [[ ! "$BUILD" =~ ^[0-9]+$ ]]; then
  echo "ERROR: APP_VERSION must be X.Y.Z and APP_BUILD must be an integer" >&2
  exit 1
fi
if [ "$(basename "$OUTPUT")" != "PlayPane-v${VERSION}" ]; then
  echo "ERROR: output directory must be named PlayPane-v${VERSION}" >&2
  exit 1
fi
if [ -e "$OUTPUT" ] || [ -L "$OUTPUT" ]; then
  echo "ERROR: release output already exists at $OUTPUT" >&2
  exit 1
fi

OUTPUT_PARENT="$(dirname "$OUTPUT")"
mkdir -p "$OUTPUT_PARENT"
OUTPUT_PARENT="$(cd "$OUTPUT_PARENT" && pwd)"
OUTPUT="$OUTPUT_PARENT/PlayPane-v${VERSION}"
mkdir "$OUTPUT"

APP="$OUTPUT/PlayPane-v${VERSION}.app"
NOTES_SOURCE="docs/RELEASE_NOTES_v${VERSION}.md"
NOTES="$OUTPUT/PlayPane-v${VERSION}-RELEASE_NOTES.md"
if [ ! -f "$NOTES_SOURCE" ]; then
  echo "ERROR: missing release notes at $NOTES_SOURCE" >&2
  rmdir "$OUTPUT"
  exit 1
fi

APP_VERSION="$VERSION" APP_BUILD="$BUILD" bash scripts/build-app.sh "$APP"
cp "$NOTES_SOURCE" "$NOTES"

python3 - "$OUTPUT" "$VERSION" "$BUILD" <<'PY'
import hashlib
import json
import plistlib
from pathlib import Path
import subprocess
import sys

output = Path(sys.argv[1])
version, build = sys.argv[2:4]
app = output / f"PlayPane-v{version}.app"
archive = output / f"PlayPane-v{version}.zip"
sidecar = output / f"PlayPane-v{version}.zip.sha256"
notes = output / f"PlayPane-v{version}-RELEASE_NOTES.md"
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
architecture = subprocess.check_output(
    ["lipo", "-archs", str(app / "Contents/MacOS/PlayPane")], text=True
).split()
manifest = {
    "product": "PlayPane",
    "version": version,
    "build": build,
    "commit": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
    "bundle_identifier": info["CFBundleIdentifier"],
    "minimum_macos": info["LSMinimumSystemVersion"],
    "architectures": architecture,
    "signing": "ad-hoc",
    "notarized": False,
    "artifacts": {
        "app": app.name,
        "archive": archive.name,
        "checksum": sidecar.name,
        "release_notes": notes.name,
    },
    "sha256": {
        "archive": hashlib.sha256(archive.read_bytes()).hexdigest(),
        "executable": hashlib.sha256((app / "Contents/MacOS/PlayPane").read_bytes()).hexdigest(),
    },
}
(output / "release-manifest.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
PY

python3 scripts/verify-release.py "$OUTPUT"
printf 'Release package ready at %s\n' "$OUTPUT"

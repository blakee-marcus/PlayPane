#!/usr/bin/env python3
"""Verify one exact local PlayPane release directory without modifying it."""

from __future__ import annotations

import hashlib
import json
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile


def fail(message: str) -> None:
    raise SystemExit(f"ERROR: {message}")


if len(sys.argv) != 2:
    fail("usage: verify-release.py <PlayPane-vX.Y.Z-directory>")

output = Path(sys.argv[1]).resolve()
manifest_path = output / "release-manifest.json"
if not output.is_dir() or not manifest_path.is_file():
    fail("release directory or release-manifest.json is missing")

manifest = json.loads(manifest_path.read_text())
version = manifest.get("version")
if output.name != f"PlayPane-v{version}":
    fail("directory name does not match manifest version")

artifact_names = manifest.get("artifacts", {})
expected_names = {
    f"PlayPane-v{version}.app",
    f"PlayPane-v{version}.zip",
    f"PlayPane-v{version}.zip.sha256",
    f"PlayPane-v{version}-RELEASE_NOTES.md",
    "release-manifest.json",
}
if {path.name for path in output.iterdir()} != expected_names:
    fail("release directory contains missing or unexpected top-level entries")
if set(artifact_names.values()) != expected_names - {"release-manifest.json"}:
    fail("manifest artifact names do not match the release layout")

app = output / artifact_names["app"]
archive = output / artifact_names["archive"]
sidecar = output / artifact_names["checksum"]
notes = output / artifact_names["release_notes"]
executable = app / "Contents/MacOS/PlayPane"
plist_path = app / "Contents/Info.plist"
if not executable.is_file() or not plist_path.is_file() or not notes.is_file():
    fail("bundle executable, metadata, or release notes are missing")

info = plistlib.loads(plist_path.read_bytes())
required_metadata = {
    "CFBundleIdentifier": "com.blakeemarcus.PlayPane",
    "CFBundleShortVersionString": version,
    "CFBundleVersion": str(manifest.get("build")),
    "LSMinimumSystemVersion": "14.0",
}
for key, expected in required_metadata.items():
    if info.get(key) != expected:
        fail(f"unexpected {key}: {info.get(key)!r}")
for key in ("NSCameraUsageDescription", "NSMicrophoneUsageDescription"):
    if not info.get(key):
        fail(f"missing {key}")

subprocess.run(
    ["codesign", "--verify", "--deep", "--strict", "--verbose=4", str(app)],
    check=True,
)
signature = subprocess.run(
    ["codesign", "-dv", "--verbose=4", str(app)],
    check=True,
    text=True,
    capture_output=True,
).stderr
if "Signature=adhoc" not in signature or "TeamIdentifier=not set" not in signature:
    fail("candidate is not explicitly identified as ad-hoc signed")

architectures = subprocess.check_output(["lipo", "-archs", str(executable)], text=True).split()
if architectures != manifest.get("architectures"):
    fail("manifest architectures do not match the executable")

archive_hash = hashlib.sha256(archive.read_bytes()).hexdigest()
sidecar_parts = sidecar.read_text().strip().split()
if sidecar_parts != [archive_hash, archive.name]:
    fail("checksum sidecar does not match independently recomputed archive SHA-256")
if manifest.get("sha256", {}).get("archive") != archive_hash:
    fail("manifest archive SHA-256 does not match")
executable_hash = hashlib.sha256(executable.read_bytes()).hexdigest()
if manifest.get("sha256", {}).get("executable") != executable_hash:
    fail("manifest executable SHA-256 does not match")

with zipfile.ZipFile(archive) as zipped:
    bad = zipped.testzip()
    if bad:
        fail(f"ZIP CRC failed at {bad}")
    top_level = {name.split("/", 1)[0] for name in zipped.namelist() if name}
    if top_level != {app.name}:
        fail("archive does not contain exactly the versioned app at top level")
    with tempfile.TemporaryDirectory(prefix="playpane-release-") as directory:
        zipped.extractall(directory)
        archived_executable = Path(directory) / app.name / "Contents/MacOS/PlayPane"
        if hashlib.sha256(archived_executable.read_bytes()).hexdigest() != executable_hash:
            fail("archived executable differs from verified app executable")

if manifest.get("signing") != "ad-hoc" or manifest.get("notarized") is not False:
    fail("manifest must state ad-hoc signing and no notarization")
current_commit = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
if manifest.get("commit") != current_commit:
    fail("manifest commit does not match the checked-out candidate")

print(f"PASS: verified PlayPane v{version} build {manifest['build']} at {current_commit}")
print(f"PASS: architectures: {', '.join(architectures)}; minimum macOS: {info['LSMinimumSystemVersion']}")
print("PASS: ad-hoc signature valid; Developer ID and notarization absent")
print(f"PASS: archive SHA-256: {archive_hash}")
print(f"PASS: executable SHA-256: {executable_hash}")
print("PASS: ZIP CRC, versioned layout, and archived executable bytes verified")

#!/usr/bin/env python3
import plistlib
from pathlib import Path
import sys
import re

rc_app = sys.argv[1]
version = sys.argv[2] if len(sys.argv) > 2 else "0.1.0"
build = sys.argv[3] if len(sys.argv) > 3 else "1"
if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"\d+", build):
    raise SystemExit("Invalid APP_VERSION (expected X.Y.Z) or APP_BUILD (expected integer)")

info = {
    "CFBundleExecutable": "PlayPane",
    "CFBundleIdentifier": "com.blakeemarcus.PlayPane",
    "CFBundleName": "PlayPane",
    "CFBundleDisplayName": "PlayPane",
    "CFBundleIconFile": "PlayPane.icns",
    "CFBundlePackageType": "APPL",
    "CFBundleVersion": build,
    "CFBundleShortVersionString": version,
    "LSMinimumSystemVersion": "14.0",
    "CFBundleAllowMixedLocalizations": True,
    "NSHighResolutionCapable": True,
    "NSCameraUsageDescription": "PlayPane uses your selected HDMI capture device to show console video on your Mac.",
    "NSMicrophoneUsageDescription": "PlayPane uses the selected USB capture card audio input to play console sound through your Mac output. It does not record or use the built-in microphone."
}

Path(rc_app + "/Contents/Info.plist").write_bytes(plistlib.dumps(info))
print("Info.plist written with " + str(len(info)) + " entries")

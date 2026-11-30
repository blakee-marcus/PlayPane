"""Fast contract checks for the versioned release wrapper and verifier."""

from pathlib import Path
import json
import os
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

with tempfile.TemporaryDirectory(prefix="playpane-release-contract-", dir=os.environ["TMPDIR"]) as directory:
    root = Path(directory)

    existing = root / "PlayPane-v0.1.0"
    existing.mkdir()
    sentinel = existing / "sentinel"
    sentinel.write_text("preserve")
    result = subprocess.run(
        ["bash", "scripts/package-release.sh", str(existing)],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )
    assert result.returncode != 0 and sentinel.read_text() == "preserve"
    assert "Swift release build" not in result.stdout
    print("PASS: release wrapper refuses an existing output before compilation")

    wrong_name = root / "candidate"
    result = subprocess.run(
        ["bash", "scripts/package-release.sh", str(wrong_name)],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )
    assert result.returncode != 0 and not wrong_name.exists()
    assert "Swift release build" not in result.stdout
    print("PASS: release wrapper requires the versioned directory name")

    incomplete = root / "PlayPane-v9.9.9"
    incomplete.mkdir()
    (incomplete / "release-manifest.json").write_text(json.dumps({"version": "9.9.9"}))
    result = subprocess.run(
        ["python3", "scripts/verify-release.py", str(incomplete)],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )
    assert result.returncode != 0
    print("PASS: release verifier rejects an incomplete candidate")

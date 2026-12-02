"""Standalone packaging contract checks; no signing accounts or app launches."""
from pathlib import Path
import hashlib
import subprocess
import os
import plistlib
import shutil
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ICON_SVG = ROOT / 'Assets/AppIcon/PlayPane.svg'
ICON_PNG = ROOT / 'Assets/AppIcon/PlayPane.png'
ICON_ICNS = ROOT / 'Assets/AppIcon/PlayPane.icns'
EXPECTED_HASHES = {
    ICON_SVG: '86e248d6240395b03bbd7d473eab5cc3c336210c608bb30e5b0d4d75d41f5f2e',
    ICON_PNG: '23b8a2bae24e78ec8ec777982801ef57ae67482145f7884559bbf1426277a2d4',
    ICON_ICNS: '9e5cd44c2d00ef43337c070ec29b83e51a1286af91177c82c9a5e97ac37dfdca',
}
EXPECTED_ICONSET = {
    'icon_16x16.png': (16, 16),
    'icon_16x16@2x.png': (32, 32),
    'icon_32x32.png': (32, 32),
    'icon_32x32@2x.png': (64, 64),
    'icon_128x128.png': (128, 128),
    'icon_128x128@2x.png': (256, 256),
    'icon_256x256.png': (256, 256),
    'icon_256x256@2x.png': (512, 512),
    'icon_512x512.png': (512, 512),
    'icon_512x512@2x.png': (1024, 1024),
}


def image_size(path):
    result = subprocess.run(
        ['sips', '-g', 'pixelWidth', '-g', 'pixelHeight', str(path)],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    values = [int(line.split(':', 1)[1]) for line in result.splitlines() if 'pixel' in line]
    return tuple(values)


assert ICON_SVG.is_file(), 'Canonical editable SVG app icon source is required'
assert ICON_PNG.is_file(), 'Canonical 1024px app icon source is required'
assert ICON_ICNS.is_file(), 'Packaged PlayPane.icns is required'
for path, expected_hash in EXPECTED_HASHES.items():
    actual_hash = hashlib.sha256(path.read_bytes()).hexdigest()
    label = 'approved source' if path == ICON_SVG else 'expected generated icon'
    assert actual_hash == expected_hash, f'{path.name} does not match {label} bytes'
assert image_size(ICON_PNG) == (1024, 1024), 'Canonical app icon must be exactly 1024x1024'
alpha = subprocess.run(
    ['sips', '-g', 'hasAlpha', str(ICON_PNG)],
    check=True, capture_output=True, text=True,
).stdout
assert 'hasAlpha: yes' in alpha, 'Canonical app icon must preserve SVG transparency'
with tempfile.TemporaryDirectory(prefix='playpane-icon-', dir=os.environ['TMPDIR']) as icon_directory:
    root = Path(icon_directory)
    rendered = root / 'PlayPane.png'
    subprocess.run(
        ['sips', '-s', 'format', 'png', str(ICON_SVG), '--out', str(rendered)],
        check=True, capture_output=True, text=True,
    )
    assert rendered.read_bytes() == ICON_PNG.read_bytes(), 'Canonical PNG must be the exact SVG export'

    iconset = root / 'PlayPane.iconset'
    subprocess.run(['iconutil', '-c', 'iconset', '-o', str(iconset), str(ICON_ICNS)], check=True)
    actual = {path.name: image_size(path) for path in iconset.glob('*.png')}
    assert actual == EXPECTED_ICONSET, f'Unexpected ICNS slots: {actual}'
    assert (iconset / 'icon_512x512@2x.png').read_bytes() == ICON_PNG.read_bytes(), (
        'ICNS 1024px native slot must contain the canonical PNG'
    )
print('PASS: approved SVG, exact 1024px export, alpha, and all native ICNS slots match')

project = (ROOT / 'PlayPane.xcodeproj/project.pbxproj').read_text()
assert project.count('INFOPLIST_KEY_CFBundleIconFile = PlayPane.icns;') == 2
assert 'Assets/AppIcon/PlayPane.icns' in project
print('PASS: Xcode target has one explicit icon setting per configuration and one copied ICNS resource')

with tempfile.TemporaryDirectory(prefix='playpane-packaging-', dir=os.environ['TMPDIR']) as directory:
    root = Path(directory)
    sidecar_app = root / 'SidecarOnly.app'
    sidecar_archive = sidecar_app.with_suffix('.zip')
    sidecar = sidecar_archive.with_suffix('.zip.sha256')
    sidecar.write_text('preserve-sidecar')
    r = subprocess.run(['bash', 'scripts/build-app.sh', str(sidecar_app)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0, 'Pre-existing checksum sidecar must refuse the build'
    assert sidecar.read_text() == 'preserve-sidecar', 'Existing checksum sidecar must remain untouched'
    assert not sidecar_app.exists() and not sidecar_archive.exists(), 'Refusal must not create an app or ZIP'
    assert 'Swift release build' not in r.stdout, 'Sidecar collision must be rejected before compilation'
    print('PASS: packaging refuses a checksum-sidecar collision before creating output')

    existing = root / 'Existing.app'
    existing.mkdir()
    sentinel = existing / 'sentinel'
    sentinel.write_text('preserve')
    r = subprocess.run(['bash', 'scripts/build-app.sh', str(existing)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0 and sentinel.read_text() == 'preserve', 'Existing .app must never be overwritten'
    print('PASS: packaging refuses an existing app bundle without altering it')
    r = subprocess.run(['bash', 'scripts/verify-app.sh', str(root/'missing.app')], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0, 'Verifier must inspect its exact requested target, not a default app'
    print('PASS: verifier rejects a nonexistent explicit target')
    (existing/'Contents').mkdir()
    subprocess.run(['python3', 'scripts/create-info-plist.py', str(existing), '0.1.0', '4'], cwd=ROOT, check=True, capture_output=True)
    info = plistlib.loads((existing/'Contents/Info.plist').read_bytes())
    assert info['CFBundleVersion'] == '4' and info['NSHighResolutionCapable'] is True
    assert info['CFBundleIconFile'] == 'PlayPane.icns'
    assert info['NSCameraUsageDescription'] and info['NSMicrophoneUsageDescription']
    print('PASS: generated native metadata preserves version, icon, and privacy purposes')

    quoted_app = root / "Reviewer's Candidate.app"
    (quoted_app/'Contents/MacOS').mkdir(parents=True)
    (quoted_app/'Contents/Resources').mkdir()
    executable = quoted_app/'Contents/MacOS/PlayPane'
    subprocess.run(
        ['clang', '-arch', os.uname().machine, '-x', 'c', '-', '-o', str(executable)],
        input='int main(void) { return 0; }\n', text=True, check=True, capture_output=True,
    )
    shutil.copyfile(ICON_ICNS, quoted_app/'Contents/Resources/PlayPane.icns')
    (quoted_app/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    subprocess.run(['codesign', '--force', '--sign', '-', str(quoted_app)], check=True, capture_output=True)
    r = subprocess.run(['bash', 'scripts/verify-app.sh', str(quoted_app)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode == 0, f"Verifier failed for apostrophe path:\n{r.stdout}\n{r.stderr}"
    assert 'LSMinimumSystemVersion: 14.0' in r.stdout and 'CFBundleIdentifier: com.blakeemarcus.PlayPane' in r.stdout
    print('PASS: verifier safely reads metadata from an explicit apostrophe path')

    verify_root = root / 'verify'
    (verify_root/'Contents/MacOS').mkdir(parents=True)
    (verify_root/'Contents/Resources').mkdir()
    executable = verify_root/'Contents/MacOS/PlayPane'
    executable.write_text('#!/bin/sh\nexit 0\n')
    executable.chmod(0o755)
    (verify_root/'Contents/Info.plist').write_bytes(plistlib.dumps(info))

    r = subprocess.run(['bash', 'scripts/verify-app.sh', str(verify_root)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0 and 'MISSING: Contents/Resources/PlayPane.icns' in r.stdout

    (verify_root/'Contents/Resources/PlayPane.icns').write_bytes(b'not an icon')
    wrong_info = dict(info, CFBundleIconFile='Wrong.icns')
    (verify_root/'Contents/Info.plist').write_bytes(plistlib.dumps(wrong_info))
    r = subprocess.run(['bash', 'scripts/verify-app.sh', str(verify_root)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0 and 'Expected CFBundleIconFile PlayPane.icns' in r.stdout

    (verify_root/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
    r = subprocess.run(['bash', 'scripts/verify-app.sh', str(verify_root)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0 and 'PlayPane.icns does not match canonical asset' in r.stdout

    generic_icon = Path('/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns')
    assert generic_icon.is_file()
    (verify_root/'Contents/Resources/PlayPane.icns').write_bytes(generic_icon.read_bytes())
    r = subprocess.run(['bash', 'scripts/verify-app.sh', str(verify_root)], cwd=ROOT, capture_output=True, text=True)
    assert r.returncode != 0 and 'PlayPane.icns does not match canonical asset' in r.stdout
    print('PASS: verifier rejects missing, mismatched, and non-canonical icon packaging')

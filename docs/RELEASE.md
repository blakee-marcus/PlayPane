# Local native release candidate

## Candidate status

The release-preparation target is **PlayPane 0.1.0, build 1**, an optimized native arm64 macOS app. The versioned packaging command writes a fresh local artifact under `dist/PlayPane-v0.1.0/`; the generated files and exact checksum are deliberately not committed.

**This is a local pre-alpha candidate, not a public release.** It is ad-hoc signed, not Developer ID signed or notarized. No signing credentials are inspected. No tag, GitHub release, upload, or distribution is performed by the packaging command. See `PERFORMANCE_HARDENING.md` for the recorded approximately 25 FPS limitation and recovery results.

## Rebuild without replacing existing bundles

```bash
APP_VERSION=0.1.0 APP_BUILD=1 bash scripts/package-release.sh dist/PlayPane-v0.1.0
python3 scripts/verify-release.py dist/PlayPane-v0.1.0
python3 Tests/packaging_test.py
```

Choose a new destination for each candidate. The wrapper refuses an existing output directory and requires the directory name to contain the version. The underlying builder refuses an existing app, ZIP, or checksum sidecar before compilation, preserving older or running candidates and avoiding partial output after a collision. It obtains the exact release binary directory from SwiftPM rather than searching for an arbitrary build product. Swift compilation treats warnings as errors. Versions are explicit and validated (`APP_VERSION=X.Y.Z`, `APP_BUILD` integer).

Packaging creates the native directory layout, copies the executable preserving its executable mode, writes Info.plist, applies a local ad-hoc signature, verifies the exact target, creates a real ZIP using `ditto --keepParent`, and hashes the ZIP's actual bytes with Python SHA-256. The checksum is not a hash of an empty stdout stream.

## Required local verification

Before publication approval, run `bash scripts/test.sh`, `python3 Tests/packaging_test.py`, the versioned package command above, `python3 scripts/verify-release.py` against the resulting directory, workflow/static checks, `plutil -lint PlayPane.xcodeproj/project.pbxproj`, and `git diff --check`. Record the exact output paths, independently recomputed ZIP SHA-256, bundle metadata, architecture, and signature details for the exact candidate commit.

Signature validation proves signed-byte integrity, **not** native privacy grants, first-run usability, notarization, or physical A/V quality. Full Xcode build and Intel/universal distribution were not exercised.

## First launch on the development Mac

1. Quit another PlayPane instance before opening this bundle so two apps do not compete for capture. Do not rebuild over the running app.
2. Move or copy `PlayPane-v0.1.0.app` to `/Applications` if desired, then open it in Finder or run `open /Applications/PlayPane-v0.1.0.app`. Keeping the version in the bundle filename avoids replacing another local candidate.
3. Because the candidate is ad-hoc signed and not notarized, a redistributed/downloaded copy may be blocked by Gatekeeper or display an unidentified-developer warning. Do not strip quarantine or bypass security policy as part of this release process. A local build may open normally because it was created on the same Mac.
4. If the app asks for camera access, choose Continue and answer the native macOS prompt yourself. Select the USB video source and Connect. Rebuilding ad-hoc signatures may cause renewed prompts because identity persistence is not guaranteed.
5. Use Audio → Start Game Audio. If needed, use the app's explanation/Allow Capture Audio action and answer the native microphone prompt yourself. This permission is for USB capture-card audio; PlayPane excludes the built-in microphone as a fallback.
6. Inspect Connection Help for actual cadence, not just the requested rate. Current hardware has delivered approximately 25 FPS despite a 60 FPS request.
7. Use the native green button or Control-Command-F for fullscreen. The native menu bar retains recovery actions when healthy-gameplay controls are hidden.

No quarantine stripping, TCC reset, system output/input change, or permission-dialog approval is part of the scripts. If macOS blocks a candidate, stop and review the signing situation; this document does not prescribe a security bypass.

Changing live PS5 imagery, automatic same-port USB recovery, delayed full-device reconnection, fullscreen, and audible audio were confirmed on the tested hardware. Audio-only interruption, enumerated-but-unusable return, PS5 rest/wake, macOS sleep/wake, fullscreen recovery, output switching, extended gameplay, current-candidate physical acceptance, and instrumented latency remain unverified.

## Public distribution gates

Before publishing a release: explicitly scope the approximately 25 FPS limitation; choose supported hardware and architectures; establish an authorized Developer ID signing and notarization path; verify quarantine/Gatekeeper and first launch on a clean Mac; review the exact diff and artifacts; and obtain Blake's publication approval. The remaining physical checks are disclosed non-blocking pre-alpha validation gaps, not silently converted into passes. Local ad-hoc packaging is useful progress, not completion of distribution gates.

# Local native release candidate

## Current artifact and status

The current integrated candidate is **PlayPane 0.1.0, build 1**, an optimized native arm64 macOS app:

- App: `.build/icon-candidate/PlayPane.app`
- ZIP: `.build/icon-candidate/PlayPane.zip`
- SHA-256 sidecar: `.build/icon-candidate/PlayPane.zip.sha256`
- ZIP SHA-256: `a6d00637403d9e59f4835b8c0498d266bbf96adec7bf3053219e5d43c5ff50e8`
- Visible review copy: `~/Desktop/PlayPane Icon Review/Integrated Candidate/PlayPane.app`

The visible review copy has the same executable and icon bytes as the `.build/icon-candidate` app. **This is a local pre-alpha candidate, not a public release.** It is ad-hoc signed, not Developer ID signed/notarized. No signing credentials were inspected; their availability is unknown. No GitHub release or upload was performed. See `PERFORMANCE_HARDENING.md` for the recorded 25 FPS limitation and recovery results.

## Rebuild without replacing existing bundles

```bash
APP_VERSION=0.1.0 APP_BUILD=1 bash scripts/build-app.sh .build/my-next-candidate/PlayPane.app
bash scripts/verify-app.sh .build/my-next-candidate/PlayPane.app
python3 Tests/packaging_test.py
```

Choose a new destination for each candidate. Before compilation, the script refuses an existing app, ZIP, or checksum-sidecar target, preserving older or running candidates and avoiding partial output after a collision. It obtains the exact release binary directory from SwiftPM rather than searching for an arbitrary build product. Swift compilation treats warnings as errors. Versions are explicit and validated (`APP_VERSION=X.Y.Z`, `APP_BUILD` integer).

Packaging creates the native directory layout, copies the executable preserving its executable mode, writes Info.plist, applies a local ad-hoc signature, verifies the exact target, creates a real ZIP using `ditto --keepParent`, and hashes the ZIP's actual bytes with Python SHA-256. The checksum is not a hash of an empty stdout stream.

## Verification actually performed

- `bash scripts/test.sh`: application assertion harnesses passed, followed by a successful warnings-as-errors debug build.
- `python3 Tests/packaging_test.py`: icon, metadata, verifier, and output-collision contracts passed, including refusal before compilation when only the checksum sidecar already exists.
- Optimized Swift release build succeeded.
- `codesign --verify --deep --strict --verbose=4` succeeded for the packaged local candidate.
- Mach-O architecture `arm64`; Info.plist minimum macOS `14.0`; `vtool -show-build` reports binary deployment minimum `14.0`.
- Stable bundle ID `com.blakeemarcus.PlayPane`; camera and microphone usage descriptions present; `NSHighResolutionCapable` present.
- ZIP CRC check passed. Its bundled executable bytes equal the verified app executable, and its recomputed checksum matches the sidecar.
- `plutil -lint PlayPane.xcodeproj/project.pbxproj` and `git diff --check` passed.

Signature validation proves signed-byte integrity, **not** native privacy grants, first-run usability, notarization, or physical A/V quality. Full Xcode build and Intel/universal distribution were not exercised.

## First launch on the development Mac

1. Quit another PlayPane instance before opening this bundle so two apps do not compete for capture. Do not rebuild over the running app.
2. Open `.build/icon-candidate/PlayPane.app` in Finder, use the visible review copy, or run `open .build/icon-candidate/PlayPane.app` from the repository.
3. If the app asks for camera access, choose Continue and answer the native macOS prompt yourself. Select the USB video source and Connect. Rebuilding ad-hoc signatures may cause renewed prompts.
4. Use Audio → Start Game Audio. If needed, use the app's explanation/Allow Capture Audio action and answer the native microphone prompt yourself. This permission is for USB capture-card audio; PlayPane excludes the built-in microphone as a fallback.
5. Inspect Connection Help for actual cadence, not just the requested rate. Current hardware has delivered 25 FPS despite a 60 FPS request.
6. Use the native green button or Control-Command-F for fullscreen. The native menu bar retains recovery actions when healthy-gameplay controls are hidden.

No quarantine stripping, TCC reset, system output/input change, or permission-dialog approval is part of the scripts. If macOS blocks a candidate, stop and review the signing situation; this document does not prescribe a security bypass.

Changing live PS5 imagery, automatic reconnect, fullscreen, and audible audio were qualitatively confirmed on earlier hardening candidates. Those observations do not establish physical acceptance of the current icon-packaging candidate. Physical drift/output-switching, current-candidate hardware recovery, and instrumented latency remain unverified.

## Public distribution gates

Before publishing a release: resolve or explicitly scope the 25 FPS limitation; complete sustained gameplay, measured latency/OBS, physical audio/output switching and recovery acceptance; choose supported hardware/architectures; establish an authorized Developer ID signing and notarization path; verify Gatekeeper/first launch on a clean Mac; review the exact diff/artifacts and obtain Blake's publication approval. Local ad-hoc packaging is useful progress, not completion of these gates.

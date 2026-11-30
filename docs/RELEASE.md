# PlayPane v0.1.0 source-only release

## Release scope

PlayPane 0.1.0 is a **source-only pre-alpha release**. GitHub provides tag `v0.1.0` and the standard source archives generated from that tag. The release has no `.app`, binary ZIP, checksum sidecar, ad-hoc binary, or other executable attachment.

Build and package scripts remain available for local development and verification, but their outputs are not v0.1.0 release artifacts. See `PERFORMANCE_HARDENING.md` for the recorded approximately 25 FPS limitation and recovery results.

## Build and verify from source

```bash
bash scripts/test.sh
bash scripts/build-app.sh .build/local/PlayPane.app
open .build/local/PlayPane.app
```

The exercised path requires macOS 14 or later and a Swift 6.2 toolchain. Local build and hardware verification are Apple Silicon/arm64 only. Full Xcode, Intel, and universal builds remain unverified.

The tested capture card advertised/requested 1920×1080 near 60 FPS but delivered approximately 25 source-PTS/callback FPS. The cause, unique displayed-frame rate, stable 60 FPS support, and latency impact are not established.

## Source-release verification

Before publication approval, run `bash scripts/test.sh`, workflow/static checks, `plutil -lint PlayPane.xcodeproj/project.pbxproj`, and `git diff --check` against the exact source commit. Confirm that the release points to the intended tag and contains only GitHub's standard source archives plus the release notes.

Build success does not prove native privacy grants, physical A/V quality, hardware compatibility, unique displayed FPS, or end-to-end latency.

## Local first launch

1. Build to a new local path and quit another PlayPane instance before opening it so two apps do not compete for capture.
2. If the app asks for camera access, choose Continue and answer the native macOS prompt yourself. Select the USB video source and Connect.
3. Use Audio → Start Game Audio. If needed, use the app's explanation/Allow Capture Audio action and answer the native microphone prompt yourself. This permission is for USB capture-card audio; PlayPane excludes the built-in microphone as a fallback.
4. Inspect Connection Help for actual cadence, not just the requested rate. Current hardware has delivered approximately 25 FPS despite a near-60 FPS request.
5. Use the native green button or Control-Command-F for fullscreen. The native menu bar retains recovery actions when healthy-gameplay controls are hidden.

No TCC reset, system output/input change, or permission-dialog approval is part of the scripts.

Changing live PS5 imagery, automatic same-port USB recovery, delayed full-device reconnection, fullscreen, and audible audio were confirmed on the tested hardware. Audio-only interruption, enumerated-but-unusable return, PS5 rest/wake, macOS sleep/wake, fullscreen recovery, output switching, extended gameplay, current-candidate physical acceptance, and instrumented latency remain unverified.

## Future binary distribution

Developer ID signing, notarization, quarantine/Gatekeeper validation, and clean-Mac binary installation are tracked separately in [Issue #8](https://github.com/blakee-marcus/PlayPane/issues/8). They are future binary-distribution work, not requirements for publishing the source-only v0.1.0 tag and release notes. The remaining physical checks stay disclosed as pre-alpha validation gaps rather than silently becoming passes.

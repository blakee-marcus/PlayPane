# PlayPane v0.1.0 pre-alpha release checklist

## PASS

- [x] Issue #10 capture negotiation diagnostics are preserved at the release-preparation base.
- [x] Recognizable moving PS5 video and audible game audio were observed on the tested hardware.
- [x] Native fullscreen transitions were exercised on the tested hardware.
- [x] Automatic same-port USB recovery passed on the tested hardware.
- [x] Delayed full-device reconnection passed on the tested hardware.
- [x] Local regression and warnings-as-errors source build gates pass for the exact candidate.
- [x] Release scope is source only: tag `v0.1.0`, GitHub's standard source archives, and release notes.
- [x] No `.app`, binary ZIP, checksum sidecar, ad-hoc binary, or other executable attachment is included.

## Known limitation

- The tested capture card advertised/requested 1920×1080 near 60 FPS but delivered approximately 25 source-PTS/callback FPS. The cause, unique displayed-frame rate, stable 60 FPS support, and latency impact are not established.

## Non-blocking validation gaps

- Audio-only interruption.
- Enumerated-but-unusable device return.
- PS5 rest/wake.
- macOS sleep/wake.
- Fullscreen recovery after interruption.
- System output switching.
- Extended gameplay, drift, and dropout observation.
- Instrumented A/V synchronization, end-to-end latency, and matched OBS comparison.
- Full Xcode build, Intel/universal build, and broader hardware compatibility. Local build and hardware verification cover Apple Silicon/arm64 on macOS 14 or later.

## Approval-required actions

- Integrate the local commits into the publication branch.
- Push commits to GitHub and allow GitHub Actions to run; the workflow file alone is not a CI pass.
- Create and push tag `v0.1.0`.
- Create a GitHub pre-release from tag `v0.1.0` with release notes and GitHub's standard source archives only.

Developer ID signing, notarization, Gatekeeper validation, and clean-Mac binary distribution remain a separate future milestone in [Issue #8](https://github.com/blakee-marcus/PlayPane/issues/8); they do not block this source-only release. Do not publish or change GitHub state without Blake's explicit approval of the exact candidate.
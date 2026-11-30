# PlayPane v0.1.0 pre-alpha release checklist

## PASS

- [x] Issue #10 capture negotiation diagnostics are preserved at the release-preparation base.
- [x] Recognizable moving PS5 video and audible game audio were observed on the tested hardware.
- [x] Native fullscreen transitions were exercised on the tested hardware.
- [x] Automatic same-port USB recovery passed on the tested hardware.
- [x] Delayed full-device reconnection passed on the tested hardware.
- [x] Local test, build, metadata, package, archive, checksum, and ad-hoc signature gates must pass for the exact candidate before approval.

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
- Full Xcode build, Intel/universal build, clean-Mac installation, and broader hardware compatibility.

## Approval-required actions

- Integrate the local commits into the publication branch.
- Push commits to GitHub and allow GitHub Actions to run; the workflow file alone is not a CI pass.
- Create and push tag `v0.1.0`.
- Sign with an authorized Developer ID identity and notarize/staple if public distribution is intended.
- Create a GitHub pre-release and upload the exact approved ZIP, checksum sidecar, and release notes.

Do not publish, distribute, notarize, strip quarantine, or change GitHub state without Blake's explicit approval of the exact candidate.
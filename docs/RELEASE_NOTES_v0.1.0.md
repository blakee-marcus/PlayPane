# PlayPane v0.1.0 pre-alpha

PlayPane is a native macOS console-display experiment for viewing and monitoring a local HDMI capture-card feed. Version 0.1.0 is a source-only pre-alpha release intended for local evaluation on known hardware, not broad binary distribution.

## Release contents

GitHub provides the `v0.1.0` tag and its standard source-code archives. This release does **not** include a `.app`, binary ZIP, checksum sidecar, ad-hoc binary, or other executable attachment. Build from source using the repository instructions.

## Confirmed on the tested hardware

- Recognizable moving PS5 gameplay video.
- Audible capture-card game audio through the selected Mac output.
- Native macOS fullscreen transitions.
- Automatic same-port USB video recovery.
- Delayed full-device reconnection.
- Capture negotiation diagnostics from Issue #10 remain included.

## Known limitation

The tested capture card advertised/requested 1920×1080 near 60 FPS but delivered approximately 25 source-PTS/callback FPS. The cause, unique displayed-frame rate, and latency impact are not established. This release does not claim stable 60 FPS, low latency, or an improvement over OBS.

## Validation gaps

Audio-only interruption, enumerated-but-unusable return, PS5 rest/wake, macOS sleep/wake, fullscreen recovery after interruption, output switching, extended gameplay, instrumented A/V synchronization, end-to-end latency, and a matched OBS comparison remain unverified. Xbox, Nintendo Switch, and additional capture cards are also unverified. Local build and hardware verification cover Apple Silicon/arm64 on macOS 14 or later; Intel and universal builds remain unverified.

## Build and first launch

1. Check out tag `v0.1.0` or download GitHub's standard source archive.
2. Run `bash scripts/test.sh`.
3. Build locally with `bash scripts/build-app.sh .build/local/PlayPane.app` and open that local build.
4. Answer camera and capture-audio permission prompts yourself when needed, select the USB video source, and use **Audio → Start Game Audio** for capture-card sound.

Developer ID signing, notarization, Gatekeeper validation, and clean-Mac binary distribution are a separate milestone tracked in [Issue #8](https://github.com/blakee-marcus/PlayPane/issues/8). They are not gates for this source-only release because v0.1.0 publishes no binary.

No recording, streaming, virtual camera, account system, or controller-remapping feature is included.

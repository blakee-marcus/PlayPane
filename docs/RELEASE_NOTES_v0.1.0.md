# PlayPane v0.1.0 pre-alpha

PlayPane is a native macOS console-display experiment for viewing and monitoring a local HDMI capture-card feed. This pre-alpha candidate is intended for local evaluation on known hardware, not broad distribution.

## Confirmed on the tested hardware

- Recognizable moving PS5 gameplay video.
- Audible capture-card game audio through the selected Mac output.
- Native macOS fullscreen transitions.
- Automatic same-port USB video recovery.
- Delayed full-device reconnection.
- Capture negotiation diagnostics from Issue #10 remain included.

## Known limitation

The tested capture card advertised/requested 1920×1080 near 60 FPS but delivered approximately 25 source-PTS/callback FPS. The cause is not established. This release does not claim stable 60 FPS, 60 unique displayed frames per second, low latency, or an improvement over OBS.

## Validation gaps

Audio-only interruption, enumerated-but-unusable return, PS5 rest/wake, macOS sleep/wake, fullscreen recovery after interruption, output switching, extended gameplay, instrumented A/V synchronization, end-to-end latency, and a matched OBS comparison remain unverified. Xbox, Nintendo Switch, additional capture cards, and Intel/universal distribution are also unverified.

## Installation and first launch

1. Verify the ZIP against `PlayPane-v0.1.0.zip.sha256`.
2. Expand the ZIP and optionally move `PlayPane-v0.1.0.app` to `/Applications`.
3. Open the app and answer camera and capture-audio permission prompts yourself when needed.
4. Select the USB video source, connect, and use **Audio → Start Game Audio** for capture-card sound.

The app is ad-hoc signed, not Developer ID signed, and not notarized. A downloaded or redistributed copy may be blocked by quarantine/Gatekeeper or display an unidentified-developer warning. Do not strip quarantine or bypass security policy as part of installation. Rebuilt ad-hoc candidates may receive new privacy prompts. Only arm64 was verified for the local release artifact.

No recording, streaming, virtual camera, account system, or controller-remapping feature is included.

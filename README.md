<p align="center">
  <img src="Assets/AppIcon/PlayPane.png" alt="PlayPane app icon" width="160">
</p>

<h1 align="center">PlayPane</h1>

<p align="center">
  <strong>Turn your Mac into a console display.</strong><br>
  Tested with PS5. A native macOS viewer for an HDMI capture card, built for playing rather than recording.
</p>

<p align="center">
  <a href="https://github.com/blakee-marcus/PlayPane/stargazers">Star the project</a> ·
  <a href="https://github.com/blakee-marcus/PlayPane/subscription">Watch updates</a> ·
  <a href="#build-from-source">Build locally now</a> ·
  <a href="https://github.com/blakee-marcus/PlayPane/issues">Report a capture-card result</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-111827?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Swift-6-FA7343?logo=swift&logoColor=white" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0f766e" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/status-pre--alpha-d97706" alt="Pre-alpha">
</p>

> **Pre-alpha:** real PS5 video, audio, native fullscreen, automatic same-port USB recovery, and delayed full-device reconnection have been exercised on the tested Mac and capture card. There is no published release or download yet: [build locally now](#build-from-source), then [star the project](https://github.com/blakee-marcus/PlayPane/stargazers) or [watch updates](https://github.com/blakee-marcus/PlayPane/subscription) for a future signed release. Expect hardware-specific gaps; this is not a claim of broad device compatibility.

## Build locally now

```bash
git clone https://github.com/blakee-marcus/PlayPane.git
cd PlayPane
bash scripts/test.sh
bash scripts/build-app.sh .build/local/PlayPane.app
open .build/local/PlayPane.app
```

The full requirements and caveats are in the [Hardware and setup](#hardware-and-setup) section below.

## What it is

PlayPane puts a console's HDMI output in a native macOS window through a USB HDMI capture card. It is meant for the simple case: connect a console, choose the capture device, and play on the Mac screen without opening a production tool first.

```text
Console ── HDMI ──> USB HDMI capture card ── USB ──> Mac ──> PlayPane
```

PlayPane is **not OBS**: it does not record, stream, add overlays, or expose a virtual camera. It is **not Remote Play**: it reads a local HDMI signal and does not depend on a network game-streaming session.

## What works now

- Live PS5 gameplay video has been exercised through a USB capture card.
- Game audio has been exercised through the Mac's selected output.
- Native macOS fullscreen works with gameplay controls hidden when the view is healthy.
- Same-port video unplug/replug recovery passed on Blake's tested hardware.
- Delayed full-device reconnection has been confirmed on the tested hardware.
- Video and audio are discovered independently, with explicit device selection when hardware is ambiguous.
- The app reports requested mode, active dimensions, cadence, jitter, gaps, and capture drops to make hardware behavior inspectable.

### What is not established yet

- The tested card advertises 1080p60 but delivered **25 FPS** in the observed run. Stable 60 FPS is not established.
- End-to-end latency and any advantage over OBS have not been measured.
- Automatic USB video recovery and delayed full-device reconnection passed on the tested hardware.
- Audio-only interruption, enumerated-but-unusable return, PS5 rest/wake, macOS sleep/wake, fullscreen recovery, output switching, and extended gameplay remain validation gaps.
- Xbox and Nintendo Switch compatibility have not been verified.
- There is no Developer ID signing, notarization, public release, or downloadable app. Local candidates are ad-hoc signed for development and may be blocked by Gatekeeper if redistributed.

## Why this exists

A MacBook's HDMI port, when present, is normally an output. It cannot receive a console signal by itself. PlayPane explores a narrower alternative to turning OBS into a game monitor: a small native app that stays focused on the live picture and audio.

The project is intentionally evidence-led. Capture cards negotiate their own formats, buffering, and frame delivery. A card that advertises 60 FPS may not deliver 60 unique gameplay frames, so PlayPane reports what the running session actually observes instead of promising a number from metadata.

## Hardware and setup

You need:

- A Mac running macOS 14 or later. The current source target is Apple Silicon; Intel/universal distribution has not been exercised.
- A console with HDMI output.
- A USB Video Class (UVC) HDMI capture card with an HDMI input.
- A USB connection with enough bandwidth for the mode your card actually delivers.

1. Connect the console HDMI output to the capture card's HDMI input.
2. Connect the card to the Mac.
3. On PS5, turn **Settings → System → HDMI → Enable HDCP** **Off** for gameplay capture. HDCP-protected content, including many media apps, is not supported.
4. Grant camera access when macOS asks. Grant audio-input access only when PlayPane explains that it is needed for the capture card's audio.
5. Select the USB video device and choose **Connect**.
6. Use **Audio → Start Game Audio** for capture-card sound.

PlayPane does not use the built-in microphone as a fallback. Video and audio may appear as separate USB devices, and unknown or ambiguous hardware requires an explicit source choice.

## Build from source

There is no public binary to download yet. The supported path today is to build locally with Swift Package Manager and the included scripts.

### Requirements

- macOS 14 or later
- Swift 6 toolchain
- A connected capture card for physical playback checks

The repository includes `PlayPane.xcodeproj` and a dependency-free SwiftPM executable. The command-line-tools build path has been exercised. A full Xcode build remains unverified on the development Mac because full Xcode is not installed there.

```bash
# State assertions plus a warnings-as-errors app build
bash scripts/test.sh

# Build an optimized local candidate at a new path
bash scripts/build-app.sh .build/my-candidate/PlayPane.app
open .build/my-candidate/PlayPane.app
```

For the Xcode path, open `PlayPane.xcodeproj` and run the shared `PlayPane` scheme, or run:

```bash
xcodebuild -project PlayPane.xcodeproj -scheme PlayPane -configuration Debug build
```

The local packaging, installation instructions, signing limits, and publication gates are in [docs/RELEASE.md](docs/RELEASE.md). Local candidates are ad-hoc signed for development and are not public downloads.

## Compatibility and evidence

This table separates observed behavior from assumptions. “Not verified” is intentional.

| Source | Status | Evidence boundary |
| --- | --- | --- |
| PS5 gameplay video | **Exercised** | Real HDMI capture path; tested hardware delivered 25 FPS in the observed run |
| PS5 game audio | **Exercised** | Audible capture-card audio through the Mac output; extended hardware recovery and output-switch coverage remain pending |
| macOS native fullscreen | **Exercised** | Real fullscreen transitions tested; long-session and multi-display coverage remain pending |
| Same-port USB video reconnect | **Hardware-confirmed** | Video recovered automatically after unplug/replug on the tested hardware |
| Delayed full-device reconnect | **Hardware-confirmed** | Recovery passed after the tested device returned after a delay |
| Audio-only interruption and output switching | **Not verified** | Production state/recovery checks pass; these physical paths remain validation gaps |
| Xbox | **Not verified** | No compatibility result published |
| Nintendo Switch | **Not verified** | No compatibility result published |
| 60 FPS / low latency | **Not established** | Observed card advertised 1080p60 but delivered 25 FPS; no matched latency test yet |

Read the supporting evidence in [performance hardening](docs/PERFORMANCE_HARDENING.md), [game audio validation](docs/GAME_AUDIO_VALIDATION.md), [fullscreen validation](docs/FULLSCREEN_VALIDATION.md), and the [validation protocol](docs/VALIDATION.md).

## Roadmap

The next useful milestones are:

1. Identify why the tested card delivers 25 FPS despite its 1080p60 advertisement.
2. Run a matched PS5-through-PlayPane vs. OBS latency and frame-pacing test.
3. Complete audio-only interruption, enumerated-but-unusable return, PS5 rest/wake, macOS sleep/wake, fullscreen recovery, output-switching, and sustained-session checks.
4. Verify additional capture cards and console sources instead of assuming compatibility.
5. Establish a reproducible Developer ID signing, notarization, and clean-Mac first-launch path.
6. Publish a release only when the evidence and distribution gates are ready.

Progress and open questions live in [GitHub Issues](https://github.com/blakee-marcus/PlayPane/issues).

## Contributing

The most useful contributions right now are reproducible capture-card results, focused fixes, and documentation that makes hardware behavior clearer.

For a hardware report, include:

- Mac model, chip, and macOS version
- Capture-card make/model and USB route (direct, hub, or dock)
- Console and HDMI output settings
- Advertised format and the format actually selected
- Whether video, audio, fullscreen, and reconnect worked
- Exact reproduction steps for black frames, freezes, audio problems, or disconnects

For a pull request, keep the change focused, include the commands and results you ran, and separate real-hardware checks from software-only checks. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Technical notes

- **UI:** SwiftUI with AppKit interop where native video views need it
- **Capture:** AVFoundation and `AVCaptureVideoPreviewLayer`
- **Audio:** AVFoundation / macOS audio APIs
- **Target:** macOS 14+, Swift 6 mode
- **Scope:** no recording, streaming, accounts, controller remapping, or third-party runtime dependencies

Deeper implementation and validation notes:

- [CaptureStage validation](docs/CAPTURE_STAGE_VALIDATION.md)
- [Performance and recovery hardening](docs/PERFORMANCE_HARDENING.md)
- [Validation protocol](docs/VALIDATION.md)
- [Release process and distribution gates](docs/RELEASE.md)
- [Engineering guidance](AGENTS.md)

## License

PlayPane is released under the [MIT License](LICENSE) © 2026 Blake Marcus.

# Performance and recovery hardening

## Evidence boundary

This change selects an advertised mode and adds measurement; it does **not** establish 60 displayed frames per second, a latency reduction, physical compliance, capture-card compatibility, or a release certification. Physical acceptance remains separate from deterministic tests.

## Recorded live acceptance results

**PARTIAL. Auto-reconnect improved; 60 FPS remains unresolved.** The user confirmed that build 3 restored video automatically after physical same-port unplug/replug: “reconnects by itself, a great QoL update.” The first candidate had failed this check, although its controlled tests passed. Manual Reconnect had restored it on the same port, narrowing the defect to automatic discovery/retry orchestration rather than requiring an app restart.

The recorded hardening run reported:

```text
Requested 1920 × 1080 at 60.000 fps; native diagnostic buffers.
Active device: 1920 × 1080; duration bounds 40.000…40.000 ms
Source PTS: 25.00 fps; callbacks: 25.00 fps
Delivery jitter σ 0.69 ms; max gap 79.21 ms
Frames 15685; AVFoundation drops 0 (none); PTS resets 0
Since connection; not measured display FPS or end-to-end latency.
```

This is actual user-provided in-app telemetry. A prior candidate reported 25.00 FPS, σ 1.04 ms and an 80.30 ms worst gap; moving mode changes into a single session configuration transaction still yielded 24.66 source/24.96 callback FPS in a shorter run. Explicit macOS connection-level min/max duration requests did not resolve the final 25 FPS behavior. These are not matched before/after benchmark runs; no latency or jitter improvement is claimed from their difference. Zero AVFoundation drop callbacks does not explain away the observed roughly 79 ms delivery gap.

The macOS SDK explicitly supports device- and connection-level frame-rate control. The production path requests the same advertised duration for supported session connections, including the preview when present. Controlled tests verify exact-duration propagation and unsupported-property guards, but **they do not demonstrate hardware compliance**. Further blind timing changes were stopped. Next investigation should isolate actual negotiated device/native pixel format and supported-rate readback, then compare an explicit 720p mode and matched OBS hardware behavior with a suitable trace; do not assume a 60 FPS advertisement is actual 60 FPS delivery.

Read-only native screenshots showed changing recognizable PS5 gameplay with healthy-gameplay controls hidden and aspect-preserving display. The user also answered “yes” to fullscreen/audio working across the tested hardening candidates; that is qualitative confirmation, not a measured A/V offset, a documented output-switch matrix, or an extended drift test. These observations predate the current icon-packaging candidate and do not establish its physical acceptance.

## Read-only hardware observation

On November 9, 2026, AVFoundation discovery found `USB Video`, ID `0x1140000534d2109`, with 77 advertised format/rate-range combinations. The production mode policy recommended 1920×1080 at **60.000240000960005 FPS**. Both 1080p and 720p advertise that near-60 rate. Discovery reported the current device format as 1920×1080, with minimum/maximum frame durations of **0.04 / 0.1 seconds**. These are discovered configuration bounds, not a measured delivery rate and not proof of the old app's actual input mode.

Reproduce without opening an input or requesting camera permission:

```bash
swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
  Sources/PlayPane/Capture/VideoMode.swift scripts/VideoCapabilities.swift \
  -o .build/VideoCapabilities
.build/VideoCapabilities
```

The policy prioritizes near-60 cadence before resolution, prefers 16:9 and up to 1080p when available, and retains honest lower-rate fallbacks. Configuration uses the advertised exact duration at a fixed-rate boundary instead of rounding a 60.00024-only range to unsupported 60.0. It never invents an unsupported mode. A card advertising 60 may duplicate source frames; metadata cadence does not prove 60 unique gameplay images.

## Pipeline inspection and changes

- Presentation remains `AVCaptureVideoPreviewLayer` attached to the same session and native view. No SwiftUI Image/NSImage rendering, pixel locks/copies, application frame FIFO, or custom Metal pipeline is introduced.
- Video configuration/start/stop and diagnostics run on the existing dedicated serial capture queue, not the main actor.
- The secondary `AVCaptureVideoDataOutput` is for metadata/readiness only. `videoSettings = [:]` requests device-native samples per the installed macOS SDK's `AVCaptureVideoDataOutput.h` contract; the previous unspecified settings request default uncompressed samples. Native settings can avoid an unnecessary diagnostic decode/conversion, but the actual hardware cost difference must be profiled.
- `alwaysDiscardsLateVideoFrames = true` remains explicit. This bounds diagnostic backlog; it is not a control over private preview-layer or USB-card buffering.
- Per-frame work stores only scalar timing statistics in constant space. No sample or pixel buffer is retained. UI summaries update at most approximately once per second.
- Connection Help distinguishes the selected advertised native descriptor, the exact pre-start duration request, post-start active format/device/connection duration readback, and delivered sample native format and source-PTS cadence. Native subtype, exact rational durations, and exact rate bounds are retained; descriptor identity does not use discovery order or rounded FPS. Delivered cadence is compared only after 30 valid source intervals, is labeled as source PTS rather than display FPS, and resets its evidence window after a timestamp discontinuity. Every comparable mismatch is labeled `DISCREPANCY`; warmup remains explicitly pending rather than claiming no discrepancy.
- Post-start connection readback names the diagnostic video-output endpoint. Unsupported duration properties are reported as `unsupported/unknown`, are not read, and are not treated as mismatches. The preview layer is owned by the UI and its connection is not available to the capture worker, so Connection Help labels preview readback unavailable rather than assigning an array-position identity or inventing a value.
- Connection Help continues to report sample PTS cadence, callback cadence, callback interval standard deviation/worst gap, explicit AVFoundation drop count/reason, and PTS resets. Values accumulate since the current connection and reset on restart.
- Timestamp gaps and explicit drop callbacks are distinct. Neither counter measures frames actually scanned out by the screen. The native preview API does not expose an application presentation-completion callback here.

## Baseline process sample

Executed against the already running, older `.build/PlayPane.app` process without stopping capture:

```bash
sample 98886 3 1 -file ~/.hermes/cache/scratch/playpane-baseline.sample.txt
xcrun xctrace list templates
```

`sample` completed. The sampled main thread was waiting in AppKit's event loop; the capture callback appeared in the dedicated `com.playpane.capture` queue. CoreMedia/CoreAnimation image-queue and VideoToolbox activity were present. A three-second statistical sample does not establish queue depth, display cadence, frame-copy count, or latency, and absence from sampled stacks is not proof of zero cost.

`xcrun xctrace` failed because this machine's selected Command Line Tools installation does not supply the developer utility. An Instruments Time Profiler/Core Animation trace requires a suitable full Xcode toolchain; no developer-directory switch or installation was performed. The process sample and read-only capability JSON were saved in Hermes scratch, not presented as permanent benchmark results.

## Device recovery

The coordinator now retains the user's explicit USB video selection across disappearance, including when a runtime error arrives before the device-removal notification. Discovery never silently substitutes another USB camera. When the same identity reappears, capture starts once with a new generation after checking current authorization. Stale frame/error callbacks cannot resurrect or stop the recovered stream. Moving ports can change device IDs and then requires explicit re-selection from Device.

Session-error observers are registered per capture generation and removed on teardown. Queued notifications from an older output cannot fail a newly configured output. A two-second discovery watchdog on a separate utility queue handles missed/coalesced driver notifications without doing discovery on the frame/session queue. It filters out disconnected devices and supplies authorization-checked recovery snapshots. Failed-session recovery is capped at three attempts; a real delivered frame or explicit user reconnect resets that budget. Manual Reconnect remains available for exhausted retries/stalls; no unbounded automatic retry loop is introduced. This revised path, unlike the first notification-only candidate, passed the user's physical reconnect check.

The reconnect regression uses the actual production coordinator with a controlled capture worker and permission provider. It exercises orchestration, not physical USB reset behavior.

## Fullscreen

The existing native fullscreen architecture is retained, not replaced. Aspect-fit, disabled implicit preview-layer geometry animations, stable preview/session identity, and hidden healthy-gameplay controls remain covered by native layout and mounted-view assertions. Native green-button/keyboard transitions with a real console, long-session continuity, and multiple displays still need the final candidate's physical acceptance. Setup/error recovery can expose controls deliberately; the menu bar remains the native route to Device/Audio/Help.

## Physical acceptance gate

1. Quit the previous app gracefully before starting the new candidate. Record exact bundle/version and hardware route. Do not grant native privacy permissions through automation.
2. Connect USB Video, verify recognizable moving PS5 content, and copy Connection Help diagnostics after warmup and after at least ten minutes. Record source and callback FPS, jitter, max gap, drops, dimensions, and active duration bounds. Observe whether new frames are unique.
3. Enter/exit native fullscreen repeatedly, including the green button and native shortcut. Confirm correct aspect, no persistent healthy-gameplay controls, live picture/audio, and no session restart/stale frame interruption. Internal tests alone are insufficient.
4. Unplug USB during playback; verify the disconnected state. Reconnect the same port and confirm automatic video recovery without restarting the app. Repeat with a port change and explicit re-selection; never auto-pick another camera.
5. Listen for dropouts, pitch/channel errors and drift; exercise mute and normal user-driven output changes. Record exact duration and output route. Check the separate audio hardening document for remaining bounds.
6. Follow `docs/VALIDATION.md` for filmed common-reference PS5-to-display latency distributions, uncertainty, and a matched OBS run. A software timestamp or callback rate is not an end-to-end result.

## Regression commands

Before implementation, the five existing mode-policy fixtures recommended indices `2,1,0,nil,1`. Compiling the same fixture recorder against the base `VideoMode.swift` and the changed file produced byte-identical output after implementation: `2,1,0,nil,1`. The focused negotiation tests additionally cover native-subtype identity, rates that share rounded display text, exact fixed-rate duration preservation, cadence warmup, stable 25-vs-60 source-PTS discrepancies, endpoint attribution, unsupported-property guards, ordered production-worker lifecycle publication, and native-default post-start/delivered evidence.

`bash scripts/test.sh` passes the state, audio, native-stage, mode-policy, scalar-timing, production-coordinator recovery, native diagnostic-output, and connection-timing assertions, followed by a warnings-as-errors build. Initial missing-feature runs failed before implementation, including the missed-removal-notification recovery regression. The output-settings check was adjusted for observed SDK behavior where an unattached native-format output returns nil settings, not an empty dictionary; no decoder/pixel-format keys are forced. Packaging contracts, including collision refusal, run independently through `python3 Tests/packaging_test.py`.

The Xcode project includes both new production files and passes property-list validation. A full Xcode build remains a separate unexecuted check on this CLT-only configuration.

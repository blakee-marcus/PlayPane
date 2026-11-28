# Audio hardening and remaining acceptance

## Verified code change

The production coordinator remembers the selected USB audio endpoint while the same video association remains. If an audio session was already started by the user and that endpoint disappears, the coordinator retains recovery intent, rejects callbacks from the old generation, and resumes the returning source with a new generation. Initial monitoring still requires **Start Game Audio**; discovery alone never begins playback.

Exact endpoint identity is preferred. If macOS re-enumerates the device with a changed ID, recovery is allowed only when the existing conservative video/audio hardware matcher finds one unambiguous endpoint and its name and model still match the remembered source. A same-name/model endpoint at another USB location, multiple matching endpoints, unknown hardware without a prior manual selection, or a different video association never inherits recovery intent. Those cases require explicit source selection.

A prior manual audio selection remains authoritative across audio-only removal/replug, including a conservative changed-ID match. Recovery preserves mute state and starts the restored source only once. Output-route discovery can update the displayed system-default destination without restarting capture or changing the selected source.

Runtime failures use bounded automatic recovery. The coordinator waits before requesting discovery again, permits at most three automatic restart attempts, resets the budget after real samples arrive, and exposes a terminal recovery message after exhaustion. Choosing **Stop Game Audio** clears recovery intent, cancels any pending retry, and prevents later hardware notifications from restarting monitoring. Changing to a different video source also clears the remembered audio recovery state.

## Existing native behavior retained

- Independent serialized AVFoundation audio session using native `AVCaptureAudioPreviewOutput` and `outputDeviceUniqueID = nil` for system-default routing.
- Conservative USB input selection with no built-in microphone fallback and no system microphone/output setting writes.
- Mute changes native preview volume without rebuilding the video or audio session.
- Four-second missing-sample detection and recoverable interruption/failure UI.
- Output-device changes are discovered through the existing Core Audio listener; the coordinator adds no new UI-thread hardware query.

## Test evidence

`bash scripts/test.sh` exercises production coordinator recovery through injected OS boundaries. Coverage includes exact-ID and conservative changed-ID restoration, rejection of another-port and ambiguous devices, mute/manual-selection preservation, stale callback rejection, one restart per return, bounded retry exhaustion, output-route refresh without capture restart, and cancellation by manual Stop or video reassociation. Native discovery observed `USB Digital Audio` and the system-default output during testing; that is enumeration evidence, not proof of audible recovery.

## Still required for audio release acceptance

- Listen through the current candidate for a recorded duration and route; report dropouts, pitch/channel issues, synchronization, and drift.
- Exercise physical audio-only removal/replug, full capture-card removal, same-port and changed-port return, retry exhaustion, and manual Stop while a retry is pending.
- Test user-driven speaker/headphone/default-output changes, output disappearance, and reappearance while monitoring.
- Confirm mute and manual source selection survive the intended physical recovery cases without selecting another device.
- Measure A/V offset against an external common reference.

The project remains partial on audio stability until those physical checks pass. Controlled tests establish coordinator behavior, not hardware compliance, uninterrupted audible output, or measured A/V performance. No custom resampler, clock controller, audio FIFO, or new permission grant is introduced to manufacture that claim.

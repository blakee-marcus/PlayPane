import Foundation

// Inject only OS permission/capture boundaries; exercise the production coordinator.
final class ControlledAudioCapture: GameAudioCapturing, @unchecked Sendable {
    var onEvent: (@Sendable (GameAudioEvent) -> Void)?
    private(set) var requests: [Int] = []
    private(set) var starts: [(id: String, generation: Int, muted: Bool, volume: Double)] = []
    private(set) var stops = 0
    private(set) var muteChanges: [Bool] = []
    private(set) var volumeChanges: [(volume: Double, muted: Bool, generation: Int)] = []
    func discover(request: Int) { requests.append(request) }
    func start(inputID: String, generation: Int, muted: Bool, volume: Double) { starts.append((inputID, generation, muted, volume)) }
    func stop() { stops += 1 }
    func setMuted(_ value: Bool, generation: Int) { muteChanges.append(value) }
    func setVolume(_ volume: Double, muted: Bool, generation: Int) {
        volumeChanges.append((volume, muted, generation))
    }
}

@MainActor
final class ControlledAudioPermissions: GameAudioPermissions {
    var status: GameAudioPermission = .notDetermined
    var requests = 0
    var completion: (@Sendable (Bool) -> Void)?
    func request(_ completion: @escaping @Sendable (Bool) -> Void) { requests += 1; self.completion = completion }
}

@MainActor
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { print("FAIL: \(message)"); exit(1) }
    print("PASS: \(message)")
}

@main
struct GameAudioCoordinatorTests {
    @MainActor
    static func main() async throws {
        let backend = ControlledAudioCapture()
        let permissions = ControlledAudioPermissions()
        let audio = GameAudioCoordinator(backend: backend, permissions: permissions)
        let usb = AudioInputInfo(id: "AppleUSBAudioEngine:MACROSILICON:USB Video:1140000:3", name: "USB Digital Audio", modelID: "USB Digital Audio:534D:2109", isUSB: true)
        audio.followVideo("0x1140000534d2109")
        check(backend.requests.count == 1, "video association starts independent audio discovery")
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [usb], outputName: "External Headphones"))
        try await settle()
        check(audio.model.selectedInputID == usb.id, "coordinator selects the observed matching USB endpoint")
        check(backend.starts.isEmpty && permissions.requests == 0, "discovery never starts capture or requests permission")
        audio.start()
        check(audio.model.state == .permissionRequired && backend.starts.isEmpty, "start explains microphone access before prompting")
        audio.requestPermission()
        audio.requestPermission()
        check(permissions.requests == 1, "repeated permission action creates one native request")
        permissions.status = .denied
        permissions.completion?(false)
        try await settle()
        check(audio.model.state == .permissionDenied && backend.starts.isEmpty, "denied permission never starts audio capture")
        permissions.status = .authorized
        audio.start()
        audio.start()
        check(backend.starts.count == 1 && backend.starts[0].id == usb.id, "authorized start targets only selected USB input and is idempotent")
        let active = backend.starts[0].generation
        backend.onEvent?(.samples(generation: active, description: "48000 Hz · 2 channels"))
        try await settle()
        check(audio.model.state == .playing && audio.sampleDescription == "48000 Hz · 2 channels", "production coordinator waits for actual sample events")
        let startsBeforeVolume = backend.starts.count
        let stopsBeforeVolume = backend.stops
        let generationBeforeVolume = audio.model.generation
        audio.setVolume(0)
        audio.setVolume(1)
        check(backend.volumeChanges.map(\.volume) == [0, 1]
              && backend.volumeChanges.allSatisfy { !$0.muted && $0.generation == generationBeforeVolume },
              "0 and 100 percent volume updates reach the active generation immediately")
        check(backend.starts.count == startsBeforeVolume && backend.stops == stopsBeforeVolume
              && audio.model.generation == generationBeforeVolume,
              "volume updates do not restart capture or increment its generation")
        audio.setMuted(true)
        check(backend.muteChanges == [true] && backend.starts.count == 1 && audio.model.state == .muted, "mute reaches audio backend without rebuilding a session")
        audio.setVolume(0.25)
        check(backend.volumeChanges.last?.volume == 0.25 && backend.volumeChanges.last?.muted == true
              && backend.starts.count == startsBeforeVolume && backend.stops == stopsBeforeVolume,
              "muted volume changes persist immediately without producing a session restart")
        audio.setMuted(false)
        check(backend.muteChanges == [true, false] && audio.model.state == .playing, "unmute resumes the existing monitor")
        check(audio.model.volume == 0.25, "unmute preserves the selected game volume")
        audio.stop()
        backend.onEvent?(.samples(generation: active, description: "late"))
        try await settle()
        check(audio.model.state == .ready && audio.sampleDescription.isEmpty, "stop rejects queued sample events")
        audio.start()
        let resumed = backend.starts.last!.generation
        backend.onEvent?(.failed(generation: active, message: "old session"))
        try await settle()
        check(audio.model.state == .connecting, "stale runtime errors cannot stop a new connection")
        backend.onEvent?(.failed(generation: resumed, message: "USB audio interrupted"))
        try await settle()
        check(audio.model.state == .failed("USB audio interrupted"), "current audio interruption becomes a recoverable audio failure")
        audio.refresh()
        let staleDiscovery = backend.requests.last!
        audio.followVideo("different-video")
        backend.onEvent?(.discovered(request: staleDiscovery, inputs: [usb], outputName: "old output"))
        try await settle()
        check(audio.model.selectedInputID == nil && audio.outputName != "old output", "stale discovery cannot reassociate a changed video device")
        permissions.status = .notDetermined
        audio.followVideo("0x1140000534d2109")
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [usb], outputName: "External Headphones"))
        try await settle()
        audio.requestPermission()
        let pendingGrant = permissions.completion
        audio.followVideo(nil)
        permissions.status = .authorized
        let startsBeforeGrant = backend.starts.count
        pendingGrant?(true)
        try await settle()
        check(backend.starts.count == startsBeforeGrant && audio.model.videoID == nil, "permission grant after video removal cannot start capture")
        audio.followVideo("0x1140000534d2109")
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [usb], outputName: "External Headphones"))
        try await settle()
        audio.start()
        let preDisconnect = backend.starts.last!.generation
        backend.onEvent?(.hardwareChanged)
        try await settle()
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [], outputName: "External Headphones"))
        try await settle()
        backend.onEvent?(.samples(generation: preDisconnect, description: "late"))
        try await settle()
        check(audio.model.state == .disconnected && audio.model.selectedInputID == nil, "disconnected input stops audio and rejects late samples")
        let startsBeforeReplug = backend.starts.count
        audio.refresh()
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [usb], outputName: "External Headphones"))
        try await settle()
        check(audio.model.state == .connecting && backend.starts.count == startsBeforeReplug + 1,
              "replug automatically resumes previously active audio")
        // Unknown hardware requires explicit selection, but the same explicit
        // source should be remembered across audio-only USB removal.
        audio.followVideo("unknown-video")
        let manual = AudioInputInfo(id: "manual-usb", name: "Manual card", modelID: "unknown", isUSB: true)
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [manual], outputName: "Speakers"))
        try await settle()
        audio.selectInput(manual.id)
        audio.start()
        let beforeRemoval = backend.starts.count
        let oldSession = audio.model.generation
        audio.refresh()
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [], outputName: "Speakers"))
        try await settle()
        audio.refresh()
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [manual], outputName: "Speakers"))
        try await settle()
        check(audio.model.selectedInputID == manual.id && audio.model.state == .connecting,
              "same manually selected USB input is restored and resumed after audio-only replug")
        check(backend.starts.count == beforeRemoval + 1, "restored manual input auto-starts exactly once")
        backend.onEvent?(.samples(generation: oldSession, description: "stale"))
        try await settle()
        check(audio.sampleDescription.isEmpty, "restored manual input rejects pre-removal samples")
        audio.start()
        let outputSwitchGeneration = audio.model.generation
        let startsBeforeOutputSwitch = backend.starts.count
        let stopsBeforeOutputSwitch = backend.stops
        backend.onEvent?(.hardwareChanged)
        try await settle()
        backend.onEvent?(.discovered(request: backend.requests.last!, inputs: [manual], outputName: "Headphones"))
        try await settle()
        check(audio.outputName == "Headphones" && audio.model.generation == outputSwitchGeneration
              && backend.starts.count == startsBeforeOutputSwitch && backend.stops == stopsBeforeOutputSwitch,
              "output-route discovery refreshes UI without restarting capture or losing input")

        let recoveryBackend = ControlledAudioCapture()
        let recoveryPermissions = ControlledAudioPermissions()
        recoveryPermissions.status = .authorized
        let recovery = GameAudioCoordinator(backend: recoveryBackend, permissions: recoveryPermissions,
                                            automaticRetryDelay: .milliseconds(20))
        let associatedVideoID = "0x1140000534d2109"
        let original = AudioInputInfo(id: "AppleUSBAudioEngine:OLD:USB Video:1140000:3", name: "USB Digital Audio", modelID: "USB Digital Audio:534D:2109", isUSB: true)
        let reenumerated = AudioInputInfo(id: "AppleUSBAudioEngine:NEW:USB Video:1140000:4", name: original.name, modelID: original.modelID, isUSB: true)
        let identicalImpostor = AudioInputInfo(id: "AppleUSBAudioEngine:OTHER:USB Video:9990000:5", name: original.name, modelID: original.modelID, isUSB: true)
        recovery.followVideo(associatedVideoID)
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [original], outputName: "Speakers"))
        try await settle()
        recovery.selectInput(original.id)
        recovery.setMuted(true)
        recovery.setVolume(0.37)
        recovery.start()
        let originalGeneration = recoveryBackend.starts.last!.generation
        recoveryBackend.onEvent?(.samples(generation: originalGeneration, description: "48000 Hz"))
        try await settle()
        check(recovery.model.state == .muted, "recovery fixture begins with manually selected muted audio")
        recovery.selectInput(original.id)

        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [], outputName: "Speakers"))
        try await settle()
        check(recovery.model.state == .disconnected, "active audio disappearance enters recovery state")
        check(recovery.statusText == "USB audio disconnected. Waiting for the selected source to return…",
              "recovery UI reports that automatic reconnection is pending")
        let startsBeforeReturn = recoveryBackend.starts.count
        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [identicalImpostor], outputName: "Speakers"))
        try await settle()
        check(recovery.model.selectedInputID == nil && recoveryBackend.starts.count == startsBeforeReturn,
              "same-name and same-model audio from another USB location cannot inherit recovery intent")
        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [reenumerated], outputName: "Speakers"))
        try await settle()
        check(recovery.model.selectedInputID == reenumerated.id,
              "changed-ID re-enumeration restores the unique manually selected hardware")
        check(recoveryBackend.starts.count == startsBeforeReturn + 1
              && recoveryBackend.starts.last!.generation > originalGeneration
              && recoveryBackend.starts.last?.muted == true
              && recoveryBackend.starts.last?.volume == 0.37,
              "returning selected audio restarts once with a newer generation and preserves mute and volume")
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [reenumerated], outputName: "Speakers"))
        try await settle()
        check(recoveryBackend.starts.count == startsBeforeReturn + 1,
              "duplicate discovery cannot create a duplicate recovery session")

        let recoveredGeneration = recoveryBackend.starts.last!.generation
        recoveryBackend.onEvent?(.samples(generation: recoveredGeneration, description: "48000 Hz"))
        try await settle()
        let startsBeforeSecondCycle = recoveryBackend.starts.count
        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [], outputName: "Speakers"))
        try await settle()
        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [reenumerated], outputName: "Speakers"))
        try await settle()
        check(recoveryBackend.starts.count == startsBeforeSecondCycle + 1 && recoveryBackend.starts.last?.muted == true,
              "a repeated hub disconnect starts one fresh muted recovery session")

        for _ in 0..<2 {
            let generation = recoveryBackend.starts.last!.generation
            let requestsBeforeFailure = recoveryBackend.requests.count
            recoveryBackend.onEvent?(.failed(generation: generation, message: "interrupted"))
            check(recoveryBackend.requests.count == requestsBeforeFailure,
                  "automatic session retry waits for its bounded interval")
            try await waitForRequests(requestsBeforeFailure + 1, in: recoveryBackend)
            check(recoveryBackend.requests.count == requestsBeforeFailure + 1,
                  "one retry timer produces one discovery request")
            recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [reenumerated], outputName: "Speakers"))
            try await settle()
        }
        let startsAtRetryLimit = recoveryBackend.starts.count
        let requestsAtRetryLimit = recoveryBackend.requests.count
        recoveryBackend.onEvent?(.failed(generation: recoveryBackend.starts.last!.generation, message: "persistent interruption"))
        try await settle()
        check(recoveryBackend.requests.count == requestsAtRetryLimit,
              "retry exhaustion leaves no pending discovery timer")
        for _ in 0..<4 {
            recoveryBackend.onEvent?(.hardwareChanged)
            try await settle()
            recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [reenumerated], outputName: "Speakers"))
            try await settle()
        }
        check(recoveryBackend.starts.count == startsAtRetryLimit,
              "automatic recovery stops after three failed restart attempts")
        print("OBSERVED terminal audio status: \(recovery.statusText)")
        check(recovery.statusText.contains("Automatic audio recovery stopped"),
              "terminal retry exhaustion is accurately exposed to recovery UI")

        recovery.stop()
        let startsAfterManualStop = recoveryBackend.starts.count
        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [reenumerated], outputName: "Speakers"))
        try await settle()
        check(recoveryBackend.starts.count == startsAfterManualStop,
              "manual stop cancels automatic recovery intent")

        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [], outputName: "Speakers"))
        try await settle()
        let duplicateA = AudioInputInfo(id: "duplicate-a", name: original.name, modelID: original.modelID, isUSB: true)
        let duplicateB = AudioInputInfo(id: "duplicate-b", name: original.name, modelID: original.modelID, isUSB: true)
        recoveryBackend.onEvent?(.hardwareChanged)
        try await settle()
        recoveryBackend.onEvent?(.discovered(request: recoveryBackend.requests.last!, inputs: [duplicateA, duplicateB], outputName: "Speakers"))
        try await settle()
        check(recovery.model.selectedInputID == nil && recoveryBackend.starts.count == startsAfterManualStop,
              "ambiguous changed-ID devices require manual selection and never auto-start")

        let switchedBackend = ControlledAudioCapture()
        let switchedPermissions = ControlledAudioPermissions()
        switchedPermissions.status = .authorized
        let switched = GameAudioCoordinator(backend: switchedBackend, permissions: switchedPermissions)
        switched.followVideo(associatedVideoID)
        switchedBackend.onEvent?(.discovered(request: switchedBackend.requests.last!, inputs: [original], outputName: "Speakers"))
        try await settle()
        switched.start()
        let switchedGeneration = switchedBackend.starts.last!.generation
        switchedBackend.onEvent?(.samples(generation: switchedGeneration, description: "48000 Hz"))
        try await settle()
        switchedBackend.onEvent?(.hardwareChanged)
        try await settle()
        switchedBackend.onEvent?(.discovered(request: switchedBackend.requests.last!, inputs: [], outputName: "Speakers"))
        try await settle()
        switched.followVideo(nil)
        switched.followVideo("0x222000011112222")
        let startsBeforeDifferentVideo = switchedBackend.starts.count
        switchedBackend.onEvent?(.hardwareChanged)
        try await settle()
        switchedBackend.onEvent?(.discovered(request: switchedBackend.requests.last!, inputs: [original], outputName: "Speakers"))
        try await settle()
        check(switched.model.selectedInputID == nil && switchedBackend.starts.count == startsBeforeDifferentVideo,
              "nil to a different video clears old audio recovery intent and never auto-starts")

        let unifiedBackend = ControlledAudioCapture()
        let unifiedPermissions = ControlledAudioPermissions()
        unifiedPermissions.status = .authorized
        let unified = GameAudioCoordinator(backend: unifiedBackend, permissions: unifiedPermissions)
        unified.requestConnection(following: associatedVideoID)
        unifiedBackend.onEvent?(.discovered(
            request: unifiedBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(unifiedBackend.starts.count == 1 && unifiedBackend.starts.last?.id == original.id,
              "pending unified connection starts uniquely matched delayed audio once")
        unifiedBackend.onEvent?(.discovered(
            request: unifiedBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(unifiedBackend.starts.count == 1, "duplicate discovery does not duplicate the unified audio session")
        unified.stop()
        let startsAfterUnifiedStop = unifiedBackend.starts.count
        unifiedBackend.onEvent?(.hardwareChanged)
        try await settle()
        unifiedBackend.onEvent?(.discovered(
            request: unifiedBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(unifiedBackend.starts.count == startsAfterUnifiedStop,
              "intentional Stop cancels pending unified audio startup")
        unified.setAutomaticReconnection(false)
        unified.requestConnection(following: associatedVideoID)
        check(unifiedBackend.starts.count == startsAfterUnifiedStop + 1,
              "explicit unified connection still starts audio when automatic recovery is disabled")
        let nonRecoveringGeneration = unifiedBackend.starts.last!.generation
        unifiedBackend.onEvent?(.samples(generation: nonRecoveringGeneration, description: "48000 Hz"))
        try await settle()
        unifiedBackend.onEvent?(.hardwareChanged)
        try await settle()
        unifiedBackend.onEvent?(.discovered(
            request: unifiedBackend.requests.last!,
            inputs: [],
            outputName: "Speakers"
        ))
        try await settle()
        unifiedBackend.onEvent?(.hardwareChanged)
        try await settle()
        unifiedBackend.onEvent?(.discovered(
            request: unifiedBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(unifiedBackend.starts.count == startsAfterUnifiedStop + 1,
              "disabled automatic reconnection never restarts returning audio")

        let approvalBackend = ControlledAudioCapture()
        let approvalPermissions = ControlledAudioPermissions()
        let approval = GameAudioCoordinator(backend: approvalBackend, permissions: approvalPermissions)
        approval.requestConnection(following: associatedVideoID)
        approvalBackend.onEvent?(.discovered(
            request: approvalBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(approval.model.state == .permissionRequired && approvalBackend.starts.isEmpty,
              "pending unified audio connection waits in an actionable permission state")
        approval.requestPermission()
        approvalPermissions.status = .authorized
        approvalPermissions.completion?(true)
        try await settle()
        check(approvalBackend.starts.count == 1,
              "microphone approval resumes the pending unified connection once")

        let explicitBackend = ControlledAudioCapture()
        let explicitPermissions = ControlledAudioPermissions()
        explicitPermissions.status = .authorized
        let explicit = GameAudioCoordinator(backend: explicitBackend, permissions: explicitPermissions)
        explicit.requestConnection(following: "unknown-video")
        explicitBackend.onEvent?(.discovered(
            request: explicitBackend.requests.last!,
            inputs: [duplicateA, duplicateB],
            outputName: "Speakers"
        ))
        try await settle()
        check(explicitBackend.starts.isEmpty && explicit.model.selectedInputID == nil,
              "ambiguous audio discovery never auto-starts an unrelated endpoint")
        explicit.selectInput(duplicateB.id)
        explicit.requestConnection(following: "unknown-video")
        check(explicitBackend.starts.count == 1 && explicitBackend.starts.last?.id == duplicateB.id,
              "valid explicit audio choice outranks automatic matching")

        let suiteName = "PlayPane.GameAudioCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let persistedBackend = ControlledAudioCapture()
        let persistedPermissions = ControlledAudioPermissions()
        persistedPermissions.status = .authorized
        let persisted = GameAudioCoordinator(backend: persistedBackend, permissions: persistedPermissions,
                                             userDefaults: defaults)
        check(persisted.model.volume == 0.5, "missing persisted game volume uses the 50 percent default")
        persisted.setVolume(0.73)
        let relaunched = GameAudioCoordinator(backend: ControlledAudioCapture(), permissions: persistedPermissions,
                                              userDefaults: defaults)
        check(relaunched.model.volume == 0.73, "fresh coordinator restores persisted game volume")
        defaults.set(original.id, forKey: GameAudioCoordinator.inputPreferenceKey)
        defaults.set(associatedVideoID, forKey: GameAudioCoordinator.videoDevicePreferenceKey)
        defaults.set(false, forKey: GameAudioCoordinator.automaticReconnectionPreferenceKey)
        let restoredBackend = ControlledAudioCapture()
        let restoredAudio = GameAudioCoordinator(backend: restoredBackend, permissions: persistedPermissions,
                                                 userDefaults: defaults)
        restoredAudio.requestConnection(following: associatedVideoID)
        restoredBackend.onEvent?(.discovered(
            request: restoredBackend.requests.last!,
            inputs: [identicalImpostor, original],
            outputName: "Speakers"
        ))
        try await settle()
        check(!restoredAudio.automaticReconnectionEnabled
              && restoredBackend.starts.count == 1 && restoredBackend.starts.last?.id == original.id,
              "fresh coordinator restores and starts only the exact saved audio input")

        let stagedLaunchBackend = ControlledAudioCapture()
        let stagedLaunchAudio = GameAudioCoordinator(backend: stagedLaunchBackend, permissions: persistedPermissions,
                                                     userDefaults: defaults)
        stagedLaunchAudio.requestConnection(following: nil)
        stagedLaunchBackend.onEvent?(.discovered(
            request: stagedLaunchBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(stagedLaunchBackend.starts.isEmpty && stagedLaunchAudio.model.selectedInputID == nil,
              "initial audio discovery waits until the saved video association is available")
        stagedLaunchAudio.requestConnection(following: associatedVideoID)
        stagedLaunchBackend.onEvent?(.discovered(
            request: stagedLaunchBackend.requests.last!,
            inputs: [original],
            outputName: "Speakers"
        ))
        try await settle()
        check(stagedLaunchBackend.starts.count == 1 && stagedLaunchBackend.starts.last?.id == original.id,
              "saved audio survives nil-first launch ordering and starts after video restoration")

        let missingSavedBackend = ControlledAudioCapture()
        let missingSavedAudio = GameAudioCoordinator(backend: missingSavedBackend, permissions: persistedPermissions,
                                                     userDefaults: defaults)
        missingSavedAudio.requestConnection(following: associatedVideoID)
        missingSavedBackend.onEvent?(.discovered(
            request: missingSavedBackend.requests.last!,
            inputs: [reenumerated],
            outputName: "Speakers"
        ))
        try await settle()
        check(missingSavedBackend.starts.isEmpty && missingSavedAudio.model.selectedInputID == nil
              && missingSavedAudio.statusText.contains("Saved capture audio input is not connected"),
              "a stale saved audio ID waits visibly instead of falling back after re-enumeration")
        defaults.set(4.0, forKey: GameAudioCoordinator.volumePreferenceKey)
        let clamped = GameAudioCoordinator(backend: ControlledAudioCapture(), permissions: persistedPermissions,
                                           userDefaults: defaults)
        check(clamped.model.volume == 1, "out-of-range persisted game volume is clamped")
        defaults.set("not-a-number", forKey: GameAudioCoordinator.volumePreferenceKey)
        let malformed = GameAudioCoordinator(backend: ControlledAudioCapture(), permissions: persistedPermissions,
                                             userDefaults: defaults)
        check(malformed.model.volume == 0.5, "malformed persisted game volume falls back to 50 percent")
    }

    static func waitForRequests(_ expected: Int, in backend: ControlledAudioCapture) async throws {
        for _ in 0..<20 {
            if backend.requests.count >= expected { return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func settle() async throws { try await Task.sleep(for: .milliseconds(30)) }
}

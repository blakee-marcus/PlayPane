@preconcurrency import AVFoundation
import Foundation

private final class SettingsCaptureWorker: CaptureWorking {
    let session = AVCaptureSession()
    var onEvent: (@Sendable (CaptureWorker.Event) -> Void)?
    var modeRequests: [String] = []
    var starts: [(id: String, mode: String?, generation: Int)] = []
    var stops = 0

    func discover() {}
    func requestModes(id: String) { modeRequests.append(id) }
    func start(id: String, modeDescriptorID: String?, generation: Int) {
        starts.append((id, modeDescriptorID, generation))
    }
    func stop() { stops += 1 }
}

private final class SettingsAudioBackend: GameAudioCapturing, @unchecked Sendable {
    var onEvent: (@Sendable (GameAudioEvent) -> Void)?
    var requests: [Int] = []
    var starts: [(id: String, generation: Int, muted: Bool, volume: Double)] = []
    var stops = 0

    func discover(request: Int) { requests.append(request) }
    func start(inputID: String, generation: Int, muted: Bool, volume: Double) {
        starts.append((inputID, generation, muted, volume))
    }
    func stop() { stops += 1 }
    func setMuted(_ value: Bool, generation: Int) {}
    func setVolume(_ volume: Double, muted: Bool, generation: Int) {}
}

@MainActor
private final class SettingsAudioPermissions: GameAudioPermissions {
    var status: GameAudioPermission = .authorized
    func request(_ completion: @escaping @Sendable (Bool) -> Void) { completion(true) }
}

@MainActor
private func checkSettings(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { print("FAIL: \(message)"); exit(1) }
    print("PASS: \(message)")
}

@main
struct UnifiedSettingsTests {
    @MainActor
    static func main() async throws {
        let suiteName = "PlayPane.UnifiedSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let captureWorker = SettingsCaptureWorker()
        let capture = CaptureCoordinator(worker: captureWorker, authorizationStatus: { .authorized }, userDefaults: defaults)
        let audioBackend = SettingsAudioBackend()
        let audio = GameAudioCoordinator(backend: audioBackend, permissions: SettingsAudioPermissions(), userDefaults: defaults)
        let settings = UnifiedSettingsController(userDefaults: defaults)
        let card = CaptureDeviceInfo(id: "usb", name: "Capture Card")
        let mode = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 60,
            maxFPS: 60,
            mediaSubtype: 0x32767579,
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let firstAudio = AudioInputInfo(id: "audio-a", name: "Capture Audio A", modelID: "a", isUSB: true)
        let secondAudio = AudioInputInfo(id: "audio-b", name: "Capture Audio B", modelID: "b", isUSB: true)

        capture.receive(.devices([card]))
        capture.receive(.modes(card.id, [mode]))
        capture.connect(to: card.id)
        capture.selectCaptureMode(mode.descriptorID)
        audio.followVideo(card.id)
        audioBackend.onEvent?(.discovered(
            request: audioBackend.requests.last!,
            inputs: [firstAudio, secondAudio],
            outputName: "System Default"
        ))
        try await Task.sleep(for: .milliseconds(30))
        audio.selectInput(firstAudio.id)
        audio.setVolume(0.64)

        settings.open(capture: capture, audio: audio)
        checkSettings(settings.isPresented, "settings open through the shared presentation controller")
        checkSettings(
            settings.draft == UnifiedSettingsDraft(
                captureDeviceID: card.id,
                captureModeDescriptorID: mode.descriptorID,
                audioInputID: firstAudio.id,
                automaticReconnection: true
            ),
            "opening snapshots active configuration into a separate pending draft"
        )

        let activeMode = capture.selectedModeDescriptorID
        let activeAudio = audio.model.selectedInputID
        settings.draft.captureModeDescriptorID = nil
        settings.draft.audioInputID = secondAudio.id
        settings.draft.automaticReconnection = false
        checkSettings(capture.selectedModeDescriptorID == activeMode && audio.model.selectedInputID == activeAudio,
                      "editing pending settings does not modify active configuration")
        settings.cancel()
        checkSettings(!settings.isPresented && capture.selectedModeDescriptorID == activeMode
                      && audio.model.selectedInputID == activeAudio,
                      "Cancel dismisses without changing active configuration")
        checkSettings(defaults.object(forKey: CaptureCoordinator.devicePreferenceKey) == nil
                      && defaults.object(forKey: GameAudioCoordinator.inputPreferenceKey) == nil
                      && defaults.object(forKey: CaptureCoordinator.automaticReconnectionPreferenceKey) == nil,
                      "Cancel does not persist pending capture preferences")

        settings.open(capture: capture, audio: audio)
        settings.draft.captureModeDescriptorID = nil
        settings.draft.audioInputID = secondAudio.id
        settings.draft.automaticReconnection = false
        let startsBeforeApply = captureWorker.starts.count
        checkSettings(settings.apply(capture: capture, audio: audio), "valid settings apply succeeds")
        checkSettings(!settings.isPresented && capture.selectedModeDescriptorID == nil
                      && audio.model.selectedInputID == secondAudio.id
                      && !capture.automaticReconnectionEnabled && !audio.automaticReconnectionEnabled,
                      "Apply updates relevant active settings and dismisses")
        checkSettings(captureWorker.starts.count == startsBeforeApply + 1,
                      "capture-affecting Apply restarts capture exactly once")
        checkSettings(audioBackend.starts.count == 1 && audioBackend.starts.last?.id == secondAudio.id
                      && audioBackend.starts.last?.volume == 0.64 && audio.model.volume == 0.64,
                      "Apply is one connection action that preserves game volume across a capture-mode change")
        checkSettings(defaults.string(forKey: CaptureCoordinator.devicePreferenceKey) == card.id
                      && defaults.object(forKey: CaptureCoordinator.modePreferenceKey) == nil
                      && defaults.string(forKey: GameAudioCoordinator.inputPreferenceKey) == secondAudio.id
                      && defaults.object(forKey: CaptureCoordinator.automaticReconnectionPreferenceKey) as? Bool == false,
                      "Apply persists only the validated active capture preferences")

        settings.open(capture: capture, audio: audio)
        let startsBeforeNoOp = captureWorker.starts.count
        let audioStopsBeforeNoOp = audioBackend.stops
        let audioStartsBeforeNoOp = audioBackend.starts.count
        checkSettings(settings.apply(capture: capture, audio: audio), "no-op Apply succeeds")
        checkSettings(captureWorker.starts.count == startsBeforeNoOp && audioBackend.stops == audioStopsBeforeNoOp
                      && audioBackend.starts.count == audioStartsBeforeNoOp,
                      "no-op Apply does not restart capture or audio")

        settings.open(capture: capture, audio: audio)
        settings.draft.captureModeDescriptorID = mode.descriptorID
        checkSettings(settings.apply(capture: capture, audio: audio)
                      && defaults.string(forKey: CaptureCoordinator.modePreferenceKey) == mode.descriptorID,
                      "Apply persists an explicitly selected advertised capture mode")

        settings.open(capture: capture, audio: audio)
        settings.draft.audioInputID = nil
        let stopsBeforeClearingAudio = audioBackend.stops
        checkSettings(settings.apply(capture: capture, audio: audio)
                      && audio.model.selectedInputID == nil
                      && audioBackend.stops == stopsBeforeClearingAudio + 1
                      && defaults.object(forKey: GameAudioCoordinator.inputPreferenceKey) == nil,
                      "Apply clears an explicit audio selection before removing its persisted preference")

        settings.open(capture: capture, audio: audio)
        settings.draft.captureModeDescriptorID = mode.descriptorID
        let stableDraft = settings.draft
        capture.receive(.diagnostics(capture.model.generation, "updated diagnostics"))
        capture.receive(.frame(capture.model.generation, "updated frame"))
        capture.receive(.modes(card.id, [mode]))
        checkSettings(settings.isPresented && settings.draft == stableDraft,
                      "frame, diagnostics, and mode publication keep settings presentation and draft stable")
        settings.cancel()

        let emptyCaptureWorker = SettingsCaptureWorker()
        let emptyCapture = CaptureCoordinator(worker: emptyCaptureWorker, authorizationStatus: { .authorized })
        let emptyAudioBackend = SettingsAudioBackend()
        let emptyAudio = GameAudioCoordinator(backend: emptyAudioBackend, permissions: SettingsAudioPermissions())
        let emptySettings = UnifiedSettingsController()
        emptySettings.open(capture: emptyCapture, audio: emptyAudio)
        checkSettings(emptySettings.draft.captureDeviceID.isEmpty && emptySettings.availableModes(capture: emptyCapture).isEmpty,
                      "settings remain usable with no capture device")
        checkSettings(emptySettings.apply(capture: emptyCapture, audio: emptyAudio)
                      && emptyCaptureWorker.starts.isEmpty && !emptySettings.isPresented,
                      "no-device Apply is a valid no-op and dismisses")

        settings.open(capture: capture, audio: audio)
        settings.draft.captureDeviceID = "missing-device"
        checkSettings(!settings.apply(capture: capture, audio: audio) && settings.isPresented
                      && settings.validationMessage != nil
                      && defaults.string(forKey: CaptureCoordinator.devicePreferenceKey) == card.id,
                      "invalid Apply preserves active configuration and keeps settings open")
    }
}

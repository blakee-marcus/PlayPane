import SwiftUI

struct UnifiedSettingsDraft: Equatable, Sendable {
    var captureDeviceID: String
    var captureModeDescriptorID: String?
    var audioInputID: String?
    var automaticReconnection: Bool
}

@MainActor
final class UnifiedSettingsController: ObservableObject {
    @Published var isPresented = false
    @Published var draft = UnifiedSettingsDraft(
        captureDeviceID: "",
        captureModeDescriptorID: nil,
        audioInputID: nil,
        automaticReconnection: true
    )
    @Published private(set) var validationMessage: String?
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func open(capture: CaptureCoordinator, audio: GameAudioCoordinator) {
        let deviceID = capture.devices.contains(where: { $0.id == capture.selectedID })
            ? capture.selectedID
            : ""
        draft = UnifiedSettingsDraft(
            captureDeviceID: deviceID,
            captureModeDescriptorID: deviceID.isEmpty ? nil : capture.selectedModeDescriptorID,
            audioInputID: audio.inputs.contains(where: { $0.id == audio.model.selectedInputID })
                ? audio.model.selectedInputID
                : nil,
            automaticReconnection: capture.automaticReconnectionEnabled
                && audio.automaticReconnectionEnabled
        )
        validationMessage = nil
        if !deviceID.isEmpty { capture.requestModes(for: deviceID) }
        isPresented = true
    }

    func cancel() {
        validationMessage = nil
        isPresented = false
    }

    func availableModes(capture: CaptureCoordinator) -> [VideoMode] {
        capture.modes(for: draft.captureDeviceID)
    }

    @discardableResult
    func apply(capture: CaptureCoordinator, audio: GameAudioCoordinator) -> Bool {
        validationMessage = validate(capture: capture, audio: audio)
        guard validationMessage == nil else { return false }

        capture.setAutomaticReconnection(draft.automaticReconnection)
        audio.setAutomaticReconnection(draft.automaticReconnection)

        let previousVideoID = capture.selectedID
        if let message = capture.applyConfiguration(
            deviceID: draft.captureDeviceID,
            modeDescriptorID: draft.captureModeDescriptorID
        ) {
            validationMessage = message
            return false
        }
        if capture.selectedID != previousVideoID {
            audio.followVideo(capture.selectedID.isEmpty ? nil : capture.selectedID)
        }

        if let inputID = draft.audioInputID {
            if inputID != audio.model.selectedInputID {
                audio.selectInput(inputID)
            }
            if !capture.selectedID.isEmpty {
                audio.requestConnection(following: capture.selectedID)
            }
        } else {
            audio.clearInputSelection()
        }

        persistValidatedDraft()

        validationMessage = nil
        isPresented = false
        return true
    }

    private func persistValidatedDraft() {
        if draft.captureDeviceID.isEmpty {
            userDefaults.removeObject(forKey: CaptureCoordinator.devicePreferenceKey)
        } else {
            userDefaults.set(draft.captureDeviceID, forKey: CaptureCoordinator.devicePreferenceKey)
        }
        if let modeID = draft.captureModeDescriptorID {
            userDefaults.set(modeID, forKey: CaptureCoordinator.modePreferenceKey)
        } else {
            userDefaults.removeObject(forKey: CaptureCoordinator.modePreferenceKey)
        }
        if let inputID = draft.audioInputID {
            userDefaults.set(inputID, forKey: GameAudioCoordinator.inputPreferenceKey)
        } else {
            userDefaults.removeObject(forKey: GameAudioCoordinator.inputPreferenceKey)
        }
        userDefaults.set(draft.automaticReconnection, forKey: CaptureCoordinator.automaticReconnectionPreferenceKey)
    }

    private func validate(capture: CaptureCoordinator, audio: GameAudioCoordinator) -> String? {
        if !draft.captureDeviceID.isEmpty {
            guard capture.devices.contains(where: { $0.id == draft.captureDeviceID }) else {
                return "The selected capture device is no longer connected."
            }
            if let modeID = draft.captureModeDescriptorID,
               !capture.modes(for: draft.captureDeviceID).contains(where: { $0.descriptorID == modeID }) {
                return "The selected capture mode is no longer advertised."
            }
        } else if draft.captureModeDescriptorID != nil {
            return "Choose a capture device before choosing a capture mode."
        }
        if let audioInputID = draft.audioInputID,
           !audio.inputs.contains(where: { $0.id == audioInputID }) {
            return "The selected capture audio input is no longer connected."
        }
        return nil
    }
}

struct UnifiedSettingsView: View {
    @ObservedObject var settings: UnifiedSettingsController
    @ObservedObject var capture: CaptureCoordinator
    @ObservedObject var audio: GameAudioCoordinator

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Video") {
                    Picker("Capture device", selection: $settings.draft.captureDeviceID) {
                        if capture.devices.isEmpty {
                            Text("No capture device connected").tag("")
                        }
                        ForEach(capture.devices) { device in
                            Text(device.name).tag(device.id)
                        }
                    }
                    .disabled(capture.devices.isEmpty)

                    Picker("Requested capture mode", selection: $settings.draft.captureModeDescriptorID) {
                        Text("Automatic (Recommended)").tag(nil as String?)
                        ForEach(settings.availableModes(capture: capture), id: \.descriptorID) { mode in
                            Text(mode.menuLabel).tag(Optional(mode.descriptorID))
                        }
                    }
                    .disabled(settings.draft.captureDeviceID.isEmpty)

                    HStack {
                        Button("Scan Again") { capture.refresh() }
                        Button("Reconnect") { capture.reconnect() }
                            .disabled(capture.devices.isEmpty)
                    }
                }

                Section("Audio") {
                    Picker("Capture audio input", selection: $settings.draft.audioInputID) {
                        Text("No audio input selected").tag(nil as String?)
                        ForEach(audio.inputs) { input in
                            Text(input.name).tag(Optional(input.id))
                        }
                    }
                    .disabled(audio.inputs.isEmpty || settings.draft.captureDeviceID.isEmpty)
                    LabeledContent("Playback", value: audio.outputName)
                    Toggle("Mute game audio", isOn: Binding(
                        get: { audio.model.isMuted },
                        set: { audio.setMuted($0) }
                    ))
                    Slider(
                        value: Binding(get: { audio.model.volume }, set: { audio.setVolume($0) }),
                        in: 0...1,
                        step: 0.01
                    ) {
                        Text("Game volume")
                    } minimumValueLabel: {
                        Text("0%")
                    } maximumValueLabel: {
                        Text("100%")
                    }
                    .accessibilityLabel("Game volume")
                    .accessibilityValue(audio.volumePercentage)
                    Text(audio.volumePercentage)
                        .monospacedDigit()
                        .accessibilityHidden(true)
                    HStack {
                        if audio.model.state == .permissionRequired {
                            Button("Allow Capture Audio…") { audio.requestPermission() }
                        }
                        Button("Stop Audio") { audio.stop() }.disabled(!audio.isActive)
                        Button("Scan Audio Inputs") { audio.refresh() }
                    }
                }

                Section("Recovery") {
                    Toggle("Automatically reconnect video and audio", isOn: $settings.draft.automaticReconnection)
                }

                Section("Capture Status") {
                    LabeledContent("Video", value: captureStatus)
                    LabeledContent("Audio", value: audio.statusText)
                    LabeledContent(
                        "Detected signal",
                        value: capture.frameDescription.isEmpty ? "Pending or unavailable" : capture.frameDescription
                    )
                }

                Section("Capture Diagnostics") {
                    Text("Requested mode, post-start readback, and delivered source PTS cadence are separate evidence. Source PTS cadence is not display FPS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ScrollView {
                        Text(capture.diagnostics)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 96, maxHeight: 170)
                }

                if let validationMessage = settings.validationMessage {
                    Text(validationMessage)
                        .foregroundStyle(.red)
                        .accessibilityLabel("Settings error: \(validationMessage)")
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel") { settings.cancel() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") { settings.apply(capture: capture, audio: audio) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 620, height: 650)
        .onChange(of: settings.draft.captureDeviceID) { _, deviceID in
            settings.draft.captureModeDescriptorID = nil
            if !deviceID.isEmpty { capture.requestModes(for: deviceID) }
        }
    }

    private var captureStatus: String {
        switch capture.state {
        case .noDevice: "No capture device"
        case .permissionRequired: "Camera permission required"
        case .permissionDenied: "Camera permission denied"
        case .ready: "Ready"
        case .connecting: "Connecting"
        case .playing: "Receiving video"
        case .noSignal: "No recent video frames"
        case .disconnected: "Capture device disconnected"
        case .failed(let reason): reason
        }
    }
}

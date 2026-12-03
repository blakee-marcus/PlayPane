@preconcurrency import AVFoundation
import Combine
import Foundation

enum GameAudioEvent: Sendable {
    case discovered(request: Int, inputs: [AudioInputInfo], outputName: String)
    case samples(generation: Int, description: String)
    case failed(generation: Int, message: String)
    case hardwareChanged
}

protocol GameAudioCapturing: AnyObject, Sendable {
    var onEvent: (@Sendable (GameAudioEvent) -> Void)? { get set }
    func discover(request: Int)
    func start(inputID: String, generation: Int, muted: Bool, volume: Double)
    func stop()
    func setMuted(_ value: Bool, generation: Int)
    func setVolume(_ volume: Double, muted: Bool, generation: Int)
}

enum GameAudioPermission { case notDetermined, denied, authorized }

@MainActor
protocol GameAudioPermissions: AnyObject {
    var status: GameAudioPermission { get }
    func request(_ completion: @escaping @Sendable (Bool) -> Void)
}

@MainActor
final class GameAudioCoordinator: ObservableObject {
    static let volumePreferenceKey = "gameAudioVolume"
    static let inputPreferenceKey = "captureAudioInputID"
    static let videoDevicePreferenceKey = "captureDeviceID"
    static let automaticReconnectionPreferenceKey = "automaticCaptureReconnection"
    @Published private(set) var model: GameAudioModel
    @Published private(set) var inputs: [AudioInputInfo] = []
    @Published private(set) var outputName = "System Default"
    @Published private(set) var sampleDescription = ""
    @Published private(set) var automaticReconnectionEnabled = true
    @Published var showHelp = false
    private let backend: any GameAudioCapturing
    private let permissions: any GameAudioPermissions
    private let userDefaults: UserDefaults
    private var discoveryRequest = 0
    private var permissionRequest = 0
    private var permissionPending = false
    private var connectionPending = false
    private var connectionPermissionPending = false
    private var preferredInputID: String?
    private var preferredInputSignature: (name: String, modelID: String)?
    private var persistedVideoID: String?
    private var restoringPersistedInput = false
    private var automaticRecoveryRequested = false
    private var recoveryVideoID: String?
    private var automaticRecoveryAttempts = 0
    private let maximumAutomaticRecoveryAttempts = 3
    private let automaticRetryDelay: Duration
    private var retryTask: Task<Void, Never>?

    init(backend: any GameAudioCapturing, permissions: any GameAudioPermissions,
         automaticRetryDelay: Duration = .seconds(1), userDefaults: UserDefaults = .standard) {
        self.backend = backend
        self.permissions = permissions
        self.automaticRetryDelay = automaticRetryDelay
        self.userDefaults = userDefaults
        self.model = GameAudioModel(volume: Self.persistedVolume(in: userDefaults))
        self.preferredInputID = Self.persistedInputID(in: userDefaults)
        self.persistedVideoID = Self.persistedVideoID(in: userDefaults)
        self.restoringPersistedInput = self.preferredInputID != nil && self.persistedVideoID != nil
        self.automaticReconnectionEnabled = Self.persistedAutomaticReconnection(in: userDefaults)
        backend.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.receive(event) }
        }
    }

    convenience init() {
        self.init(backend: GameAudioCaptureWorker(), permissions: NativeGameAudioPermissions())
    }

    var isActive: Bool {
        switch model.state {
        case .connecting, .playing, .muted: true
        default: false
        }
    }

    var volumePercentage: String { "\(Int((model.volume * 100).rounded()))%" }

    var needsAttention: Bool {
        switch model.state {
        case .permissionRequired, .permissionDenied, .disconnected, .failed: true
        default: false
        }
    }

    var statusText: String {
        switch model.state {
        case .unavailable:
            if model.videoID == nil { "Connect video before enabling game audio" }
            else if preferredInputID != nil { "Saved capture audio input is not connected. Connect it or choose another input in Settings." }
            else { "Choose a USB capture audio input" }
        case .ready: "Game audio is ready to start"
        case .permissionRequired: "Microphone access is required for capture-card audio"
        case .permissionDenied: "Microphone access is off. Enable PlayPane in Privacy & Security → Microphone."
        case .connecting: "Waiting for capture-card audio samples…"
        case .playing: "Monitoring game audio"
        case .muted: "Game audio is muted"
        case .disconnected: automaticRecoveryRequested
            ? "USB audio disconnected. Waiting for the selected source to return…"
            : "USB audio disconnected. Scan again and reconnect audio."
        case .failed(let reason): reason
        }
    }

    func followVideo(_ id: String?) {
        guard model.videoID != id || discoveryRequest == 0 else { return }
        let preservesInterruptedSource: Bool
        if automaticRecoveryRequested, let recoveryVideoID {
            preservesInterruptedSource = (id == nil && model.videoID == recoveryVideoID)
                || (model.videoID == nil && id == recoveryVideoID)
        } else {
            preservesInterruptedSource = false
        }
        let preservesPersistedSource = restoringPersistedInput && (id == nil || id == persistedVideoID)
        if !preservesInterruptedSource && !preservesPersistedSource {
            preferredInputID = nil
            preferredInputSignature = nil
            persistedVideoID = nil
            restoringPersistedInput = false
            automaticRecoveryRequested = false
            recoveryVideoID = nil
            automaticRecoveryAttempts = 0
        }
        retryTask?.cancel()
        retryTask = nil
        permissionRequest += 1
        model.followVideo(id)
        sampleDescription = ""
        backend.stop()
        refresh()
    }

    func requestConnection(following id: String?) {
        connectionPending = true
        if id != nil { connectionPermissionPending = true }
        if model.videoID != id || discoveryRequest == 0 {
            followVideo(id)
        } else if model.selectedInputID != nil {
            start()
        } else if id != nil {
            refresh()
        }
    }

    func refresh() {
        discoveryRequest += 1
        backend.discover(request: discoveryRequest)
    }

    func selectInput(_ id: String) {
        let wasSelected = model.selectedInputID == id
        let oldGeneration = model.generation
        model.select(id, from: inputs)
        if model.selectedInputID == id, let input = inputs.first(where: { $0.id == id }) {
            remember(input)
            restoringPersistedInput = false
            if !wasSelected {
                automaticRecoveryRequested = false
                recoveryVideoID = nil
                automaticRecoveryAttempts = 0
                retryTask?.cancel()
                retryTask = nil
            }
        }
        if model.generation != oldGeneration {
            permissionRequest += 1
            sampleDescription = ""
            backend.stop()
        }
    }

    func clearInputSelection() {
        guard model.selectedInputID != nil else { return }
        model.clearSelection()
        preferredInputID = nil
        preferredInputSignature = nil
        persistedVideoID = nil
        restoringPersistedInput = false
        connectionPending = false
        connectionPermissionPending = false
        automaticRecoveryRequested = false
        recoveryVideoID = nil
        automaticRecoveryAttempts = 0
        retryTask?.cancel()
        retryTask = nil
        permissionRequest += 1
        sampleDescription = ""
        backend.stop()
    }

    func setAutomaticReconnection(_ enabled: Bool) {
        guard automaticReconnectionEnabled != enabled else { return }
        automaticReconnectionEnabled = enabled
        if !enabled {
            automaticRecoveryRequested = false
            recoveryVideoID = nil
            automaticRecoveryAttempts = 0
            retryTask?.cancel()
            retryTask = nil
        } else if isActive {
            automaticRecoveryRequested = true
            recoveryVideoID = model.videoID
        }
    }

    func start() { start(recovering: false) }

    private func start(recovering: Bool) {
        guard !permissionPending, model.videoID != nil, let inputID = model.selectedInputID,
              inputs.contains(where: { $0.id == inputID && $0.isUSB }) else { return }
        switch permissions.status {
        case .notDetermined:
            model.invalidate(to: .permissionRequired)
            showHelp = true
        case .denied:
            model.invalidate(to: .permissionDenied)
            backend.stop()
            showHelp = true
        case .authorized:
            if model.state == .permissionDenied || model.state == .permissionRequired { model.invalidate(to: .ready) }
            guard let generation = model.begin() else { return }
            connectionPending = false
            connectionPermissionPending = false
            retryTask?.cancel()
            retryTask = nil
            if recovering {
                automaticRecoveryAttempts += 1
            } else if automaticReconnectionEnabled {
                automaticRecoveryRequested = true
                recoveryVideoID = model.videoID
                automaticRecoveryAttempts = 0
            } else {
                automaticRecoveryRequested = false
                recoveryVideoID = nil
                automaticRecoveryAttempts = 0
            }
            sampleDescription = ""
            backend.start(inputID: inputID, generation: generation, muted: model.isMuted, volume: model.volume)
        }
    }

    func requestPermission() {
        guard !permissionPending, model.videoID != nil, model.selectedInputID != nil else { return }
        guard permissions.status == .notDetermined else { start(); return }
        permissionPending = true
        permissionRequest += 1
        let request = permissionRequest
        permissions.request { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.permissionPending = false
                guard request == self.permissionRequest else { return }
                if granted {
                    self.model.invalidate(to: .ready)
                    self.start()
                } else {
                    self.model.invalidate(to: .permissionDenied)
                    self.backend.stop()
                }
            }
        }
    }

    func stop() {
        connectionPending = false
        connectionPermissionPending = false
        automaticRecoveryRequested = false
        recoveryVideoID = nil
        automaticRecoveryAttempts = 0
        retryTask?.cancel()
        retryTask = nil
        permissionRequest += 1
        model.invalidate(to: model.selectedInputID == nil ? .unavailable : .ready)
        sampleDescription = ""
        backend.stop()
    }

    func setMuted(_ value: Bool) {
        guard model.isMuted != value else { return }
        model.setMuted(value)
        backend.setMuted(value, generation: model.generation)
    }

    func setVolume(_ value: Double) {
        let normalized = GameAudioModel.normalizedVolume(value)
        guard model.volume != normalized else { return }
        model.setVolume(normalized)
        userDefaults.set(normalized, forKey: Self.volumePreferenceKey)
        backend.setVolume(normalized, muted: model.isMuted, generation: model.generation)
    }

    private static func persistedVolume(in defaults: UserDefaults) -> Double {
        guard let object = defaults.object(forKey: volumePreferenceKey), !(object is Bool),
              let number = object as? NSNumber, number.doubleValue.isFinite else { return 0.5 }
        return GameAudioModel.normalizedVolume(number.doubleValue)
    }

    private static func persistedInputID(in defaults: UserDefaults) -> String? {
        guard let value = defaults.object(forKey: inputPreferenceKey) as? String, !value.isEmpty else { return nil }
        return value
    }

    private static func persistedVideoID(in defaults: UserDefaults) -> String? {
        guard let value = defaults.object(forKey: videoDevicePreferenceKey) as? String, !value.isEmpty else { return nil }
        return value
    }

    private static func persistedAutomaticReconnection(in defaults: UserDefaults) -> Bool {
        guard let value = defaults.object(forKey: automaticReconnectionPreferenceKey) as? Bool else { return true }
        return value
    }

    private func receive(_ event: GameAudioEvent) {
        switch event {
        case .discovered(let request, let found, let output):
            guard request == discoveryRequest else { return }
            inputs = found.filter(\.isUSB)
            outputName = output
            let oldGeneration = model.generation
            model.reconcile(inputs)
            if model.generation != oldGeneration {
                permissionRequest += 1
                sampleDescription = ""
                backend.stop()
            }
            if model.selectedInputID == nil {
                if let preferred = preferredInput(in: inputs) {
                    // Explicit source choice outranks automatic matching. Retain
                    // it across audio-only USB loss and device re-enumeration.
                    model.select(preferred.id, from: inputs)
                    if model.selectedInputID == preferred.id {
                        remember(preferred)
                        restoringPersistedInput = false
                    }
                } else if preferredInputID == nil, preferredInputSignature == nil,
                          let videoID = model.videoID,
                          let match = AudioEndpointMatcher.match(videoID: videoID, inputs: inputs) {
                    model.select(match, from: inputs)
                    if let input = inputs.first(where: { $0.id == match }) { remember(input) }
                }
            }
            if connectionPending, model.selectedInputID != nil {
                start()
                if connectionPermissionPending, model.state == .permissionRequired {
                    requestPermission()
                }
            }
            if automaticReconnectionEnabled && automaticRecoveryRequested && canAttemptAutomaticRecovery {
                if automaticRecoveryAttempts < maximumAutomaticRecoveryAttempts {
                    start(recovering: true)
                } else {
                    model.invalidate(to: .failed("Automatic audio recovery stopped after 3 attempts. Check the capture card or USB hub, then start game audio again."))
                }
            }
        case .samples(let generation, let description):
            guard generation == model.generation, model.selectedInputID != nil else { return }
            if model.state != .playing && model.state != .muted { model.receivedSamples(generation: generation) }
            automaticRecoveryAttempts = 0
            retryTask?.cancel()
            retryTask = nil
            if sampleDescription != description { sampleDescription = description }
        case .failed(let generation, let message):
            guard generation == model.generation else { return }
            if automaticReconnectionEnabled && automaticRecoveryRequested && automaticRecoveryAttempts >= maximumAutomaticRecoveryAttempts {
                model.invalidate(to: .failed("Automatic audio recovery stopped after 3 attempts. Check the capture card or USB hub, then start game audio again."))
            } else {
                model.invalidate(to: .failed(message))
            }
            sampleDescription = ""
            backend.stop()
            if automaticReconnectionEnabled && automaticRecoveryRequested && automaticRecoveryAttempts < maximumAutomaticRecoveryAttempts {
                scheduleAutomaticRetry()
            }
        case .hardwareChanged: refresh()
        }
    }

    private var canAttemptAutomaticRecovery: Bool {
        switch model.state {
        case .ready, .failed: true
        default: false
        }
    }

    private func scheduleAutomaticRetry() {
        retryTask?.cancel()
        let delay = automaticRetryDelay
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.automaticReconnectionEnabled,
                  self.automaticRecoveryRequested else { return }
            self.retryTask = nil
            self.refresh()
        }
    }

    private func remember(_ input: AudioInputInfo) {
        preferredInputID = input.id
        preferredInputSignature = (input.name, input.modelID)
    }

    private func preferredInput(in available: [AudioInputInfo]) -> AudioInputInfo? {
        if let preferredInputID, let exact = available.first(where: { $0.id == preferredInputID && $0.isUSB }) {
            return exact
        }
        guard let signature = preferredInputSignature, let videoID = model.videoID,
              let matchedID = AudioEndpointMatcher.match(videoID: videoID, inputs: available),
              let matched = available.first(where: { $0.id == matchedID }),
              matched.name == signature.name, matched.modelID == signature.modelID else { return nil }
        return matched
    }
}

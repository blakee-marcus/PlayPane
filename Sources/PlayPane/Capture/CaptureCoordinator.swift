@preconcurrency import AVFoundation
import CoreAudio
import Foundation
import Combine

struct CaptureDeviceInfo: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

protocol CaptureWorking: AnyObject {
    var session: AVCaptureSession { get }
    var onEvent: (@Sendable (CaptureWorker.Event) -> Void)? { get set }
    func discover()
    func requestModes(id: String)
    func start(id: String, modeDescriptorID: String?, generation: Int)
    func stop()
}

protocol VideoFrameDurationConfigurable: AnyObject {
    var isVideoMinFrameDurationSupported: Bool { get }
    var isVideoMaxFrameDurationSupported: Bool { get }
    var videoMinFrameDuration: CMTime { get set }
    var videoMaxFrameDuration: CMTime { get set }
}

extension AVCaptureConnection: VideoFrameDurationConfigurable {}

@MainActor
final class CaptureCoordinator: ObservableObject {
    static let devicePreferenceKey = "captureDeviceID"
    static let modePreferenceKey = "captureModeDescriptorID"
    static let automaticReconnectionPreferenceKey = "automaticCaptureReconnection"
    @Published private(set) var model = CaptureModel()
    @Published private(set) var devices: [CaptureDeviceInfo] = []
    @Published private(set) var selectedID = ""
    @Published private(set) var availableModes: [VideoMode] = []
    @Published private(set) var discoveredModes: [String: [VideoMode]] = [:]
    @Published private(set) var selectedModeDescriptorID: String?
    @Published private(set) var frameDescription = ""
    @Published private(set) var diagnostics = "No capture measurements yet."
    @Published private(set) var automaticReconnectionEnabled = true
    private var requestedID: String?
    private var automaticRetries = 0
    private var permissionRequestPending = false
    private var bootstrapped = false
    private var requiresModeChoice = false
    private var requestedModeIDs: Set<String> = []
    private var launchRestorationPending = false
    private var awaitingModeValidation = false
    private let worker: any CaptureWorking
    private let authorizationStatus: () -> AVAuthorizationStatus
    private let requestAccess: (@escaping @Sendable (Bool) -> Void) -> Void
    var state: CaptureState { model.state }
    var session: AVCaptureSession { worker.session }

    init(worker: any CaptureWorking = CaptureWorker(),
         authorizationStatus: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         requestAccess: @escaping (@escaping @Sendable (Bool) -> Void) -> Void = {
             AVCaptureDevice.requestAccess(for: .video, completionHandler: $0)
         },
         userDefaults: UserDefaults = .standard) {
        self.worker = worker
        self.authorizationStatus = authorizationStatus
        self.requestAccess = requestAccess
        if let deviceID = Self.persistedIdentifier(forKey: Self.devicePreferenceKey, in: userDefaults) {
            selectedID = deviceID
            requestedID = deviceID
            selectedModeDescriptorID = Self.persistedIdentifier(forKey: Self.modePreferenceKey, in: userDefaults)
            launchRestorationPending = true
        }
        automaticReconnectionEnabled = Self.persistedAutomaticReconnection(in: userDefaults)
        worker.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in self?.receive(event) }
        }
    }

    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        refresh()
    }

    func refresh() { worker.discover() }

    func connect(to id: String? = nil) {
        if let id {
            selectedID = id
            launchRestorationPending = false
            awaitingModeValidation = false
            automaticRetries = 0
        }
        if !selectedID.isEmpty { requestedID = selectedID }
        guard !permissionRequestPending else { return }
        switch authorizationStatus() {
        case .notDetermined:
            model.reset(to: .permissionRequired)
            requestPermission()
        case .denied, .restricted:
            model.reset(to: .permissionDenied)
            worker.stop()
        case .authorized:
            guard devices.contains(where: { $0.id == selectedID }) else {
                model.reset(to: .noDevice)
                worker.stop()
                return
            }
            let oldGeneration = model.generation
            let generation = model.connect(to: selectedID)
            guard generation != oldGeneration else { return }
            frameDescription = ""
            diagnostics = "Waiting for capture measurements…"
            requestModes(for: selectedID)
            worker.start(id: selectedID, modeDescriptorID: selectedModeDescriptorID, generation: generation)
        @unknown default:
            model.reset(to: .failed("Unknown camera authorization state."))
        }
    }

    func selectCaptureMode(_ descriptorID: String?) {
        guard descriptorID != selectedModeDescriptorID else { return }
        selectedModeDescriptorID = descriptorID
        launchRestorationPending = false
        awaitingModeValidation = false
        requiresModeChoice = false
        automaticRetries = 0
        guard !selectedID.isEmpty, devices.contains(where: { $0.id == selectedID }) else { return }
        let generation = model.restart(to: selectedID)
        frameDescription = ""
        diagnostics = "Waiting for capture measurements…"
        worker.start(id: selectedID, modeDescriptorID: descriptorID, generation: generation)
    }

    func requestModes(for deviceID: String) {
        guard !deviceID.isEmpty, !requestedModeIDs.contains(deviceID) else { return }
        requestedModeIDs.insert(deviceID)
        worker.requestModes(id: deviceID)
    }

    func modes(for deviceID: String) -> [VideoMode] {
        discoveredModes[deviceID] ?? []
    }

    func setAutomaticReconnection(_ enabled: Bool) {
        automaticReconnectionEnabled = enabled
        if !enabled { automaticRetries = 0 }
    }

    func applyConfiguration(deviceID: String, modeDescriptorID: String?) -> String? {
        guard !deviceID.isEmpty else { return nil }
        guard devices.contains(where: { $0.id == deviceID }) else {
            return "The selected capture device is no longer connected."
        }
        if let modeDescriptorID,
           !modes(for: deviceID).contains(where: { $0.descriptorID == modeDescriptorID }) {
            return "The selected capture mode is no longer advertised."
        }

        let deviceChanged = selectedID != deviceID
        let modeChanged = selectedModeDescriptorID != modeDescriptorID
        guard deviceChanged || modeChanged else { return nil }

        selectedID = deviceID
        requestedID = deviceID
        selectedModeDescriptorID = modeDescriptorID
        launchRestorationPending = false
        awaitingModeValidation = false
        requiresModeChoice = false
        automaticRetries = 0
        requestModes(for: deviceID)
        if deviceChanged {
            connect(to: deviceID)
        } else {
            let generation = model.restart(to: deviceID)
            frameDescription = ""
            diagnostics = "Waiting for capture measurements…"
            worker.start(id: deviceID, modeDescriptorID: modeDescriptorID, generation: generation)
        }
        return nil
    }

    var captureModeDetails: String {
        guard !availableModes.isEmpty else { return "Advertised capture modes: unavailable." }
        return "Advertised capture modes:\n" + availableModes.map { $0.descriptor }.joined(separator: "\n")
    }

    func requestPermission() {
        guard !permissionRequestPending else { return }
        permissionRequestPending = true
        requestAccess { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.permissionRequestPending = false
                if granted {
                    self.model.reset(to: .ready)
                    self.connect()
                } else {
                    self.model.reset(to: .permissionDenied)
                }
            }
        }
    }

    func reconnect() {
        automaticRetries = 0
        model.reset(to: .ready)
        connect()
    }

    func receive(_ event: CaptureWorker.Event) {
        switch event {
        case .devices(let found):
            requestedModeIDs.formIntersection(Set(found.map(\.id)))
            if devices != found { devices = found }
            if let requestedID, !found.contains(where: { $0.id == requestedID }) {
                if model.state != .disconnected {
                    model.reset(to: .disconnected)
                    frameDescription = ""
                    diagnostics = "Capture card disconnected."
                    worker.stop()
                }
                return
            }
            if launchRestorationPending, let requestedID,
               found.contains(where: { $0.id == requestedID }) {
                selectedID = requestedID
                if selectedModeDescriptorID != nil {
                    awaitingModeValidation = true
                    model.reset(to: .ready)
                    diagnostics = "Validating the saved capture mode against the connected device…"
                    requestModes(for: requestedID)
                } else {
                    launchRestorationPending = false
                    connect()
                }
                return
            }
            if model.state == .disconnected, automaticReconnectionEnabled, let requestedID {
                selectedID = requestedID
                connect()
                return
            }
            if case .failed = model.state, let requestedID {
                guard automaticReconnectionEnabled, !requiresModeChoice, automaticRetries < 3 else { return }
                automaticRetries += 1
                selectedID = requestedID
                connect()
                return
            }
            if requestedID == nil && !found.contains(where: { $0.id == selectedID }) {
                selectedID = found.count == 1 ? found[0].id : ""
                if !selectedID.isEmpty {
                    connect(to: selectedID)
                    return
                }
            }
            if !selectedID.isEmpty, found.contains(where: { $0.id == selectedID }) { requestModes(for: selectedID) }
            if model.selectedID == nil {
                switch authorizationStatus() {
                case .denied, .restricted: model.reset(to: .permissionDenied)
                case .notDetermined: model.reset(to: found.isEmpty ? .noDevice : .permissionRequired)
                default: model.reset(to: found.isEmpty ? .noDevice : .ready)
                }
            }
        case .modes(let deviceID, let modes):
            let newModes = VideoMode.selectableModes(from: modes)
            let newIDs = newModes.map(\.descriptorID)
            if discoveredModes[deviceID]?.map(\.descriptorID) != newIDs {
                discoveredModes[deviceID] = newModes
            }
            guard deviceID == selectedID else { return }
            if availableModes.map(\.descriptorID) != newIDs {
                availableModes = newModes
                if !awaitingModeValidation, let descriptorID = selectedModeDescriptorID,
                   !newModes.contains(where: { $0.descriptorID == descriptorID }) {
                    requiresModeChoice = true
                    model.reset(to: .failed("The selected capture mode is no longer advertised. Choose Automatic or another mode in Settings."))
                    frameDescription = ""
                    worker.stop()
                }
            }
            if awaitingModeValidation {
                guard let descriptorID = selectedModeDescriptorID,
                      newModes.contains(where: { $0.descriptorID == descriptorID }) else {
                    launchRestorationPending = false
                    awaitingModeValidation = false
                    requiresModeChoice = true
                    model.reset(to: .failed("The selected capture mode is no longer advertised. Choose Automatic or another mode in Settings."))
                    frameDescription = ""
                    worker.stop()
                    return
                }
                launchRestorationPending = false
                awaitingModeValidation = false
                connect()
            }
        case .frame(let generation, let description):
            guard generation == model.generation else { return }
            automaticRetries = 0
            if !model.state.isPlaying { model.receivedFrame(generation: generation) }
            if frameDescription != description { frameDescription = description }
        case .stalled(let generation):
            guard generation == model.generation else { return }
            if case .noSignal = model.state { return }
            model.stalled(generation: generation)
        case .diagnostics(let generation, let summary):
            guard generation == model.generation else { return }
            diagnostics = summary
        case .modeUnavailable(let generation, let message):
            guard generation == model.generation else { return }
            requiresModeChoice = true
            model.reset(to: .failed(message))
            frameDescription = ""
            worker.stop()
        case .failure(let generation, let message):
            guard generation == model.generation else { return }
            model.reset(to: .failed(message))
            frameDescription = ""
            worker.stop()
        }
    }

    private static func persistedIdentifier(forKey key: String, in defaults: UserDefaults) -> String? {
        guard let value = defaults.object(forKey: key) as? String, !value.isEmpty else { return nil }
        return value
    }

    private static func persistedAutomaticReconnection(in defaults: UserDefaults) -> Bool {
        guard let value = defaults.object(forKey: automaticReconnectionPreferenceKey) as? Bool else { return true }
        return value
    }
}

/// All mutable capture objects below are confined to queue, including delegate callbacks.
/// The immutable session reference is also used by the main-thread preview layer.
final class CaptureWorker: NSObject, CaptureWorking, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case devices([CaptureDeviceInfo])
        case modes(String, [VideoMode])
        case frame(Int, String)
        case stalled(Int)
        case diagnostics(Int, String)
        case modeUnavailable(Int, String)
        case failure(Int, String)
    }
    private enum ModeError: LocalizedError {
        case unavailable

        var errorDescription: String? {
            "The selected capture mode is no longer advertised. Choose Automatic or another mode in Settings."
        }
    }
    let session = AVCaptureSession()
    var onEvent: (@Sendable (Event) -> Void)?
    private let queue = DispatchQueue(label: "com.playpane.capture", qos: .userInitiated)
    private let discoveryQueue = DispatchQueue(label: "com.playpane.discovery", qos: .utility)
    private var discoveryTimer: DispatchSourceTimer?
    private var output: AVCaptureVideoDataOutput?
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []
    private var generation = 0
    private var lastFrame = 0.0
    private var lastPublished = 0.0
    private var timing = FrameTiming()
    private var modeDescription = ""
    var negotiation: CaptureNegotiationDiagnostics?

    override init() {
        super.init()
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.discover() })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        timer?.cancel()
        discoveryTimer?.cancel()
    }

    private func availableDevices() -> [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified)
        return discovery.devices.filter {
            $0.isConnected && UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeUSB
        }
    }

    func discover() {
        discoveryQueue.async {
            if self.discoveryTimer == nil {
                let timer = DispatchSource.makeTimerSource(queue: self.discoveryQueue)
                timer.schedule(deadline: .now() + 2, repeating: 2)
                timer.setEventHandler { [weak self] in self?.publishDevices() }
                self.discoveryTimer = timer
                timer.resume()
            }
            self.publishDevices()
        }
    }

    private func publishDevices() {
        let devices = availableDevices().map { CaptureDeviceInfo(id: $0.uniqueID, name: $0.localizedName) }
        onEvent?(.devices(devices))
    }

    func requestModes(id: String) {
        queue.async {
            let modes = self.availableDevices().first(where: { $0.uniqueID == id })
                .map(Self.advertisedModes) ?? []
            self.onEvent?(.modes(id, VideoMode.selectableModes(from: modes)))
        }
    }

    func start(id: String, modeDescriptorID: String?, generation: Int) {
        queue.async {
            self.stopOnQueue()
            self.generation = generation
            self.timing = FrameTiming()
            guard let device = self.availableDevices().first(where: { $0.uniqueID == id }) else {
                self.onEvent?(.failure(generation, "The selected USB capture device is no longer available."))
                return
            }
            var output: AVCaptureVideoDataOutput? = nil
            var requestedConfig: CaptureConfiguration? = nil
            do {
                let input = try AVCaptureDeviceInput(device: device)
                output = Self.makeDiagnosticOutput()
                output?.setSampleBufferDelegate(self, queue: self.queue)
                self.session.beginConfiguration()
                do {
                    defer { self.session.commitConfiguration() }
                    guard let unwrappedOutput = output,
                          self.session.canAddInput(input), self.session.canAddOutput(unwrappedOutput) else {
                        throw NSError(domain: "PlayPane.Capture", code: 1, userInfo: [NSLocalizedDescriptionKey: "This device cannot provide a supported capture pipeline."])
                    }
                    self.session.addInput(input)
                    self.session.addOutput(unwrappedOutput)
                    requestedConfig = try self.configureMode(device, descriptorID: modeDescriptorID)
                    self.output = unwrappedOutput
                    self.lastFrame = ProcessInfo.processInfo.systemUptime
                    self.lastPublished = 0
                    for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                        self.sessionObservers.append(NotificationCenter.default.addObserver(forName: name, object: self.session, queue: nil) { [weak self] _ in
                            guard let self else { return }
                            self.queue.async {
                                guard self.generation == generation, self.output === self.output else { return }
                                self.onEvent?(.failure(generation, "Capture was interrupted. Reconnect the device and try again."))
                            }
                        })
                    }
                }
                guard let unwrappedOutput = output else {
                    throw NSError(domain: "PlayPane.Capture", code: 2, userInfo: [NSLocalizedDescriptionKey: "Capture output was not created."])
                }
                self.output = unwrappedOutput
                self.lastFrame = ProcessInfo.processInfo.systemUptime
                self.lastPublished = 0
                let captureOutput = unwrappedOutput
                for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                    self.sessionObservers.append(NotificationCenter.default.addObserver(forName: name, object: self.session, queue: nil) { [weak self] _ in
                        guard let self else { return }
                        self.queue.async {
                            guard self.generation == generation, self.output === captureOutput else { return }
                            self.onEvent?(.failure(generation, "Capture was interrupted. Reconnect the device and try again."))
                        }
                    })
                }
                let didStart = self.startAndPublishPostStart(
                    generation: generation,
                    start: {
                        self.session.startRunning()
                        return self.session.isRunning
                    },
                    readback: { self.makePostStartReadback(device: device, output: captureOutput) }
                )
                guard didStart else {
                    self.onEvent?(.failure(generation, "The capture session did not start."))
                    self.stopOnQueue()
                    return
                }
                // Conditional format recovery: reapply only if the device diverged at startRunning.
                if let requestedConfig {
                    let needsRecovery = !Self.deviceMatchesRequested(device, requestedConfig)
                    if needsRecovery {
                        do {
                            try device.lockForConfiguration()
                            defer { device.unlockForConfiguration() }
                            device.activeFormat = requestedConfig.format
                            device.activeVideoMinFrameDuration = requestedConfig.duration
                            device.activeVideoMaxFrameDuration = requestedConfig.duration
                            self.negotiation?.recoveryOutcome = .successful
                        } catch {
                            // Non-fatal: format re-apply failure does not prevent capture from running.
                            // The error is visible through the final readback discrepancy.
                            self.negotiation?.recoveryOutcome = .failed
                        }
                    } else {
                        self.negotiation?.recoveryOutcome = .unnecessary
                    }
                } else {
                    // Native/default path: no explicit configuration requested, no recovery needed.
                    self.negotiation?.recoveryOutcome = .none
                }
                // Capture final negotiated device configuration after any recovery.
                self.negotiation?.finalNegotiated = self.makePostStartReadback(device: device, output: self.output!)
                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                timer.schedule(deadline: .now() + 1, repeating: 1)
                timer.setEventHandler { [weak self] in
                    guard let self else { return }
                    if ProcessInfo.processInfo.systemUptime - self.lastFrame > 3 {
                        self.onEvent?(.stalled(self.generation))
                    }
                }
                self.timer = timer
                timer.resume()
            } catch let error as ModeError {
                self.onEvent?(.modeUnavailable(generation, error.localizedDescription))
                self.stopOnQueue()
            } catch {
                self.onEvent?(.failure(generation, error.localizedDescription))
                self.stopOnQueue()
            }
        }
    }

    func stop() { queue.async { self.stopOnQueue() } }

    static func makeDiagnosticOutput() -> AVCaptureVideoDataOutput {
        let output = AVCaptureVideoDataOutput()
        // SDK contract: empty settings requests device-native samples.
        output.videoSettings = [:]
        output.alwaysDiscardsLateVideoFrames = true
        return output
    }

    static func applyFrameDuration(_ duration: CMTime, to connections: [any VideoFrameDurationConfigurable]) {
        // Unlike iOS, macOS supports independent connection-level limits.
        for connection in connections {
            if connection.isVideoMinFrameDurationSupported { connection.videoMinFrameDuration = duration }
            if connection.isVideoMaxFrameDurationSupported { connection.videoMaxFrameDuration = duration }
        }
    }

    static func readConnectionDurations(
        _ endpoints: [(endpoint: String, connection: any VideoFrameDurationConfigurable)]
    ) -> [CaptureConnectionDurationReadback] {
        endpoints.map { endpoint, connection in
            let minSupported = connection.isVideoMinFrameDurationSupported
            let maxSupported = connection.isVideoMaxFrameDurationSupported
            return CaptureConnectionDurationReadback(
                endpoint: endpoint,
                minSupported: minSupported,
                minDuration: minSupported ? connection.videoMinFrameDuration : nil,
                maxSupported: maxSupported,
                maxDuration: maxSupported ? connection.videoMaxFrameDuration : nil
            )
        }
    }

    func beginNegotiation(
        advertised: VideoMode?,
        requestedDuration: CMTime?,
        generation: Int
    ) {
        self.generation = generation
        negotiation = CaptureNegotiationDiagnostics(
            advertised: advertised,
            requestedDuration: requestedDuration
        )
        publishNegotiationDiagnostics(generation: generation)
    }

    @discardableResult
    func startAndPublishPostStart(
        generation: Int,
        start: () -> Bool,
        readback: () -> CaptureNegotiatedReadback
    ) -> Bool {
        guard self.generation == generation, start() else { return false }
        negotiation?.negotiated = readback()
        publishNegotiationDiagnostics(generation: generation)
        return true
    }

    func recordDelivered(
        format: NativeVideoFormat,
        sourceFPS: Double?,
        sourceIntervals: Int,
        generation: Int
    ) {
        guard self.generation == generation else { return }
        negotiation?.delivered = format
        negotiation?.deliveredSourceFPS = sourceFPS
        negotiation?.deliveredSourceIntervals = sourceIntervals
        negotiation?.deliveredRecentSourceFPS = timing.recentSourceFPS
        negotiation?.deliveredRecentSourceIntervals = timing.recentSourceIntervalCount
        publishNegotiationDiagnostics(generation: generation)
    }

    private func publishNegotiationDiagnostics(generation: Int) {
        guard let negotiation else { return }
        modeDescription = negotiation.summary
        onEvent?(.diagnostics(generation, modeDescription + "\n" + timing.summary))
    }

private func makePostStartReadback(
        device: AVCaptureDevice,
        output: AVCaptureVideoDataOutput
    ) -> CaptureNegotiatedReadback {
        let activeDescription = device.activeFormat.formatDescription
        let active = CMVideoFormatDescriptionGetDimensions(activeDescription)
        var knownEndpoints: [(endpoint: String, connection: any VideoFrameDurationConfigurable)] = []
        var unavailableEndpoints = ["preview layer connection: unavailable to capture worker"]
        if let connection = output.connection(with: .video) {
            knownEndpoints.append(("diagnostic video output", connection))
        } else {
            unavailableEndpoints.append("diagnostic video output: unavailable after startup")
        }
        return CaptureNegotiatedReadback(
            format: NativeVideoFormat(
                width: active.width,
                height: active.height,
                mediaSubtype: CMFormatDescriptionGetMediaSubType(activeDescription)
            ),
            deviceMinDuration: device.activeVideoMinFrameDuration,
            deviceMaxDuration: device.activeVideoMaxFrameDuration,
            connections: Self.readConnectionDurations(knownEndpoints),
            unavailableEndpoints: unavailableEndpoints
        )
    }

    static func resolvedModeIndex(descriptorID: String, in modes: [VideoMode]) -> Int? {
        modes.firstIndex(where: { $0.descriptorID == descriptorID })
    }

    static func requestedDuration(for mode: VideoMode) -> CMTime {
        if mode.targetFPS == mode.maxFPS { return mode.minFrameDuration }
        if mode.targetFPS == mode.minFPS { return mode.maxFrameDuration }
        return CMTime(value: 1, timescale: 60)
    }

    private func stopOnQueue() {
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        sessionObservers.removeAll()
        timer?.cancel()
        timer = nil
        output?.setSampleBufferDelegate(nil, queue: nil)
        session.stopRunning()
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        session.commitConfiguration()
        output = nil
        negotiation = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === self.output, CMSampleBufferDataIsReady(sampleBuffer) else { return }
        lastFrame = ProcessInfo.processInfo.systemUptime
        timing.record(presentationTime: CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)), arrivalTime: lastFrame)
        // No pixel copying, rendering, or main-actor work for each frame.
        guard lastPublished == 0 || lastFrame - lastPublished >= 1 else { return }
        lastPublished = lastFrame
        let format = CMSampleBufferGetFormatDescription(sampleBuffer)
        let dimensions = format.map { CMVideoFormatDescriptionGetDimensions($0) }
        if let format, let dimensions {
            recordDelivered(
                format: NativeVideoFormat(
                    width: dimensions.width,
                    height: dimensions.height,
                    mediaSubtype: CMFormatDescriptionGetMediaSubType(format)
                ),
                sourceFPS: timing.sourceFPS,
                sourceIntervals: timing.sourceIntervalCount,
                generation: generation
            )
        } else {
            publishNegotiationDiagnostics(generation: generation)
        }
        let description = dimensions.map { "Received frame: \($0.width) × \($0.height)" } ?? "Receiving video frames"
        onEvent?(.frame(generation, description))
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === self.output else { return }
        let reason = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil)
        timing.recordDrop(reason: reason.map { String(describing: $0) } ?? "unspecified")
    }

    private static func advertisedModes(_ device: AVCaptureDevice) -> [VideoMode] {
        device.formats.flatMap { format in
            format.videoSupportedFrameRateRanges.map { range in
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return VideoMode(
                    width: size.width,
                    height: size.height,
                    minFPS: range.minFrameRate,
                    maxFPS: range.maxFrameRate,
                    mediaSubtype: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                    minFrameDuration: range.minFrameDuration,
                    maxFrameDuration: range.maxFrameDuration
                )
            }
        }
    }

    private func configureMode(_ device: AVCaptureDevice, descriptorID: String?) throws -> CaptureConfiguration? {
        let options = device.formats.flatMap { format in
            format.videoSupportedFrameRateRanges.map { (format, $0) }
        }
        let modes = Self.advertisedModes(device)
        let index: Int?
        if let descriptorID {
            index = Self.resolvedModeIndex(descriptorID: descriptorID, in: modes)
            guard index != nil else { throw ModeError.unavailable }
        } else {
            index = VideoMode.preferredIndex(in: modes)
        }
        guard let index else {
            // Native/default path: no explicit configuration requested.
            beginNegotiation(advertised: nil, requestedDuration: nil, generation: generation)
            return nil
        }
        let (format, _) = options[index]
        let mode = modes[index]
        // Fixed-rate cards may advertise 60.00024, not exactly 60.
        let duration = Self.requestedDuration(for: mode)
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        Self.applyFrameDuration(duration, to: session.connections)
        beginNegotiation(advertised: mode, requestedDuration: duration, generation: generation)
        return CaptureConfiguration(format: format, duration: duration)
    }
}

/// Startup-local requested capture configuration.
/// Returned by configureMode() and used only for the current startup operation.
/// Not retained as worker state — prevents stale format reuse across devices or generations.
struct CaptureConfiguration: Sendable {
    let format: AVCaptureDevice.Format
    let duration: CMTime
}

extension CaptureWorker {
    /// Compares the device's current active configuration against the requested configuration.
    /// Returns true when they already match — recovery can be skipped.
    static func deviceMatchesRequested(_ device: AVCaptureDevice, _ requested: CaptureConfiguration) -> Bool {
        let desc = device.activeFormat.formatDescription
        let requestedDesc = requested.format.formatDescription
        let subtype = CMFormatDescriptionGetMediaSubType(desc)
        guard subtype == CMFormatDescriptionGetMediaSubType(requestedDesc) else { return false }
        guard CMTimeCompare(device.activeVideoMinFrameDuration, requested.duration) == 0 else { return false }
        guard CMTimeCompare(device.activeVideoMaxFrameDuration, requested.duration) == 0 else { return false }
        return true
    }

    /// Records the recovery outcome after the conditional recovery step.
    /// Call this once after startRunning() and any reapplication attempt.
    func recordRecoveryOutcome(_ outcome: RecoveryOutcome) {
        negotiation?.recoveryOutcome = outcome
    }
}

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
    func start(id: String, generation: Int)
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
    @Published private(set) var model = CaptureModel()
    @Published private(set) var devices: [CaptureDeviceInfo] = []
    @Published private(set) var selectedID = ""
    @Published private(set) var frameDescription = ""
    @Published private(set) var diagnostics = "No capture measurements yet."
    private var requestedID: String?
    private var automaticRetries = 0
    private var permissionRequestPending = false
    private var bootstrapped = false
    private let worker: any CaptureWorking
    private let authorizationStatus: () -> AVAuthorizationStatus
    var state: CaptureState { model.state }
    var session: AVCaptureSession { worker.session }

    init(worker: any CaptureWorking = CaptureWorker(),
         authorizationStatus: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) }) {
        self.worker = worker
        self.authorizationStatus = authorizationStatus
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
        if let id { selectedID = id; automaticRetries = 0 }
        if !selectedID.isEmpty { requestedID = selectedID }
        guard !permissionRequestPending else { return }
        switch authorizationStatus() {
        case .notDetermined:
            model.reset(to: .permissionRequired)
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
            worker.start(id: selectedID, generation: generation)
        @unknown default:
            model.reset(to: .failed("Unknown camera authorization state."))
        }
    }

    func requestPermission() {
        guard !permissionRequestPending else { return }
        permissionRequestPending = true
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.permissionRequestPending = false
                if granted {
                    self.model.reset(to: .ready)
                    self.refresh()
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
            if model.state == .disconnected, let requestedID {
                selectedID = requestedID
                connect()
                return
            }
            if case .failed = model.state, let requestedID {
                guard automaticRetries < 3 else { return }
                automaticRetries += 1
                selectedID = requestedID
                connect()
                return
            }
            if requestedID == nil && !found.contains(where: { $0.id == selectedID }) { selectedID = found.first?.id ?? "" }
            if model.selectedID == nil {
                switch authorizationStatus() {
                case .denied, .restricted: model.reset(to: .permissionDenied)
                case .notDetermined: model.reset(to: found.isEmpty ? .noDevice : .permissionRequired)
                default: model.reset(to: found.isEmpty ? .noDevice : .ready)
                }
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
        case .failure(let generation, let message):
            guard generation == model.generation else { return }
            model.reset(to: .failed(message))
            frameDescription = ""
            worker.stop()
        }
    }
}

/// All mutable capture objects below are confined to queue, including delegate callbacks.
/// The immutable session reference is also used by the main-thread preview layer.
final class CaptureWorker: NSObject, CaptureWorking, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case devices([CaptureDeviceInfo])
        case frame(Int, String)
        case stalled(Int)
        case diagnostics(Int, String)
        case failure(Int, String)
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

    func start(id: String, generation: Int) {
        queue.async {
            self.stopOnQueue()
            self.generation = generation
            guard let device = self.availableDevices().first(where: { $0.uniqueID == id }) else {
                self.onEvent?(.failure(generation, "The selected USB capture device is no longer available."))
                return
            }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                let output = Self.makeDiagnosticOutput()
                output.setSampleBufferDelegate(self, queue: self.queue)
                self.session.beginConfiguration()
                do {
                    defer { self.session.commitConfiguration() }
                    guard self.session.canAddInput(input), self.session.canAddOutput(output) else {
                        throw NSError(domain: "PlayPane.Capture", code: 1, userInfo: [NSLocalizedDescriptionKey: "This device cannot provide a supported capture pipeline."])
                    }
                    self.session.addInput(input)
                    self.session.addOutput(output)
                    try self.configureMode(device)
                }
                self.output = output
                self.timing = FrameTiming()
                self.lastFrame = ProcessInfo.processInfo.systemUptime
                self.lastPublished = 0
                for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                    self.sessionObservers.append(NotificationCenter.default.addObserver(forName: name, object: self.session, queue: nil) { [weak self] _ in
                        guard let self else { return }
                        self.queue.async {
                            guard self.generation == generation, self.output === output else { return }
                            self.onEvent?(.failure(generation, "Capture was interrupted. Reconnect the device and try again."))
                        }
                    })
                }
                self.session.startRunning()
                guard self.session.isRunning else {
                    self.onEvent?(.failure(generation, "The capture session did not start."))
                    self.stopOnQueue()
                    return
                }
                let active = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
                self.modeDescription += "\nActive device: \(active.width) × \(active.height); duration bounds "
                    + String(format: "%.3f…%.3f ms", CMTimeGetSeconds(device.activeVideoMinFrameDuration) * 1000, CMTimeGetSeconds(device.activeVideoMaxFrameDuration) * 1000)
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
        let description = dimensions.map { "Received frame: \($0.width) × \($0.height)" } ?? "Receiving video frames"
        onEvent?(.frame(generation, description))
        onEvent?(.diagnostics(generation, modeDescription + "\n" + timing.summary))
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard output === self.output else { return }
        let reason = CMGetAttachment(sampleBuffer, key: kCMSampleBufferAttachmentKey_DroppedFrameReason, attachmentModeOut: nil)
        timing.recordDrop(reason: reason.map { String(describing: $0) } ?? "unspecified")
    }

    private func configureMode(_ device: AVCaptureDevice) throws {
        let options = device.formats.flatMap { format in
            format.videoSupportedFrameRateRanges.map { (format, $0) }
        }
        let modes = options.map { format, range in
            let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return VideoMode(width: size.width, height: size.height, minFPS: range.minFrameRate, maxFPS: range.maxFrameRate)
        }
        guard let index = VideoMode.preferredIndex(in: modes) else {
            modeDescription = "Device exposes no selectable mode; using native default."
            return
        }
        let (format, range) = options[index]
        let mode = modes[index]
        // Fixed-rate cards may advertise 60.00024, not exactly 60.
        let duration = mode.targetFPS == range.maxFrameRate ? range.minFrameDuration
            : (mode.targetFPS == range.minFrameRate ? range.maxFrameDuration
               : CMTime(seconds: 1 / mode.targetFPS, preferredTimescale: 1_000_000_000))
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        Self.applyFrameDuration(duration, to: session.connections)
        modeDescription = "Requested \(mode.width) × \(mode.height) at \(String(format: "%.3f", mode.targetFPS)) fps; native diagnostic buffers."
    }
}

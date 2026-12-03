@preconcurrency import AVFoundation
import Foundation

private final class ControlledCaptureWorker: CaptureWorking {
    let session = AVCaptureSession()
    var onEvent: (@Sendable (CaptureWorker.Event) -> Void)?
    var starts: [(String, String?, Int)] = []
    var modeRequests: [String] = []
    var stops = 0
    func discover() {}
    func requestModes(id: String) { modeRequests.append(id) }
    func start(id: String, modeDescriptorID: String?, generation: Int) { starts.append((id, modeDescriptorID, generation)) }
    func stop() { stops += 1 }
}

private final class ControlledCameraPermission: @unchecked Sendable {
    var status: AVAuthorizationStatus = .notDetermined
    var requests = 0

    func request(_ completion: @escaping @Sendable (Bool) -> Void) {
        requests += 1
        status = .authorized
        completion(true)
    }
}

@main
struct CaptureRecoveryTests {
    @MainActor static func main() async throws {
        let automaticWorker = ControlledCaptureWorker()
        let automatic = CaptureCoordinator(worker: automaticWorker, authorizationStatus: { .authorized })
        automatic.receive(.devices([CaptureDeviceInfo(id: "only-card", name: "Only Card")]))
        precondition(automatic.selectedID == "only-card" && automaticWorker.starts.count == 1)
        print("PASS: one eligible device automatically starts one video session")

        let ambiguousWorker = ControlledCaptureWorker()
        let ambiguous = CaptureCoordinator(worker: ambiguousWorker, authorizationStatus: { .authorized })
        ambiguous.receive(.devices([
            CaptureDeviceInfo(id: "first", name: "First Card"),
            CaptureDeviceInfo(id: "second", name: "Second Card")
        ]))
        precondition(ambiguous.selectedID.isEmpty && ambiguousWorker.starts.isEmpty && ambiguous.state == .ready)
        print("PASS: multiple eligible video devices require explicit selection")

        let permissionWorker = ControlledCaptureWorker()
        let cameraPermission = ControlledCameraPermission()
        let permissionCapture = CaptureCoordinator(
            worker: permissionWorker,
            authorizationStatus: { cameraPermission.status },
            requestAccess: cameraPermission.request
        )
        permissionCapture.receive(.devices([CaptureDeviceInfo(id: "permission-card", name: "Permission Card")]))
        precondition(permissionCapture.state == .permissionRequired && permissionWorker.starts.isEmpty)
        permissionCapture.requestPermission()
        try await Task.sleep(for: .milliseconds(30))
        precondition(cameraPermission.requests == 1 && permissionWorker.starts.count == 1
                     && permissionCapture.state == .connecting("permission-card"))
        print("PASS: camera approval resumes the pending automatic connection once")
        let worker = ControlledCaptureWorker()
        var permission: AVAuthorizationStatus = .authorized
        let c = CaptureCoordinator(worker: worker, authorizationStatus: { permission })
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        c.connect(to: "usb")
        let first = c.model.generation
        c.receive(.frame(first, "test frame"))
        let explicitDescriptor = "1920x1080:exact"
        c.selectCaptureMode(explicitDescriptor)
        let explicitGeneration = c.model.generation
        precondition(explicitGeneration == first + 1
                     && worker.starts.count == 2
                     && worker.starts.last?.1 == explicitDescriptor)
        c.receive(.frame(first, "obsolete after mode change"))
        precondition(c.state == .connecting("usb"))
        print("PASS: explicit mode selection restarts video once and rejects the previous generation")
        c.receive(.frame(explicitGeneration, "selected mode frame"))
        c.receive(.devices([]))
        precondition(c.state == .disconnected && worker.stops == 1 && c.selectedID == "usb")
        print("PASS: unplug stops capture and preserves the explicitly selected card")
        c.receive(.frame(first, "late"))
        precondition(c.state == .disconnected)
        print("PASS: unplug rejects queued video frames")
        c.receive(.devices([CaptureDeviceInfo(id: "other", name: "Other card")]))
        precondition(worker.starts.count == 2 && c.selectedID == "usb")
        print("PASS: another USB camera never replaces a disconnected console")
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 3 && c.state == .connecting("usb")
                     && worker.starts.last?.1 == explicitDescriptor)
        let second = c.model.generation
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 3 && second != explicitGeneration)
        print("PASS: same-card replug reconnects once and retains the advertised session-only choice")
        c.receive(.failure(first, "obsolete"))
        precondition(c.state == .connecting("usb"))
        print("PASS: previous-generation errors cannot stop recovered video")
        c.receive(.failure(second, "USB removed before device notification"))
        c.receive(.devices([]))
        precondition(c.state == .disconnected)
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 4)
        print("PASS: runtime error before unplug notification preserves recovery intent")
        c.receive(.devices([]))
        permission = .denied
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 4 && c.state == .permissionDenied)
        print("PASS: reconnect checks permission without requesting or bypassing it")
        permission = .authorized
        c.reconnect()
        let beforeRetries = worker.starts.count
        // Some UVC drivers report a session error but miss/coalesce the USB
        // removal notification. Discovery snapshots must still drive recovery.
        for attempt in 0..<3 {
            c.receive(.failure(c.model.generation, "interrupted"))
            c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
            precondition(worker.starts.count == beforeRetries + attempt + 1,
                         "Session failure must recover from periodic discovery")
        }
        print("PASS: discovery recovers a session failure even without a removal event")
        c.receive(.failure(c.model.generation, "persistent error"))
        for _ in 0..<5 { c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")])) }
        precondition(worker.starts.count == beforeRetries + 3)
        print("PASS: automatic session recovery stops after three failed attempts")
        c.reconnect()
        precondition(worker.starts.count == beforeRetries + 4)
        print("PASS: explicit reconnect resets the retry budget")

        let staleWorker = ControlledCaptureWorker()
        let stale = CaptureCoordinator(worker: staleWorker, authorizationStatus: { .authorized })
        let exact = VideoMode(
            width: 1280,
            height: 720,
            minFPS: 60_000.0 / 1_001.0,
            maxFPS: 60_000.0 / 1_001.0,
            mediaSubtype: 0x32767579,
            minFrameDuration: CMTime(value: 1_001, timescale: 60_000),
            maxFrameDuration: CMTime(value: 1_001, timescale: 60_000)
        )
        stale.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        stale.connect(to: "usb")
        stale.receive(.modes("usb", [exact]))
        stale.selectCaptureMode(exact.descriptorID)
        precondition(stale.captureModeDetails.contains("1001/60000@0#1"))
        stale.receive(.modes("usb", []))
        guard case .failed(let reason) = stale.state else {
            preconditionFailure("stale explicit mode must fail visibly")
        }
        precondition(reason.contains("no longer advertised") && staleWorker.stops == 1)
        let startsBeforeDiscovery = staleWorker.starts.count
        stale.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(staleWorker.starts.count == startsBeforeDiscovery)
        stale.selectCaptureMode(nil)
        precondition(staleWorker.starts.count == startsBeforeDiscovery + 1
                     && staleWorker.starts.last?.1 == nil
                     && stale.state == .connecting("usb"))
        print("PASS: stale explicit mode fails visibly until a new choice restores capture")

        let suiteName = "PlayPane.CaptureRestorationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("saved-card", forKey: CaptureCoordinator.devicePreferenceKey)
        defaults.set(exact.descriptorID, forKey: CaptureCoordinator.modePreferenceKey)
        defaults.set(false, forKey: CaptureCoordinator.automaticReconnectionPreferenceKey)
        let restoredWorker = ControlledCaptureWorker()
        let restored = CaptureCoordinator(
            worker: restoredWorker,
            authorizationStatus: { .authorized },
            userDefaults: defaults
        )
        restored.receive(.devices([
            CaptureDeviceInfo(id: "other-card", name: "Other Card"),
            CaptureDeviceInfo(id: "saved-card", name: "Saved Card")
        ]))
        precondition(restoredWorker.starts.isEmpty
                     && restoredWorker.modeRequests == ["saved-card"]
                     && !restored.automaticReconnectionEnabled)
        restored.receive(.modes("saved-card", [exact]))
        precondition(restoredWorker.starts.count == 1
                     && restoredWorker.starts.last?.0 == "saved-card"
                     && restoredWorker.starts.last?.1 == exact.descriptorID)
        print("PASS: launch restoration validates the saved mode before starting the exact authorized card")

        defaults.removeObject(forKey: CaptureCoordinator.modePreferenceKey)
        let automaticModeWorker = ControlledCaptureWorker()
        let automaticMode = CaptureCoordinator(
            worker: automaticModeWorker,
            authorizationStatus: { .authorized },
            userDefaults: defaults
        )
        automaticMode.receive(.devices([CaptureDeviceInfo(id: "saved-card", name: "Saved Card")]))
        precondition(automaticModeWorker.starts.count == 1
                     && automaticModeWorker.starts.last?.0 == "saved-card"
                     && automaticModeWorker.starts.last?.1 == nil)
        print("PASS: a saved Automatic mode reconnects the exact card without inventing a mode")
        defaults.set(exact.descriptorID, forKey: CaptureCoordinator.modePreferenceKey)

        let missingWorker = ControlledCaptureWorker()
        let missing = CaptureCoordinator(
            worker: missingWorker,
            authorizationStatus: { .authorized },
            userDefaults: defaults
        )
        missing.receive(.devices([CaptureDeviceInfo(id: "unrelated", name: "Unrelated Camera")]))
        precondition(missingWorker.starts.isEmpty && missing.selectedID == "saved-card"
                     && missing.state == .disconnected)
        print("PASS: a missing saved card waits visibly and never falls back to an unrelated camera")

        let staleModeWorker = ControlledCaptureWorker()
        let staleMode = CaptureCoordinator(
            worker: staleModeWorker,
            authorizationStatus: { .authorized },
            userDefaults: defaults
        )
        staleMode.receive(.devices([CaptureDeviceInfo(id: "saved-card", name: "Saved Card")]))
        staleMode.receive(.modes("saved-card", []))
        guard case .failed(let restoredModeFailure) = staleMode.state else {
            preconditionFailure("a stale saved mode must block launch restoration")
        }
        precondition(staleModeWorker.starts.isEmpty && restoredModeFailure.contains("no longer advertised"))
        print("PASS: a stale saved mode requires a new explicit choice before capture starts")
    }
}

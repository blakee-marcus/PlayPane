@preconcurrency import AVFoundation
import Foundation

private final class ControlledCaptureWorker: CaptureWorking {
    let session = AVCaptureSession()
    var onEvent: (@Sendable (CaptureWorker.Event) -> Void)?
    var starts: [(String, Int)] = []
    var stops = 0
    func discover() {}
    func start(id: String, generation: Int) { starts.append((id, generation)) }
    func stop() { stops += 1 }
}

@main
struct CaptureRecoveryTests {
    @MainActor static func main() {
        let worker = ControlledCaptureWorker()
        var permission: AVAuthorizationStatus = .authorized
        let c = CaptureCoordinator(worker: worker, authorizationStatus: { permission })
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        c.connect(to: "usb")
        let first = c.model.generation
        c.receive(.frame(first, "test frame"))
        c.receive(.devices([]))
        precondition(c.state == .disconnected && worker.stops == 1 && c.selectedID == "usb")
        print("PASS: unplug stops capture and preserves the explicitly selected card")
        c.receive(.frame(first, "late"))
        precondition(c.state == .disconnected)
        print("PASS: unplug rejects queued video frames")
        c.receive(.devices([CaptureDeviceInfo(id: "other", name: "Other card")]))
        precondition(worker.starts.count == 1 && c.selectedID == "usb")
        print("PASS: another USB camera never replaces a disconnected console")
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 2 && c.state == .connecting("usb"))
        let second = c.model.generation
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 2 && second != first)
        print("PASS: same-card replug reconnects once with a new generation")
        c.receive(.failure(first, "obsolete"))
        precondition(c.state == .connecting("usb"))
        print("PASS: previous-generation errors cannot stop recovered video")
        c.receive(.failure(second, "USB removed before device notification"))
        c.receive(.devices([]))
        precondition(c.state == .disconnected)
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 3)
        print("PASS: runtime error before unplug notification preserves recovery intent")
        c.receive(.devices([]))
        permission = .denied
        c.receive(.devices([CaptureDeviceInfo(id: "usb", name: "Card")]))
        precondition(worker.starts.count == 3 && c.state == .permissionDenied)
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
    }
}

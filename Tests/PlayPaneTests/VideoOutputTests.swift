@preconcurrency import AVFoundation
import Foundation

@main
struct VideoOutputTests {
    static func main() {
        let output = CaptureWorker.makeDiagnosticOutput()
        precondition(output.alwaysDiscardsLateVideoFrames)
        print("PASS: diagnostic output discards late frames instead of queueing latency")
        // An unattached native-format output returns nil in this macOS SDK.
        precondition((output.videoSettings ?? [:]).isEmpty)
        print("PASS: diagnostic output has no forced decoder or pixel format settings")
        precondition(output.sampleBufferDelegate == nil)
        print("PASS: output creation alone never starts capture or installs a callback")
    }
}

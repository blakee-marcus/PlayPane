@preconcurrency import AVFoundation
import Foundation

private final class ControlledVideoConnection: VideoFrameDurationConfigurable {
    var isVideoMinFrameDurationSupported = true
    var isVideoMaxFrameDurationSupported = true
    var videoMinFrameDuration = CMTime(value: 1, timescale: 25)
    var videoMaxFrameDuration = CMTime(value: 1, timescale: 25)
}

@main
struct VideoConnectionTimingTests {
    static func main() {
        let data = ControlledVideoConnection(), preview = ControlledVideoConnection()
        let duration = CMTime(value: 166666, timescale: 10000000)
        CaptureWorker.applyFrameDuration(duration, to: [data, preview])
        precondition(CMTimeCompare(data.videoMinFrameDuration, duration) == 0
                     && CMTimeCompare(data.videoMaxFrameDuration, duration) == 0)
        print("PASS: metadata connection explicitly requests the exact advertised cadence")
        precondition(CMTimeCompare(preview.videoMinFrameDuration, duration) == 0
                     && CMTimeCompare(preview.videoMaxFrameDuration, duration) == 0)
        print("PASS: preview connection receives the same cadence, not its default 25 FPS")
        let unsupported = ControlledVideoConnection()
        unsupported.isVideoMinFrameDurationSupported = false
        unsupported.isVideoMaxFrameDurationSupported = false
        CaptureWorker.applyFrameDuration(duration, to: [unsupported])
        precondition(CMTimeCompare(unsupported.videoMinFrameDuration, CMTime(value: 1, timescale: 25)) == 0)
        print("PASS: unsupported connection timing is left untouched")
    }
}

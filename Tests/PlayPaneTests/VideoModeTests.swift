import Foundation

@main
struct VideoModeTests {
    static func main() {
        let modes = [
            VideoMode(width: 1920, height: 1080, minFPS: 30, maxFPS: 30),
            VideoMode(width: 1280, height: 720, minFPS: 60.00024, maxFPS: 60.00024),
            VideoMode(width: 1920, height: 1080, minFPS: 60.00024, maxFPS: 60.00024),
            VideoMode(width: 3840, height: 2160, minFPS: 60, maxFPS: 60)
        ]
        precondition(VideoMode.preferredIndex(in: modes) == 2)
        print("PASS: select advertised 1080p60 over 1080p30 or expensive 4K60")
        precondition(VideoMode.preferredIndex(in: Array(modes.prefix(2))) == 1)
        print("PASS: prioritize 720p60 over 1080p30")
        precondition(VideoMode.preferredIndex(in: [modes[0]]) == 0)
        print("PASS: 30 FPS hardware remains a 30 FPS fallback")
        precondition(VideoMode.preferredIndex(in: []) == nil)
        print("PASS: no invented mode for missing capabilities")
        precondition(VideoMode.preferredIndex(in: [VideoMode(width: 1920, height: 1080, minFPS: 24, maxFPS: 120), modes[2]]) == 1)
        print("PASS: prefer advertised fixed near-60 timing over unconstrained high FPS")
    }
}

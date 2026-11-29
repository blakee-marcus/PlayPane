import Foundation

@main
struct FrameTimingTests {
    static func main() {
        var timing = FrameTiming()
        for i in 0...120 { timing.record(presentationTime: Double(i) / 60, arrivalTime: 10 + Double(i) / 60) }
        precondition(abs((timing.sourceFPS ?? 0) - 60) < 0.001)
        precondition(timing.sourceIntervalCount == 120)
        precondition(abs((timing.deliveryFPS ?? 0) - 60) < 0.001)
        precondition(timing.deliveryJitterMilliseconds < 0.001)
        print("PASS: known 60 FPS timestamps yield measured source and delivery rates")
        timing.record(presentationTime: 121.0 / 60, arrivalTime: 12.1)
        precondition(timing.maxDeliveryGapMilliseconds > 90)
        precondition(timing.deliveryJitterMilliseconds > 0)
        print("PASS: delayed callbacks expose delivery jitter and worst gap")
        timing.recordDrop(reason: "late")
        precondition(timing.droppedFrames == 1 && timing.lastDropReason == "late")
        print("PASS: AVFoundation drop evidence stays separate from timestamp gaps")
        var invalid = FrameTiming()
        invalid.record(presentationTime: .nan, arrivalTime: 1)
        invalid.record(presentationTime: nil, arrivalTime: 2)
        precondition(invalid.sourceFPS == nil && invalid.deliveryFPS == 1)
        print("PASS: invalid source timestamps do not manufacture source FPS")
        invalid.record(presentationTime: 10, arrivalTime: 3)
        invalid.record(presentationTime: 9, arrivalTime: 4)
        precondition(invalid.discontinuities == 1 && invalid.sourceFPS == nil && invalid.sourceIntervalCount == 0)
        print("PASS: source timestamp reset is a discontinuity, not negative FPS")

        var startupOutlier = FrameTiming()
        startupOutlier.record(presentationTime: 0, arrivalTime: 0)
        startupOutlier.record(presentationTime: 0.5, arrivalTime: 0.5)
        for index in 1...60 {
            startupOutlier.record(
                presentationTime: 0.5 + Double(index) / 60,
                arrivalTime: 0.5 + Double(index) / 60
            )
        }
        precondition((startupOutlier.sourceFPS ?? 0) < 50)
        precondition(abs((startupOutlier.recentSourceFPS ?? 0) - 60) < 0.001)
        precondition(startupOutlier.recentSourceIntervalCount == 60)
        print("PASS: recent source cadence ages out one startup outlier in constant space")

        var stable25 = FrameTiming()
        for index in 0...30 {
            stable25.record(presentationTime: Double(index) / 25, arrivalTime: Double(index) / 25)
        }
        precondition(abs((stable25.recentSourceFPS ?? 0) - 25) < 0.001)
        precondition(stable25.recentSourceIntervalCount == 30)
        print("PASS: genuine stable 25 FPS cadence reaches the conservative evidence threshold")
    }
}

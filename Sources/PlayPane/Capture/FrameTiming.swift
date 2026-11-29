import Foundation

/// Constant-space metadata-only measurement. Never stores or copies a video buffer.
/// Source timestamps and callback delivery are not screen presentation/HDMI latency.
struct FrameTiming: Sendable {
    private struct RecentCadence: Sendable {
        var mean: Double?
        var count = 0

        mutating func add(_ value: Double) {
            guard value.isFinite, value > 0 else { return }
            guard let mean else {
                self.mean = value
                count = 1
                return
            }
            let relativeChange = abs(value - mean) / mean
            if relativeChange > 0.25 {
                self.mean = value
                count = 1
                return
            }
            self.mean = mean + 0.2 * (value - mean)
            count = relativeChange <= 0.05 ? count + 1 : 1
        }

        var fps: Double? { mean.map { 1 / $0 } }
    }

    private struct Intervals: Sendable {
        var count = 0
        var mean = 0.0
        var m2 = 0.0
        var maximum = 0.0
        mutating func add(_ value: Double) {
            count += 1
            let delta = value - mean
            mean += delta / Double(count)
            m2 += delta * (value - mean)
            maximum = max(maximum, value)
        }
        var fps: Double? { count > 0 && mean > 0 ? 1 / mean : nil }
    }
    private var source = Intervals()
    private var recentSource = RecentCadence()
    private var delivery = Intervals()
    private var lastPTS: Double?
    private var lastArrival: Double?
    private(set) var frames = 0
    private(set) var droppedFrames = 0
    private(set) var lastDropReason = "none"
    private(set) var discontinuities = 0
    var sourceFPS: Double? { source.fps }
    var sourceIntervalCount: Int { source.count }
    var recentSourceFPS: Double? { recentSource.fps }
    var recentSourceIntervalCount: Int { recentSource.count }
    var deliveryFPS: Double? { delivery.fps }
    var deliveryJitterMilliseconds: Double {
        delivery.count > 0 ? sqrt(max(0, delivery.m2 / Double(delivery.count))) * 1000 : 0
    }
    var maxDeliveryGapMilliseconds: Double { delivery.maximum * 1000 }

    mutating func record(presentationTime: Double?, arrivalTime: Double) {
        guard arrivalTime.isFinite else { return }
        frames += 1
        if let lastArrival, arrivalTime > lastArrival { delivery.add(arrivalTime - lastArrival) }
        lastArrival = arrivalTime
        if let pts = presentationTime, pts.isFinite {
            if let lastPTS {
                if pts > lastPTS {
                    let interval = pts - lastPTS
                    source.add(interval)
                    recentSource.add(interval)
                }
                else {
                    discontinuities += 1
                    source = Intervals()
                    recentSource = RecentCadence()
                }
            }
            lastPTS = pts
        } else { lastPTS = nil }
    }

    mutating func recordDrop(reason: String) {
        droppedFrames += 1
        lastDropReason = reason
    }

    var summary: String {
        let sourceRate = sourceFPS.map { String(format: "%.2f", $0) } ?? "pending"
        let deliveryRate = deliveryFPS.map { String(format: "%.2f", $0) } ?? "pending"
        return "Source PTS: \(sourceRate) fps; callbacks: \(deliveryRate) fps\n"
            + String(format: "Delivery jitter σ %.2f ms; max gap %.2f ms\n", deliveryJitterMilliseconds, maxDeliveryGapMilliseconds)
            + "Frames \(frames); AVFoundation drops \(droppedFrames) (\(lastDropReason)); PTS resets \(discontinuities)\n"
            + "Since connection; not measured display FPS or end-to-end latency."
    }
}

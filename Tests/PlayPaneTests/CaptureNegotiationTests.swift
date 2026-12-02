@preconcurrency import AVFoundation
import Foundation

private func fourCC(_ text: String) -> UInt32 {
    text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

private final class ControlledVideoConnection: VideoFrameDurationConfigurable {
    var isVideoMinFrameDurationSupported = true
    var isVideoMaxFrameDurationSupported = true
    private var minimum = CMTime(value: 1, timescale: 25)
    private var maximum = CMTime(value: 1, timescale: 30)
    private(set) var minimumReads = 0
    private(set) var maximumReads = 0

    var videoMinFrameDuration: CMTime {
        get { minimumReads += 1; return minimum }
        set { minimum = newValue }
    }
    var videoMaxFrameDuration: CMTime {
        get { maximumReads += 1; return maximum }
        set { maximum = newValue }
    }
}

private final class EventRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    func record(_ event: CaptureWorker.Event) {
        guard case .diagnostics(_, let summary) = event else { return }
        lock.lock()
        values.append(summary)
        lock.unlock()
    }

    var summaries: [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

@main
struct CaptureNegotiationTests {
    static func main() {
        let duration = CMTime(value: 1_001, timescale: 60_000)
        let uyvy = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 60_000.0 / 1_001.0,
            maxFPS: 60_000.0 / 1_001.0,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: duration,
            maxFrameDuration: duration
        )
        let sameDescriptor = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 60_000.0 / 1_001.0,
            maxFPS: 60_000.0 / 1_001.0,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: duration,
            maxFrameDuration: duration
        )
        let nv12 = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 60_000.0 / 1_001.0,
            maxFPS: 60_000.0 / 1_001.0,
            mediaSubtype: fourCC("420v"),
            minFrameDuration: duration,
            maxFrameDuration: duration
        )
        let roundedLookalike = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 59.9401,
            maxFPS: 59.9401,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: CMTime(value: 10_000, timescale: 599_401),
            maxFrameDuration: CMTime(value: 10_000, timescale: 599_401)
        )

        precondition(uyvy.descriptorID == sameDescriptor.descriptorID)
        precondition(uyvy.descriptorID == "1920x1080:subtype=32767579:fps=404DF853E2556B28-404DF853E2556B28:duration=1001/60000@0#1-1001/60000@0#1")
        print("PASS: native descriptor identity is independent of enumeration position and formatting is stable")
        precondition(uyvy.descriptorID != nv12.descriptorID)
        print("PASS: duplicate-looking modes retain distinct native subtype identity")
        precondition(uyvy.descriptorID != roundedLookalike.descriptorID)
        print("PASS: descriptor identity does not collapse rates that round to the same display FPS")
        precondition(CaptureWorker.resolvedModeIndex(descriptorID: nv12.descriptorID, in: [uyvy, nv12]) == 1)
        precondition(CaptureWorker.resolvedModeIndex(descriptorID: "stale", in: [uyvy, nv12]) == nil)
        print("PASS: explicit descriptors resolve only exact freshly advertised native modes")

        let requested = CaptureWorker.requestedDuration(for: uyvy)
        precondition(requested.value == duration.value && requested.timescale == duration.timescale)
        print("PASS: fixed-rate request preserves the advertised rational duration exactly")
        let ranged = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 24,
            maxFPS: 120,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: CMTime(value: 1, timescale: 120),
            maxFrameDuration: CMTime(value: 1, timescale: 24)
        )
        let rangedRequest = CaptureWorker.requestedDuration(for: ranged)
        precondition(rangedRequest.value == 1 && rangedRequest.timescale == 60)
        print("PASS: ranged-rate request uses exact 1/60 without inventing a rounded duration")

        var diagnostics = CaptureNegotiationDiagnostics(advertised: uyvy, requestedDuration: requested)
        precondition(diagnostics.summary.contains("Advertised:")
                     && diagnostics.summary.contains("Pre-start request:")
                     && diagnostics.summary.contains("Post-start readback: pending")
                     && diagnostics.summary.contains("Delivered: pending"))
        print("PASS: pre-start request remains distinct while post-start and delivered state are pending")

        let connection = CaptureConnectionDurationReadback(
            endpoint: "diagnostic video output",
            minSupported: true,
            minDuration: CMTime(value: 1, timescale: 25),
            maxSupported: false,
            maxDuration: nil
        )
        diagnostics.negotiated = CaptureNegotiatedReadback(
            format: nv12.nativeFormat,
            deviceMinDuration: CMTime(value: 1, timescale: 25),
            deviceMaxDuration: CMTime(value: 1, timescale: 25),
            connections: [connection],
            unavailableEndpoints: ["preview layer connection: unavailable to capture worker"]
        )
        diagnostics.delivered = uyvy.nativeFormat
        let report = diagnostics.summary
        precondition(report.contains("diagnostic video output: min 1/25")
                     && report.contains("max unsupported/unknown")
                     && report.contains("preview layer connection: unavailable to capture worker"))
        print("PASS: post-start readback keeps endpoint identity and unavailable preview truthfully labeled")
        precondition(report.contains("DISCREPANCY: negotiated native format differs from advertised selection")
                     && report.contains("DISCREPANCY: negotiated device minimum duration differs from pre-start request")
                     && report.contains("DISCREPANCY: delivered native format differs from negotiated format")
                     && !report.contains("unsupported/unknown differs")
                     && !report.contains("unsupported/unknown is unsupported"))
        print("PASS: unsupported connection bounds are unknown evidence, not mismatches")

        var cadence = CaptureNegotiationDiagnostics(advertised: ranged, requestedDuration: rangedRequest)
        cadence.negotiated = CaptureNegotiatedReadback(
            format: ranged.nativeFormat,
            deviceMinDuration: rangedRequest,
            deviceMaxDuration: rangedRequest,
            connections: [],
            unavailableEndpoints: []
        )
        cadence.delivered = ranged.nativeFormat
        cadence.deliveredSourceFPS = 25
        cadence.deliveredSourceIntervals = 29
        precondition(cadence.summary.contains("stabilizing after 29 source intervals")
                     && !cadence.summary.contains("delivered source PTS cadence differs"))
        cadence.deliveredSourceIntervals = 30
        precondition(cadence.summary.contains("DISCREPANCY: delivered source PTS cadence differs from pre-start requested cadence")
                     && cadence.summary.contains("not display FPS"))
        print("PASS: stable delivered source cadence exposes 25-vs-60 mismatch without treating warmup as failure")

        let testedDuration = CMTime(value: 1_000_000, timescale: 60_000_240)
        let testedCardMode = VideoMode(
            width: 1920,
            height: 1080,
            minFPS: 60.000240000960005,
            maxFPS: 60.000240000960005,
            mediaSubtype: fourCC("420v"),
            minFrameDuration: testedDuration,
            maxFrameDuration: testedDuration
        )
        var testedCard = CaptureNegotiationDiagnostics(
            advertised: testedCardMode,
            requestedDuration: testedDuration
        )
        testedCard.negotiated = CaptureNegotiatedReadback(
            format: testedCardMode.nativeFormat,
            deviceMinDuration: CMTime(value: 1_000_000, timescale: 25_000_000),
            deviceMaxDuration: CMTime(value: 1_000_000, timescale: 25_000_000),
            connections: [CaptureConnectionDurationReadback(
                endpoint: "diagnostic video output",
                minSupported: true,
                minDuration: testedDuration,
                maxSupported: true,
                maxDuration: testedDuration
            )],
            unavailableEndpoints: ["preview layer connection: unavailable to capture worker"]
        )
        testedCard.delivered = testedCardMode.nativeFormat
        testedCard.deliveredSourceFPS = 24.97
        testedCard.deliveredSourceIntervals = 1_329
        let testedCardReport = testedCard.summary
        precondition(testedCardReport.contains("duration 1000000/60000240@0#1")
                     && testedCardReport.contains("device duration 1000000/25000000@0#1…1000000/25000000@0#1")
                     && testedCardReport.contains("diagnostic video output: min 1000000/60000240@0#1, max 1000000/60000240@0#1")
                     && testedCardReport.contains("preview layer connection: unavailable to capture worker")
                     && testedCardReport.contains("source PTS cadence 24.97 fps from 1329 source intervals; not display FPS")
                     && testedCardReport.contains("DISCREPANCY: negotiated device minimum duration differs from pre-start request")
                     && testedCardReport.contains("DISCREPANCY: delivered source PTS cadence differs from pre-start requested cadence"))
        print("PASS: tested-card diagnostics preserve requested 60.00024 FPS versus delivered 24.97 source cadence")

        var nativeDefaultCadence = CaptureNegotiationDiagnostics(advertised: nil, requestedDuration: nil)
        nativeDefaultCadence.negotiated = CaptureNegotiatedReadback(
            format: ranged.nativeFormat,
            deviceMinDuration: CMTime(value: 1, timescale: 60),
            deviceMaxDuration: CMTime(value: 1, timescale: 60),
            connections: [],
            unavailableEndpoints: []
        )
        nativeDefaultCadence.delivered = ranged.nativeFormat
        nativeDefaultCadence.deliveredSourceFPS = 25
        nativeDefaultCadence.deliveredSourceIntervals = 30
        precondition(nativeDefaultCadence.summary.contains("DISCREPANCY: delivered source PTS cadence differs from post-start negotiated cadence"))
        print("PASS: native-default delivery cadence is compared with fixed post-start readback")

        let controlled = ControlledVideoConnection()
        controlled.isVideoMaxFrameDurationSupported = false
        let readback = CaptureWorker.readConnectionDurations([
            (endpoint: "diagnostic video output", connection: controlled)
        ])
        precondition(readback.count == 1
                     && readback[0].endpoint == "diagnostic video output"
                     && readback[0].minSupported
                     && readback[0].minDuration?.value == 1
                     && readback[0].minDuration?.timescale == 25
                     && !readback[0].maxSupported
                     && readback[0].maxDuration == nil
                     && controlled.minimumReads == 1
                     && controlled.maximumReads == 0)
        print("PASS: unsupported connection values are never read and known endpoint identity is preserved")

        let lifecycleWorker = CaptureWorker()
        let recorder = EventRecorder()
        lifecycleWorker.onEvent = { recorder.record($0) }
        lifecycleWorker.beginNegotiation(advertised: ranged, requestedDuration: rangedRequest, generation: 41)
        var started = false
        let didStart = lifecycleWorker.startAndPublishPostStart(
            generation: 41,
            start: { started = true; return true },
            readback: {
                precondition(started)
                return CaptureNegotiatedReadback(
                    format: ranged.nativeFormat,
                    deviceMinDuration: rangedRequest,
                    deviceMaxDuration: rangedRequest,
                    connections: [],
                    unavailableEndpoints: ["preview layer connection: unavailable to capture worker"]
                )
            }
        )
        precondition(didStart)
        lifecycleWorker.recordDelivered(
            format: ranged.nativeFormat,
            sourceFPS: 25,
            sourceIntervals: 30,
            generation: 41
        )
        let lifecycle = recorder.summaries
        precondition(lifecycle.count == 3
                     && lifecycle[0].contains("Post-start readback: pending")
                     && lifecycle[1].contains("Post-start readback: 1920 × 1080")
                     && lifecycle[2].contains("DISCREPANCY: delivered source PTS cadence differs"))
        print("PASS: production worker lifecycle emits ordered pre-start, post-start, and delivered diagnostics")

        let fallbackWorker = CaptureWorker()
        let fallbackRecorder = EventRecorder()
        fallbackWorker.onEvent = { fallbackRecorder.record($0) }
        fallbackWorker.beginNegotiation(advertised: nil, requestedDuration: nil, generation: 42)
        precondition(fallbackWorker.startAndPublishPostStart(
            generation: 42,
            start: { true },
            readback: {
                CaptureNegotiatedReadback(
                    format: nv12.nativeFormat,
                    deviceMinDuration: CMTime(value: 1, timescale: 25),
                    deviceMaxDuration: CMTime(value: 1, timescale: 25),
                    connections: [],
                    unavailableEndpoints: []
                )
            }
        ))
        fallbackWorker.recordDelivered(format: nv12.nativeFormat, sourceFPS: 25, sourceIntervals: 30, generation: 42)
        guard let fallback = fallbackRecorder.summaries.last else { preconditionFailure("missing fallback diagnostics") }
        precondition(fallback.contains("Advertised: unavailable; device native default")
                     && fallback.contains("Pre-start request: unavailable; device native default")
                     && fallback.contains("Post-start readback: 1920 × 1080")
                     && fallback.contains("Delivered: 1920 × 1080"))
        print("PASS: native-default fallback still reports post-start and delivered evidence")
    }
}

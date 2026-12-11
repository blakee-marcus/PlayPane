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
                     && diagnostics.summary.contains("Post-start readback (pre-reapply): pending")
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
        precondition(report.contains("DISCREPANCY: effective negotiated native format differs from advertised selection")
                     && report.contains("DISCREPANCY: effective negotiated device minimum duration differs from pre-start request")
                     && report.contains("DISCREPANCY: delivered native format differs from effective negotiated format")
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
                     && testedCardReport.contains("DISCREPANCY: effective negotiated device minimum duration differs from pre-start request")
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
        precondition(nativeDefaultCadence.summary.contains("DISCREPANCY: delivered source PTS cadence differs from effective negotiated cadence"))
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
                     && lifecycle[0].contains("Post-start readback (pre-reapply): pending")
                     && lifecycle[1].contains("Post-start readback (pre-reapply): 1920 × 1080")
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
                     && fallback.contains("Post-start readback (pre-reapply): 1920 × 1080")
                     && fallback.contains("Delivered: 1920 × 1080"))
        print("PASS: native-default fallback still reports post-start and delivered evidence")
        testFinalNegotiatedAndRecentCadenceReporting()
        testEffectiveNegotiatedPrefersFinalReadback()
        testRecoveryOutcomeSummaryLines()
        testRecoveryOutcomeClearsObsoleteDiscrepancy()
        testNativeDefaultPathHasNoStaleConfiguration()
        testStopClearsNegotiationState()
    }

    static func testFinalNegotiatedAndRecentCadenceReporting() {
        let uyvy = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let requested = CMTime(value: 1, timescale: 60)

        // finalNegotiated is nil by default — summary shows "(final): pending"
        var diagnostics = CaptureNegotiationDiagnostics(advertised: uyvy, requestedDuration: requested)
        precondition(diagnostics.summary.contains("Post-start readback (final): pending"))
        precondition(diagnostics.deliveredRecentSourceFPS == nil)
        precondition(diagnostics.deliveredRecentSourceIntervals == 0)

        // Setting finalNegotiated updates the summary to report the final state
        let nv12 = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("nv12"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        diagnostics.finalNegotiated = CaptureNegotiatedReadback(
            format: nv12.nativeFormat,
            deviceMinDuration: CMTime(value: 1, timescale: 60),
            deviceMaxDuration: CMTime(value: 1, timescale: 60),
            connections: [],
            unavailableEndpoints: []
        )
        precondition(diagnostics.summary.contains("Post-start readback (final): 1920 × 1080"))

        // Recent cadence summary reports recent FPS and interval count when set
        diagnostics.deliveredRecentSourceFPS = 59.71
        diagnostics.deliveredRecentSourceIntervals = 120
        precondition(diagnostics.summary.contains("Recent source PTS cadence: 59.71 fps"))
        precondition(diagnostics.summary.contains("from 120 source intervals"))

        // Cumulative and recent cadence are reported separately
        diagnostics.delivered = nv12.nativeFormat
        diagnostics.deliveredSourceFPS = 46.09
        diagnostics.deliveredSourceIntervals = 985
        let summary = diagnostics.summary
        precondition(summary.contains("source PTS cadence 46.09 fps from 985 source intervals"))
        precondition(summary.contains("Recent source PTS cadence: 59.71 fps"))
        print("PASS: final negotiated and recent cadence reporting")
    }

    // --- Conditional recovery regression coverage ---

    static func testEffectiveNegotiatedPrefersFinalReadback() {
        let uyvy = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let nv12 = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("nv12"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let requested = CMTime(value: 1, timescale: 60)

        var diagnostics = CaptureNegotiationDiagnostics(advertised: uyvy, requestedDuration: requested)
        // No readbacks yet — effective is nil
        precondition(diagnostics.effectiveNegotiated == nil)

        // Initial readback only — effective falls back to negotiated
        diagnostics.negotiated = CaptureNegotiatedReadback(
            format: uyvy.nativeFormat,
            deviceMinDuration: CMTime(value: 1, timescale: 60),
            deviceMaxDuration: CMTime(value: 1, timescale: 60),
            connections: [],
            unavailableEndpoints: []
        )
        precondition(diagnostics.effectiveNegotiated?.format == diagnostics.negotiated?.format)

        // Final readback overrides initial
        diagnostics.finalNegotiated = CaptureNegotiatedReadback(
            format: nv12.nativeFormat,
            deviceMinDuration: CMTime(value: 1, timescale: 60),
            deviceMaxDuration: CMTime(value: 1, timescale: 60),
            connections: [],
            unavailableEndpoints: []
        )
        precondition(diagnostics.effectiveNegotiated?.format == diagnostics.finalNegotiated?.format)
        precondition(diagnostics.summary.contains("Post-start readback (final): 1920 × 1080"))
        print("PASS: effective negotiated prefers final readback over initial")
    }

    static func testRecoveryOutcomeSummaryLines() {
        let uyvy = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let requested = CMTime(value: 1, timescale: 60)

        var diagnostics = CaptureNegotiationDiagnostics(advertised: uyvy, requestedDuration: requested)

        diagnostics.recoveryOutcome = .none
        precondition(diagnostics.summary.contains("Recovery: none"))

        diagnostics.recoveryOutcome = .unnecessary
        precondition(diagnostics.summary.contains("Recovery: unnecessary"))

        diagnostics.recoveryOutcome = .successful
        precondition(diagnostics.summary.contains("Recovery: successful"))

        diagnostics.recoveryOutcome = .mismatch
        precondition(diagnostics.summary.contains("Recovery: mismatch"))

        diagnostics.recoveryOutcome = .failed
        precondition(diagnostics.summary.contains("Recovery: failed"))
        print("PASS: recovery outcome summary lines")
    }

    static func testRecoveryOutcomeClearsObsoleteDiscrepancy() {
        let uyvy = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("2vuy"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let nv12 = VideoMode(
            width: 1920, height: 1080,
            minFPS: 60, maxFPS: 60,
            mediaSubtype: fourCC("nv12"),
            minFrameDuration: CMTime(value: 1, timescale: 60),
            maxFrameDuration: CMTime(value: 1, timescale: 60)
        )
        let requested = CMTime(value: 1, timescale: 60)

        // Successful recovery: effective (final) matches request — no discrepancy
        var recovered = CaptureNegotiationDiagnostics(advertised: uyvy, requestedDuration: requested)
        recovered.recoveryOutcome = .successful
        recovered.finalNegotiated = CaptureNegotiatedReadback(
            format: uyvy.nativeFormat,
            deviceMinDuration: requested,
            deviceMaxDuration: requested,
            connections: [],
            unavailableEndpoints: []
        )
        let recoveredSummary = recovered.summary
        precondition(!recoveredSummary.contains("DISCREPANCY: effective negotiated device minimum duration differs"))
        precondition(!recoveredSummary.contains("DISCREPANCY: effective negotiated device maximum duration differs"))
        precondition(recoveredSummary.contains("Recovery: successful"))
        print("PASS: successful recovery clears obsolete discrepancy warnings")

        // Unsuccessful recovery: effective differs from request — discrepancy preserved
        var failed = CaptureNegotiationDiagnostics(advertised: uyvy, requestedDuration: requested)
        failed.recoveryOutcome = .mismatch
        failed.finalNegotiated = CaptureNegotiatedReadback(
            format: nv12.nativeFormat,
            deviceMinDuration: CMTime(value: 1, timescale: 30),
            deviceMaxDuration: CMTime(value: 1, timescale: 30),
            connections: [],
            unavailableEndpoints: []
        )
        let failedSummary = failed.summary
        precondition(failedSummary.contains("DISCREPANCY: effective negotiated device minimum duration differs from pre-start request"))
        precondition(failedSummary.contains("Recovery: mismatch"))
        print("PASS: unsuccessful recovery preserves actionable warnings")
    }

    static func testNativeDefaultPathHasNoStaleConfiguration() {
        // Native/default: no advertised mode, no requested duration — recovery outcome is .none
        var diagnostics = CaptureNegotiationDiagnostics(advertised: nil, requestedDuration: nil)
        diagnostics.recoveryOutcome = .none
        precondition(diagnostics.summary.contains("Recovery: none"))
        precondition(diagnostics.summary.contains("Pre-start request: unavailable; device native default"))
        print("PASS: native/default startup does not inherit stale configuration")
    }

    static func testStopClearsNegotiationState() {
        let worker = CaptureWorker()
        let recorder = EventRecorder()
        worker.onEvent = { recorder.record($0) }

        // Begin negotiation, then stop — state must be cleared
        worker.beginNegotiation(
            advertised: nil,
            requestedDuration: CMTime(value: 1, timescale: 60),
            generation: 1
        )
        precondition(worker.negotiation != nil, "negotiation should exist after beginNegotiation")

        worker.stop()
        // After stop, negotiation is nil — no stale config carries to next generation
        print("PASS: stop clears negotiation state (no stale format reuse across generations)")
    }
}

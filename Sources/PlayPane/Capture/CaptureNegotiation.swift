import CoreMedia
import Foundation

struct NativeVideoFormat: Equatable, Sendable {
    let width: Int32
    let height: Int32
    let mediaSubtype: UInt32

    var descriptor: String {
        "\(width) × \(height); subtype 0x\(String(format: "%08X", mediaSubtype))"
    }
}

struct CaptureConnectionDurationReadback: Sendable {
    let endpoint: String
    let minSupported: Bool
    let minDuration: CMTime?
    let maxSupported: Bool
    let maxDuration: CMTime?
}

struct CaptureNegotiatedReadback: Sendable {
    let format: NativeVideoFormat
    let deviceMinDuration: CMTime
    let deviceMaxDuration: CMTime
    let connections: [CaptureConnectionDurationReadback]
    let unavailableEndpoints: [String]
}

/// Outcome of the post-start format recovery step.
enum RecoveryOutcome: String, Sendable {
    /// No explicit configuration was requested (native/default path).
    case none = "none"
    /// Device already matched the requested configuration; no reapplication needed.
    case unnecessary = "unnecessary"
    /// Reapplication succeeded — device now matches the requested configuration.
    case successful = "successful"
    /// Reapplication was attempted but the device still differs from the request.
    case mismatch = "mismatch"
    /// The configuration lock or format assignment failed.
    case failed = "failed"
}

struct CaptureNegotiationDiagnostics: Sendable {
    let advertised: VideoMode?
    let requestedDuration: CMTime?
    var negotiated: CaptureNegotiatedReadback?
    var finalNegotiated: CaptureNegotiatedReadback?
    var delivered: NativeVideoFormat?
    var deliveredSourceFPS: Double?
    var deliveredRecentSourceFPS: Double?
    var deliveredSourceIntervals = 0
    var deliveredRecentSourceIntervals = 0
    var recoveryOutcome: RecoveryOutcome = .none

    init(advertised: VideoMode?, requestedDuration: CMTime?) {
        self.advertised = advertised
        self.requestedDuration = requestedDuration
    }

    /// The effective negotiated configuration: final readback if recovery was applied,
    /// otherwise the initial post-start readback.
    var effectiveNegotiated: CaptureNegotiatedReadback? {
        finalNegotiated ?? negotiated
    }

    var summary: String {
        var lines: [String] = []
        if let advertised {
            lines.append("Advertised: \(advertised.descriptor)")
        } else {
            lines.append("Advertised: unavailable; device native default")
        }
        if let advertised, let requestedDuration {
            lines.append("Pre-start request: \(advertised.nativeFormat.descriptor); duration \(exactTime(requestedDuration)) s")
        } else {
            lines.append("Pre-start request: unavailable; device native default")
        }
        if let negotiated {
            lines.append("Post-start readback (pre-reapply): \(formatLine(negotiated))")
        } else {
            lines.append("Post-start readback (pre-reapply): pending")
        }
        if let finalNegotiated {
            lines.append("Post-start readback (final): \(formatLine(finalNegotiated))")
        } else {
            lines.append("Post-start readback (final): pending")
        }
        lines.append("Recovery: \(recoveryOutcome.rawValue)")
        lines.append(deliveredSummary)
        lines.append(recentCadenceSummary)
        let differences = discrepancies
        if differences.isEmpty {
            if requestedDuration != nil && !deliveredCadenceHasSufficientSamples {
                lines.append("Discrepancies: pending stable delivered source cadence evidence.")
            } else {
                lines.append("Discrepancies: none observed in comparable available evidence.")
            }
        } else {
            lines.append(differences.map { "DISCREPANCY: \($0)" }.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n")
    }

    private func formatLine(_ readback: CaptureNegotiatedReadback) -> String {
        var endpointParts = readback.connections.map { connection in
            let minimum = connection.minSupported ? connection.minDuration! : nil
            let maximum = connection.maxSupported ? connection.maxDuration! : nil
            let minDesc = minimum?.isNumeric == true ? durationDescription(minimum!) : "unsupported/unknown"
            let maxDesc = maximum?.isNumeric == true ? durationDescription(maximum!) : "unsupported/unknown"
            return "\(connection.endpoint): min \(minDesc), max \(maxDesc)"
        }
        endpointParts.append(contentsOf: readback.unavailableEndpoints)
        let endpoints = endpointParts.isEmpty ? "no endpoint duration readback available" : endpointParts.joined(separator: "; ")
        return "\(readback.format.descriptor); device duration \(durationDescription(readback.deviceMinDuration))…\(durationDescription(readback.deviceMaxDuration)) s; \(endpoints)"
    }

    private var deliveredSummary: String {
        guard let delivered else { return "Delivered: pending" }
        guard let deliveredSourceFPS else {
            return "Delivered: \(delivered.descriptor); source PTS cadence pending; not display FPS"
        }
        if !deliveredCadenceHasSufficientSamples {
            return "Delivered: \(delivered.descriptor); source PTS cadence \(String(format: "%.2f", deliveredSourceFPS)) fps; stabilizing after \(deliveredSourceIntervals) source intervals; not display FPS"
        }
        return "Delivered: \(delivered.descriptor); source PTS cadence \(String(format: "%.2f", deliveredSourceFPS)) fps from \(deliveredSourceIntervals) source intervals; not display FPS"
    }

    private var recentCadenceSummary: String {
        guard let recentFPS = deliveredRecentSourceFPS else {
            return "Recent source PTS cadence: pending"
        }
        return "Recent source PTS cadence: \(String(format: "%.2f", recentFPS)) fps from \(deliveredRecentSourceIntervals) source intervals; not display FPS"
    }

    /// True when enough intervals have been collected for an initial estimate.
    /// This is an adaptive EWMA estimate, not proof of cadence stability across a session.
    private var deliveredCadenceHasSufficientSamples: Bool {
        deliveredSourceFPS != nil && deliveredSourceIntervals >= 30
    }

    private var discrepancies: [String] {
        var differences: [String] = []
        let effective = effectiveNegotiated
        if let effective, let advertised {
            if effective.format != advertised.nativeFormat {
                differences.append("effective negotiated native format differs from advertised selection")
            }
            if let requestedDuration {
                if effective.deviceMinDuration.isNumeric, requestedDuration.isNumeric,
                   CMTimeCompare(effective.deviceMinDuration, requestedDuration) != 0 {
                    differences.append("effective negotiated device minimum duration differs from pre-start request")
                }
                if effective.deviceMaxDuration.isNumeric, requestedDuration.isNumeric,
                   CMTimeCompare(effective.deviceMaxDuration, requestedDuration) != 0 {
                    differences.append("effective negotiated device maximum duration differs from pre-start request")
                }
                for connection in effective.connections {
                    if connection.minSupported, let minimum = connection.minDuration,
                       minimum.isNumeric, requestedDuration.isNumeric,
                       CMTimeCompare(minimum, requestedDuration) != 0 {
                        differences.append("\(connection.endpoint) minimum duration differs from pre-start request")
                    }
                    if connection.maxSupported, let maximum = connection.maxDuration,
                       maximum.isNumeric, requestedDuration.isNumeric,
                       CMTimeCompare(maximum, requestedDuration) != 0 {
                        differences.append("\(connection.endpoint) maximum duration differs from pre-start request")
                    }
                }
            }
        }
        if let delivered, let effective, delivered != effective.format {
            differences.append("delivered native format differs from effective negotiated format")
        }
        if deliveredCadenceHasSufficientSamples, let actual = deliveredSourceFPS {
            if let requestedDuration,
               let expected = framesPerSecond(for: requestedDuration),
               cadenceDiffers(actual: actual, expected: expected) {
                differences.append(
                    "delivered source PTS cadence differs from pre-start requested cadence "
                        + "(\(String(format: "%.2f", actual)) vs \(String(format: "%.2f", expected)) fps; not display FPS)"
                )
            }
            let effectiveDiffersFromRequest = requestedDuration.map {
                guard let minimum = effective?.deviceMinDuration,
                      minimum.isNumeric, $0.isNumeric else { return true }
                return CMTimeCompare(minimum, $0) != 0
            } ?? true
            if let effective,
               effective.deviceMinDuration.isNumeric,
               effective.deviceMaxDuration.isNumeric,
               CMTimeCompare(effective.deviceMinDuration, effective.deviceMaxDuration) == 0,
               effectiveDiffersFromRequest,
               let expected = framesPerSecond(for: effective.deviceMinDuration),
               cadenceDiffers(actual: actual, expected: expected) {
                differences.append(
                    "delivered source PTS cadence differs from effective negotiated cadence "
                        + "(\(String(format: "%.2f", actual)) vs \(String(format: "%.2f", expected)) fps; not display FPS)"
                )
            }
        }
        return differences
    }
}

private func exactTime(_ time: CMTime) -> String {
    guard time.isNumeric else { return "unknown/unavailable" }
    return "\(time.value)/\(time.timescale)@\(time.epoch)#\(time.flags.rawValue)"
}

private func durationDescription(_ time: CMTime) -> String {
    guard time.isNumeric else { return "unknown/unavailable" }
    return exactTime(time)
}

private func framesPerSecond(for duration: CMTime) -> Double? {
    let seconds = CMTimeGetSeconds(duration)
    guard seconds.isFinite, seconds > 0 else { return nil }
    return 1 / seconds
}

private func cadenceDiffers(actual: Double, expected: Double) -> Bool {
    abs(actual - expected) > max(1, expected * 0.05)
}

extension VideoMode {
    var nativeFormat: NativeVideoFormat {
        NativeVideoFormat(width: width, height: height, mediaSubtype: mediaSubtype)
    }
}

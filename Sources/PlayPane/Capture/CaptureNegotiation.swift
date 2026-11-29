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

struct CaptureNegotiationDiagnostics: Sendable {
    let advertised: VideoMode?
    let requestedDuration: CMTime?
    var negotiated: CaptureNegotiatedReadback?
    var delivered: NativeVideoFormat?
    var deliveredSourceFPS: Double?
    var deliveredSourceIntervals = 0

    init(advertised: VideoMode?, requestedDuration: CMTime?) {
        self.advertised = advertised
        self.requestedDuration = requestedDuration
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
            var endpointParts = negotiated.connections.map { connection in
                let minimum = connection.minSupported ? connection.minDuration! : nil
                let maximum = connection.maxSupported ? connection.maxDuration! : nil
                let minDesc = minimum?.isNumeric == true ? durationDescription(minimum!) : "unsupported/unknown"
                let maxDesc = maximum?.isNumeric == true ? durationDescription(maximum!) : "unsupported/unknown"
                return "\(connection.endpoint): min \(minDesc), max \(maxDesc)"
            }
            endpointParts.append(contentsOf: negotiated.unavailableEndpoints)
            let endpoints = endpointParts.isEmpty ? "no endpoint duration readback available" : endpointParts.joined(separator: "; ")
            lines.append("Post-start readback: \(negotiated.format.descriptor); device duration \(durationDescription(negotiated.deviceMinDuration))…\(durationDescription(negotiated.deviceMaxDuration)) s; \(endpoints)")
        } else {
            lines.append("Post-start readback: pending")
        }
        lines.append(deliveredSummary)
        let differences = discrepancies
        if differences.isEmpty {
            if requestedDuration != nil && !deliveredCadenceIsStable {
                lines.append("Discrepancies: pending stable delivered source cadence evidence.")
            } else {
                lines.append("Discrepancies: none observed in comparable available evidence.")
            }
        } else {
            lines.append(differences.map { "DISCREPANCY: \($0)" }.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n")
    }

    private var deliveredSummary: String {
        guard let delivered else { return "Delivered: pending" }
        guard let deliveredSourceFPS else {
            return "Delivered: \(delivered.descriptor); source PTS cadence pending; not display FPS"
        }
        if !deliveredCadenceIsStable {
            return "Delivered: \(delivered.descriptor); source PTS cadence \(String(format: "%.2f", deliveredSourceFPS)) fps; stabilizing after \(deliveredSourceIntervals) source intervals; not display FPS"
        }
        return "Delivered: \(delivered.descriptor); source PTS cadence \(String(format: "%.2f", deliveredSourceFPS)) fps from \(deliveredSourceIntervals) source intervals; not display FPS"
    }

    private var deliveredCadenceIsStable: Bool {
        deliveredSourceFPS != nil && deliveredSourceIntervals >= 30
    }

    private var discrepancies: [String] {
        var differences: [String] = []
        if let negotiated, let advertised {
            if negotiated.format != advertised.nativeFormat {
                differences.append("negotiated native format differs from advertised selection")
            }
            if let requestedDuration {
                if negotiated.deviceMinDuration.isNumeric, requestedDuration.isNumeric,
                   CMTimeCompare(negotiated.deviceMinDuration, requestedDuration) != 0 {
                    differences.append("negotiated device minimum duration differs from pre-start request")
                }
                if negotiated.deviceMaxDuration.isNumeric, requestedDuration.isNumeric,
                   CMTimeCompare(negotiated.deviceMaxDuration, requestedDuration) != 0 {
                    differences.append("negotiated device maximum duration differs from pre-start request")
                }
                for connection in negotiated.connections {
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
        if let delivered, let negotiated, delivered != negotiated.format {
            differences.append("delivered native format differs from negotiated format")
        }
        if deliveredCadenceIsStable, let actual = deliveredSourceFPS {
            if let requestedDuration,
               let expected = framesPerSecond(for: requestedDuration),
               cadenceDiffers(actual: actual, expected: expected) {
                differences.append(
                    "delivered source PTS cadence differs from pre-start requested cadence "
                        + "(\(String(format: "%.2f", actual)) vs \(String(format: "%.2f", expected)) fps; not display FPS)"
                )
            }
            let negotiatedDiffersFromRequest = requestedDuration.map {
                guard let minimum = negotiated?.deviceMinDuration,
                      minimum.isNumeric, $0.isNumeric else { return true }
                return CMTimeCompare(minimum, $0) != 0
            } ?? true
            if let negotiated,
               negotiated.deviceMinDuration.isNumeric,
               negotiated.deviceMaxDuration.isNumeric,
               CMTimeCompare(negotiated.deviceMinDuration, negotiated.deviceMaxDuration) == 0,
               negotiatedDiffersFromRequest,
               let expected = framesPerSecond(for: negotiated.deviceMinDuration),
               cadenceDiffers(actual: actual, expected: expected) {
                differences.append(
                    "delivered source PTS cadence differs from post-start negotiated cadence "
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

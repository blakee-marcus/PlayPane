@preconcurrency import AVFoundation
import CoreAudio
import Foundation

/// Read-only: never requests permissions, opens an input, or locks/changes a device.
@main
struct VideoCapabilities {
    static func main() throws {
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
        let reports: [[String: Any]] = devices.filter {
            UInt32(bitPattern: $0.transportType) == kAudioDeviceTransportTypeUSB
        }.map { device in
            let options = device.formats.flatMap { f in f.videoSupportedFrameRateRanges.map { (f, $0) } }
            let modes = options.map { format, range in
                let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                return VideoMode(
                    width: size.width,
                    height: size.height,
                    minFPS: range.minFrameRate,
                    maxFPS: range.maxFrameRate,
                    mediaSubtype: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                    minFrameDuration: range.minFrameDuration,
                    maxFrameDuration: range.maxFrameDuration
                )
            }
            let active = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            var report: [String: Any] = [
                "name": device.localizedName, "id": device.uniqueID,
                "activeWidth": active.width, "activeHeight": active.height,
                "activeMinDurationSeconds": CMTimeGetSeconds(device.activeVideoMinFrameDuration),
                "activeMaxDurationSeconds": CMTimeGetSeconds(device.activeVideoMaxFrameDuration),
                "advertisedModes": modes.map { m in
                    [
                        "width": Double(m.width), "height": Double(m.height),
                        "minFPS": m.minFPS, "maxFPS": m.maxFPS,
                        "descriptorID": m.descriptorID, "descriptor": m.descriptor
                    ]
                }
            ]
            if let index = VideoMode.preferredIndex(in: modes) {
                let mode = modes[index]
                report["recommended"] = [
                    "width": Double(mode.width), "height": Double(mode.height),
                    "targetFPS": mode.targetFPS, "descriptorID": mode.descriptorID
                ]
            }
            return report
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "evidence": "Advertised capabilities only; not measured delivery or presentation FPS.",
            "devices": reports
        ], options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}

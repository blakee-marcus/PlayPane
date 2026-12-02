import CoreMedia
import Foundation

/// Advertised capability only; delivery and presentation must be measured separately.
struct VideoMode: Sendable {
    let width: Int32
    let height: Int32
    let minFPS: Double
    let maxFPS: Double
    let mediaSubtype: UInt32
    let minFrameDuration: CMTime
    let maxFrameDuration: CMTime

    init(width: Int32, height: Int32, minFPS: Double, maxFPS: Double,
         mediaSubtype: UInt32 = 0, minFrameDuration: CMTime = .invalid,
         maxFrameDuration: CMTime = .invalid) {
        self.width = width
        self.height = height
        self.minFPS = minFPS
        self.maxFPS = maxFPS
        self.mediaSubtype = mediaSubtype
        self.minFrameDuration = minFrameDuration
        self.maxFrameDuration = maxFrameDuration
    }

    var targetFPS: Double { max(minFPS, min(60, maxFPS)) }

    /// Stable native identity: no enumeration index and no rounded frame rate.
    var descriptorID: String {
        "\(width)x\(height):subtype=\(String(format: "%08X", mediaSubtype)):"
            + "fps=\(String(format: "%016llX", minFPS.bitPattern))-\(String(format: "%016llX", maxFPS.bitPattern)):"
            + "duration=\(Self.exactTime(minFrameDuration))-\(Self.exactTime(maxFrameDuration))"
    }

    var descriptor: String {
        "\(width) × \(height); subtype \(Self.fourCC(mediaSubtype)); "
            + "rate \(String(format: "%.17g", minFPS))…\(String(format: "%.17g", maxFPS)) fps; "
            + "duration \(Self.exactTime(minFrameDuration))…\(Self.exactTime(maxFrameDuration)) s"
    }

    var menuLabel: String {
        let rate = minFPS == maxFPS
            ? String(format: "%.2f fps", maxFPS)
            : String(format: "%.2f–%.2f fps", minFPS, maxFPS)
        return "\(width) × \(height) · \(rate) · \(Self.conciseFourCC(mediaSubtype))"
    }

    static func selectableModes(from modes: [VideoMode]) -> [VideoMode] {
        var seen = Set<String>()
        return modes.filter { seen.insert($0.descriptorID).inserted }
    }

    private static func exactTime(_ time: CMTime) -> String {
        "\(time.value)/\(time.timescale)@\(time.epoch)#\(time.flags.rawValue)"
    }

    private static func conciseFourCC(_ value: UInt32) -> String {
        let bytes = [UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
        return bytes.allSatisfy { (32...126).contains($0) }
            ? String(bytes: bytes, encoding: .ascii)!
            : "0x\(String(format: "%08X", value))"
    }

    private static func fourCC(_ value: UInt32) -> String {
        let bytes = [UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
        let printable = bytes.allSatisfy { (32...126).contains($0) }
        return printable ? "'\(String(bytes: bytes, encoding: .ascii)!)' (0x\(String(format: "%08X", value)))"
            : "0x\(String(format: "%08X", value))"
    }

    static func preferredIndex(in modes: [VideoMode]) -> Int? {
        let valid = modes.indices.filter {
            let m = modes[$0]
            return m.width > 0 && m.height > 0 && m.minFPS.isFinite && m.maxFPS.isFinite
                && m.minFPS > 0 && m.maxFPS >= m.minFPS
        }
        // Bound decode/bandwidth cost when normal console resolutions are available.
        let bounded = valid.filter { modes[$0].width <= 1920 && modes[$0].height <= 1080 }
        let candidates = bounded.isEmpty ? valid : bounded
        return candidates.max { a, b in
            let x = modes[a], y = modes[b]
            let x60 = abs(x.targetFPS - 60) < 1, y60 = abs(y.targetFPS - 60) < 1
            if x60 != y60 { return !x60 }
            if !x60 && x.targetFPS != y.targetFPS { return x.targetFPS < y.targetFPS }
            let xWide = abs(Double(x.width) / Double(x.height) - 16.0 / 9) < 0.02
            let yWide = abs(Double(y.width) / Double(y.height) - 16.0 / 9) < 0.02
            if xWide != yWide { return !xWide }
            let xArea = Int64(x.width) * Int64(x.height), yArea = Int64(y.width) * Int64(y.height)
            if xArea != yArea { return xArea < yArea }
            if abs(x.maxFPS - 60) != abs(y.maxFPS - 60) { return abs(x.maxFPS - 60) > abs(y.maxFPS - 60) }
            return a > b
        }
    }
}

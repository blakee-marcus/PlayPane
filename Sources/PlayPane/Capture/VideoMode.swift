import Foundation

/// Advertised capability only; delivery and presentation must be measured separately.
struct VideoMode: Sendable {
    let width: Int32
    let height: Int32
    let minFPS: Double
    let maxFPS: Double

    var targetFPS: Double { max(minFPS, min(60, maxFPS)) }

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

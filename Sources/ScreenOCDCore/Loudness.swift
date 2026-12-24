import Foundation

/// Making loudspeakers equally loud by ear: the first one stays, the others are set one after the other.
public struct Loudness: Equatable, Sendable {
    public let before: [Double]
    public private(set) var volumes: [Double]
    public private(set) var target = 1

    /// `volumes` are 0 to 1. Nil with fewer than two loudspeakers.
    public init?(volumes: [Double]) {
        guard volumes.count > 1 else { return nil }
        before = volumes
        // Too quiet to compare: start where it can be heard. Never louder than somebody has set it by more than that.
        self.volumes = volumes.map { max($0, 0.25) }
    }

    public var steps: Int { volumes.count - 1 }

    public mutating func change(by d: Double) { volumes[target] = min(max(volumes[target] + d, 0), 1) }

    /// False when all of them are done.
    public mutating func next() -> Bool {
        guard target < volumes.count - 1 else { return false }
        target += 1
        return true
    }

    /// Soft noise with as much in every octave, as ears like it, without lows that small loudspeakers cannot play.
    /// Fades at both ends, so that it does not click.
    public static func noise(seconds: Double, rate: Double, level: Double = 0.1, seed: UInt64 = 7) -> [Float] {
        var x = seed, b = [0.0, 0.0, 0.0], low = 0.0
        let n = Int(seconds * rate), fade = Int(0.03 * rate)
        var out = (0..<n).map { _ -> Double in
            x ^= x << 13; x ^= x >> 7; x ^= x << 17
            let white = Double(x % 2_000_001) / 1_000_000 - 1
            // Paul Kellet's three-pole pink filter.
            b[0] = 0.99765 * b[0] + white * 0.0990460
            b[1] = 0.96300 * b[1] + white * 0.2965164
            b[2] = 0.57000 * b[2] + white * 1.0526913
            let pink = b[0] + b[1] + b[2] + white * 0.1848
            low += (pink - low) * 2 * .pi * 250 / rate
            return pink - low
        }
        let rms = (out.reduce(0) { $0 + $1 * $1 } / Double(max(n, 1))).squareRoot()
        guard rms > 0 else { return out.map(Float.init) }
        for i in out.indices {
            let edge = min(1, Double(min(i, n - 1 - i)) / Double(max(fade, 1)))
            out[i] = min(max(out[i] / rms * level * edge, -1), 1)
        }
        return out.map(Float.init)
    }
}

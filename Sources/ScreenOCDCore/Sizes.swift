import CoreGraphics
import Foundation

/// A size a display can be set to, in points.
public struct Mode: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var hz: Double

    public init(width: Int, height: Int, hz: Double) {
        self.width = width
        self.height = height
        self.hz = hz
    }
}

/// Which sizes make text and windows equally large on every display.
public enum Sizes {
    public struct Option: Equatable {
        public let modes: [Mode]        // one for each display
        /// How much larger the largest text is than the smallest; 0.01 is one percent.
        public let difference: Double
    }

    /// Real heights of the displays, the first one being 1. They come from the lines matched by eye,
    /// not from the sizes the displays report. Nil when a display is not linked to the others.
    public static func heights(_ d: [Display], matches: [Match]) -> [Double]? {
        guard !d.isEmpty else { return nil }
        var h = [Double?](repeating: nil, count: d.count)
        h[0] = 1
        var queue = [0]
        while !queue.isEmpty {
            let i = queue.removeFirst()
            for j in d.indices where h[j] == nil {
                for axis in [Axis.vertical, .horizontal] {
                    guard h[j] == nil, let m = Layout.map(from: d[i], to: d[j], axis: axis, matches: matches) else { continue }
                    // The same stretch of desk is `slope` times as large a part of j as of i.
                    let slope = m.there(1) - m.there(0)
                    var ratio = 1 / slope
                    if axis == .horizontal {
                        ratio *= Double((d[j].frame.height / d[j].frame.width) / (d[i].frame.height / d[i].frame.width))
                    }
                    h[j] = h[i]! * ratio
                    queue.append(j)
                }
            }
        }
        return h.contains(nil) ? nil : h.compactMap { $0 }
    }

    public static func difference(_ modes: [Mode], heights: [Double]) -> Double {
        let density = zip(modes, heights).map { Double($0.height) / $1 }
        guard let lo = density.min(), let hi = density.max(), lo > 0 else { return .infinity }
        return hi / lo - 1
    }

    /// Up to one option for each display that stays as it is, and the one with the most room. Nearest to equal first.
    public static func options(current: [Mode], available: [[Mode]], heights: [Double], limit: Double = 0.03) -> [Option] {
        func fit(_ density: Double, keeping kept: Int? = nil) -> Option {
            let modes = current.indices.map { i -> Mode in
                if i == kept { return current[i] }
                return available[i].min { abs(Double($0.height) / heights[i] - density) < abs(Double($1.height) / heights[i] - density) } ?? current[i]
            }
            return Option(modes: modes, difference: difference(modes, heights: heights))
        }
        var found = current.indices.map { fit(Double(current[$0].height) / heights[$0], keeping: $0) }
        let all = available.enumerated().flatMap { i, ms in ms.map { Double($0.height) / heights[i] } }.sorted(by: >)
        if let roomy = all.lazy.map({ fit($0) }).first(where: { $0.difference <= 0.01 }) { found.append(roomy) }
        var out: [Option] = []
        for o in found.sorted(by: { $0.difference < $1.difference }) where o.difference <= limit && o.modes != current && !out.contains(where: { $0.modes == o.modes }) {
            out.append(o)
        }
        return out
    }
}

/// Brightness and, where the monitor offers it, the strength of red, green and blue. In the display's own units.
public struct Level: Codable, Equatable, Sendable {
    public var brightness: Double
    public var rgb: [Double]?

    public init(brightness: Double, rgb: [Double]? = nil) {
        self.brightness = brightness
        self.rgb = rgb
    }

    /// Turning colours down only: turned up beyond where they were, bright areas would lose detail.
    public static func gains(from base: [Double], warm: Double, green: Double) -> [Double] {
        let shift = [warm, green, -warm], top = shift.max()!
        return zip(base, shift).map { max(0, $0 + $1 - top) }
    }
}

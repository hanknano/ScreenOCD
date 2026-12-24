import Foundation

/// How bright a monitor has to be beside a display that adjusts itself to the light in the room. Learned from the
/// moments someone made them look equal; one is enough, a second one at another time of day makes it exact.
public struct Follow: Codable, Equatable, Sendable {
    /// Leader and follower, both 0 to 1, darkest first.
    public private(set) var points: [[Double]] = []

    public init() {}

    public mutating func learn(leader: Double, own: Double) {
        guard leader > 0.01, (0...1).contains(own) else { return }
        // The latest word counts: it replaces what was said nearby and what contradicts it.
        points.removeAll { p in
            guard p.count == 2, abs(p[0] - leader) >= 0.12 else { return true }
            return p[0] < leader ? p[1] > own : p[1] < own
        }
        points.append([leader, own])
        points.sort { $0[0] < $1[0] }
    }

    /// Straight between two points, in proportion outside them.
    public func own(at leader: Double) -> Double? {
        guard let first = points.first, let last = points.last else { return nil }
        let v: Double
        if leader <= first[0] {
            v = first[1] * leader / first[0]
        } else if leader >= last[0] {
            v = last[1] * leader / last[0]
        } else {
            let i = points.firstIndex { $0[0] >= leader }!, a = points[i - 1], b = points[i]
            v = a[1] + (b[1] - a[1]) * (leader - a[0]) / (b[0] - a[0])
        }
        return min(max(v, 0), 1)
    }
}

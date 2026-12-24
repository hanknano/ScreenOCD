import CoreGraphics
import Foundation

/// A connected display. Frames are in global coordinates: points, origin top left, y down.
public struct Display: Equatable, Sendable {
    public let id: String
    public let name: String
    public var frame: CGRect
    /// The size the display reports. Often a few percent off, so it only places the first guess of a line.
    public let reportedMM: CGSize

    public init(id: String, name: String, frame: CGRect, reportedMM: CGSize = .zero) {
        self.id = id
        self.name = name
        self.frame = frame
        self.reportedMM = reportedMM
    }

    /// mm per point. Pixels are square, reported widths and heights often disagree: use the area.
    var mmPerPoint: CGFloat {
        let area = reportedMM.width * reportedMM.height
        return area > 0 ? (area / (frame.width * frame.height)).squareRoot() : 0.25
    }
}

/// The direction in which heights (or, for stacked displays, sideways positions) are compared.
public enum Axis: String, Codable {
    case vertical      // side by side: match heights
    case horizontal    // one above the other: match sideways positions

    func along(_ p: CGPoint) -> CGFloat { self == .vertical ? p.y : p.x }
    func across(_ p: CGPoint) -> CGFloat { self == .vertical ? p.x : p.y }
    func along(_ v: CGVector) -> CGFloat { self == .vertical ? v.dy : v.dx }
    func across(_ v: CGVector) -> CGFloat { self == .vertical ? v.dx : v.dy }
    func point(along: CGFloat, across: CGFloat) -> CGPoint {
        self == .vertical ? CGPoint(x: across, y: along) : CGPoint(x: along, y: across)
    }
    public func low(_ r: CGRect) -> CGFloat { self == .vertical ? r.minY : r.minX }
    func high(_ r: CGRect) -> CGFloat { self == .vertical ? r.maxY : r.maxX }
    public func length(_ r: CGRect) -> CGFloat { self == .vertical ? r.height : r.width }
    func near(_ r: CGRect) -> CGFloat { self == .vertical ? r.minX : r.minY }
    func far(_ r: CGRect) -> CGFloat { self == .vertical ? r.maxX : r.maxY }
}

/// Two displays that share an edge; `first` is the left or the upper one.
public struct Neighbours: Equatable {
    public let first: Int
    public let second: Int
    public let axis: Axis
}

/// What the eye said: two lines that are level on both displays, as fractions of each display's height
/// (width when stacked). Fractions keep it valid when the scaling changes.
public struct Match: Codable, Equatable {
    public var first: String
    public var second: String
    public var axis: Axis
    public var onFirst: [Double]
    public var onSecond: [Double]

    public init(first: String, second: String, axis: Axis, onFirst: [Double], onSecond: [Double]) {
        self.first = first
        self.second = second
        self.axis = axis
        self.onFirst = onFirst
        self.onSecond = onSecond
    }

    /// Two lines too close together, crossed over or a tenfold scale: a slip of the hand, not a measurement.
    public var isUsable: Bool {
        guard onFirst.count == 2, onSecond.count == 2, (onFirst + onSecond).allSatisfy(\.isFinite) else { return false }
        let a = onFirst[1] - onFirst[0], b = onSecond[1] - onSecond[0]
        return a > 0.02 && b > 0.02 && (0.1...10).contains(b / a)
    }

    func toSecond(_ f: Double) -> Double { onSecond[0] + (f - onFirst[0]) * (onSecond[1] - onSecond[0]) / (onFirst[1] - onFirst[0]) }
    func toFirst(_ f: Double) -> Double { onFirst[0] + (f - onSecond[0]) * (onFirst[1] - onFirst[0]) / (onSecond[1] - onSecond[0]) }
}

public enum Layout {
    static let slack: CGFloat = 1.5

    public static func neighbours(_ d: [Display]) -> [Neighbours] {
        var out: [Neighbours] = []
        for i in d.indices {
            for j in d.indices where i != j {
                for axis in [Axis.vertical, .horizontal] where abs(axis.far(d[i].frame) - axis.near(d[j].frame)) < slack {
                    let overlap = min(axis.high(d[i].frame), axis.high(d[j].frame)) - max(axis.low(d[i].frame), axis.low(d[j].frame))
                    if overlap > 1 { out.append(Neighbours(first: i, second: j, axis: axis)) }
                }
            }
        }
        return out
    }

    /// Whether the pointer can get to every display by itself.
    public static func isConnected(_ d: [Display]) -> Bool {
        let links = neighbours(d)
        var seen: Set<Int> = [0], queue = [0]
        while let i = queue.popLast() {
            for n in links where n.first == i || n.second == i {
                let j = n.first == i ? n.second : n.first
                if seen.insert(j).inserted { queue.append(j) }
            }
        }
        return seen.count >= d.count
    }

    /// Two fractions on the first display, well apart and inside what both displays probably cover, and a guess
    /// for the same heights on the second one. The guess trusts the current arrangement at the middle of the overlap.
    public static func guess(_ a: Display, _ b: Display, axis: Axis) -> Match {
        let lo = max(axis.low(a.frame), axis.low(b.frame)), hi = min(axis.high(a.frame), axis.high(b.frame))
        let mid = (lo + hi) / 2, k = Double(a.mmPerPoint / b.mmPerPoint)
        let la = Double(axis.length(a.frame)), lb = Double(axis.length(b.frame))
        let ma = Double(mid - axis.low(a.frame)), mb = Double(mid - axis.low(b.frame))
        // How far up and down from the middle both displays reach, in points of the first.
        let up = min(ma, mb / k), down = min(la - ma, (lb - mb) / k)
        let y = [ma - up * 0.6, ma + down * 0.6]
        return Match(first: a.id, second: b.id, axis: axis, onFirst: y.map { $0 / la }, onSecond: y.map { (mb + ($0 - ma) * k) / lb })
    }

    /// New origins so that macOS's own arrangement is right in the middle of each shared edge: windows dragged across
    /// land close to where they should. The main display stays at zero. Nil when nothing moves or displays would collide.
    public static func arranged(_ d: [Display], matches: [Match]) -> [CGPoint]? {
        guard let origins = place(d, links: neighbours(d), matches: matches)?.frames.map(\.origin) else { return nil }
        return zip(origins, d).contains { abs($0.x - $1.frame.minX) >= 1 || abs($0.y - $1.frame.minY) >= 1 } ? origins : nil
    }

    /// The displays side by side as the lines say, wherever macOS has them at the moment. Nil when a display has no lines.
    public static func together(_ d: [Display], matches: [Match]) -> [Display]? {
        let links = matches.compactMap { m -> Neighbours? in
            guard m.isUsable, let i = d.firstIndex(where: { $0.id == m.first }), let j = d.firstIndex(where: { $0.id == m.second }) else { return nil }
            return Neighbours(first: i, second: j, axis: m.axis)
        }
        guard let p = place(d, links: links, matches: matches), p.all else { return nil }
        return zip(d, p.frames).map { var x = $0; x.frame = $1; return x }
    }

    /// Origins with which the displays touch only at their corners. macOS then draws no part of the arrow on the display
    /// next door while the pointer is still on this one, at a height that would be wrong there, and never crosses by itself.
    public static func apart(_ d: [Display]) -> [CGPoint]? {
        guard let main = d.first(where: { $0.frame.origin == .zero }) else { return nil }
        var corner = CGPoint(x: main.frame.maxX, y: main.frame.maxY)
        return d.map { x in
            if x.id == main.id { return .zero }
            defer { corner.x += x.frame.width; corner.y += x.frame.height }
            return corner
        }
    }

    /// Whether somebody has put displays on another side of each other since the lines were matched.
    public static func contradicts(_ d: [Display], matches: [Match]) -> Bool {
        neighbours(d).contains { n in
            let pair: Set = [d[n.first].id, d[n.second].id], same = matches.filter { $0.isUsable && Set([$0.first, $0.second]) == pair }
            return !same.isEmpty && !same.contains { $0.first == d[n.first].id && $0.axis == n.axis }
        }
    }

    /// Whether macOS by itself takes the pointer across at the right height, all along every shared edge.
    public static func isEven(_ d: [Display], matches: [Match]) -> Bool {
        let links = neighbours(d)
        // Matched displays with a small gap between them: macOS would stop the pointer there.
        guard matches.allSatisfy({ m in
            guard m.isUsable, let i = d.firstIndex(where: { $0.id == m.first }), let j = d.firstIndex(where: { $0.id == m.second }) else { return true }
            return links.contains(Neighbours(first: i, second: j, axis: m.axis))
        }) else { return false }
        return links.allSatisfy { n in
            let a = d[n.first], b = d[n.second], ax = n.axis
            guard let m = map(from: a, to: b, axis: ax, matches: matches) else { return true }
            return [m.back(0), m.back(1)].map { min(max($0, 0), 1) }.allSatisfy { f in
                abs(ax.low(a.frame) + CGFloat(f) * ax.length(a.frame) - ax.low(b.frame) - CGFloat(m.there(f)) * ax.length(b.frame)) < Engine.close
            }
        }
    }

    private static func place(_ d: [Display], links: [Neighbours], matches: [Match]) -> (frames: [CGRect], all: Bool)? {
        guard let main = d.firstIndex(where: { $0.frame.origin == .zero }) else { return nil }
        var frames = d.map(\.frame), placed: Set<Int> = [main], queue = [main]
        while !queue.isEmpty {
            let i = queue.removeFirst()
            for n in links where n.first == i || n.second == i {
                let j = n.first == i ? n.second : n.first
                guard !placed.contains(j) else { continue }
                placed.insert(j)
                queue.append(j)
                let ax = n.axis, fi = frames[i], fj = frames[j]
                var along = ax.low(fj) + ax.low(fi) - ax.low(d[i].frame)
                if let m = map(from: d[i], to: d[j], axis: ax, matches: matches) {
                    let li = Double(ax.length(fi)), lj = Double(ax.length(fj))
                    // The part of display i that display j really covers, as fractions of i.
                    let ends = [m.back(0), m.back(1)].map { min(max($0, 0), 1) }
                    let f = (ends[0] + ends[1]) / 2
                    along = ax.low(fi) + CGFloat((f * li - m.there(f) * lj).rounded())
                }
                let across = n.first == i ? ax.far(fi) : ax.near(fi) - (ax.far(fj) - ax.near(fj))
                frames[j].origin = ax.point(along: along, across: across)
            }
        }
        for i in frames.indices { for j in frames.indices where i < j && frames[i].insetBy(dx: 1, dy: 1).intersects(frames[j].insetBy(dx: 1, dy: 1)) { return nil } }
        return (frames, placed.count == d.count)
    }

    static func map(from a: Display, to b: Display, axis: Axis, matches: [Match]) -> (there: (Double) -> Double, back: (Double) -> Double)? {
        if let m = matches.first(where: { $0.first == a.id && $0.second == b.id && $0.axis == axis && $0.isUsable }) { return (m.toSecond, m.toFirst) }
        if let m = matches.first(where: { $0.first == b.id && $0.second == a.id && $0.axis == axis && $0.isUsable }) { return (m.toFirst, m.toSecond) }
        return nil
    }
}

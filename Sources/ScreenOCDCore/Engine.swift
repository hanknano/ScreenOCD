import CoreGraphics
import Foundation

/// Decides, for each pointer move macOS reports, whether the pointer belongs somewhere else.
/// Two cases: macOS let it cross but at the wrong height, or macOS stopped it at an edge with nothing beside it.
public struct Engine {
    /// Side by side as they stand on the desk. All decisions are made here.
    public let displays: [Display]
    let matches: [Match]
    /// Where macOS has them when that is somewhere else, see `Layout.apart`.
    let real: [CGRect]?

    private var last: CGPoint?
    /// The same where macOS has it.
    private var lastReal: CGPoint?
    /// The last few reports on this display, for the speed. Several can arrive within a tenth of a millisecond.
    private var recent: [(at: TimeInterval, p: CGPoint)] = []
    /// A slide to the nearest end of a shorter display; going straight back undoes it.
    private var slide: (from: Int, origin: CGPoint, to: Int, landing: CGPoint)?
    private var waiting: (old: CGPoint, target: CGPoint, until: TimeInterval)?

    private var movedAt: TimeInterval = 0

    static let slideReach: CGFloat = 150
    /// A jump longer than this between two reports was made by another program (or a drag we do not watch).
    static let teleport: CGFloat = 64
    /// Reports that were on their way when we moved the pointer are still near the old place.
    static let settle: TimeInterval = 0.05
    /// How far ahead to look for the edge: longer than it takes to hear of a move and answer it (13 ms seen).
    static let ahead: TimeInterval = 0.016
    /// macOS is left alone when it is this close, half a millimetre: moving the pointer would show more than that.
    static let close: CGFloat = 3
    /// Matched displays this far apart in `displays` still count as touching.
    static let gap: CGFloat = 100
    /// Speed is measured over at least this long.
    static let span: TimeInterval = 0.006
    /// A slow pointer is taken across this many points early: its reports are far apart and uneven.
    static let margin: CGFloat = 2
    /// How far inside it lands, more than the margin, or a trembling hand would send it back and forth.
    static let inside: CGFloat = 5

    public init(displays: [Display], matches: [Match], real: [CGRect]? = nil) {
        self.real = real
        self.displays = displays
        self.matches = matches
    }

    /// The pointer has been moved to where `move` said. Reports made before this moment are about the old place.
    public mutating func moved(at time: TimeInterval) {
        movedAt = time
        waiting?.until = time + Self.settle
    }

    public mutating func move(to p: CGPoint, delta: CGVector, now: TimeInterval) -> CGPoint? {
        guard let real else { return decide(p, delta: delta, now: now) }
        func shift(_ p: CGPoint, _ a: CGRect, _ b: CGRect) -> CGPoint { CGPoint(x: p.x - a.minX + b.minX, y: p.y - a.minY + b.minY) }
        guard let i = real.firstIndex(where: { $0.contains(p) }) else { return nil }
        let before = lastReal.flatMap { q in real.firstIndex { $0.contains(q) } }
        // On its way since before we moved the pointer: about the old place. Not after it was only put back: then it may be slipping through again.
        if let k = before, k != i, now <= movedAt || waiting.map({ now < $0.until && index($0.old) != index($0.target) }) ?? false { return nil }
        var target: CGPoint?
        if let q = lastReal, let k = before, k != i, hypot(p.x - q.x, p.y - q.y) - hypot(delta.dx, delta.dy) < Self.teleport {
            // The displays touch at a corner only, and a pointer moving slantwise slips through there. As if macOS had stopped it.
            let r = real[k], c = CGPoint(x: min(max(p.x, r.minX), r.maxX - 1), y: min(max(p.y, r.minY), r.maxY - 1)), at = shift(c, r, displays[k].frame)
            target = decide(at, delta: delta, now: now) ?? go(at, at, now)
        } else {
            target = decide(shift(p, real[i], displays[i].frame), delta: delta, now: now)
        }
        lastReal = p
        guard let t = target, let j = index(t) else { return nil }
        let there = shift(t, displays[j].frame, real[j])
        lastReal = there
        return there
    }

    private mutating func decide(_ p: CGPoint, delta: CGVector, now: TimeInterval) -> CGPoint? {
        if now <= movedAt { return nil }
        guard let here = index(p) else { return nil }
        let justMoved = waiting != nil
        if let w = waiting {
            if now < w.until, index(w.target) != here,
               hypot(p.x - w.old.x, p.y - w.old.y) < hypot(p.x - w.target.x, p.y - w.target.y) { return nil }
            waiting = nil
        }
        let before = last
        last = p
        if justMoved || before.flatMap(index) != here { recent = [] }
        recent.append((now, p))
        if recent.count > 12 { recent.removeFirst() }
        if let s = slide, here != s.from, here != s.to || hypot(p.x - s.landing.x, p.y - s.landing.y) > Self.slideReach { slide = nil }

        if let q = before, let source = index(q), source != here {
            // Lengths, not directions: macOS adds our own jump to the delta of one of the next reports.
            guard hypot(p.x - q.x, p.y - q.y) - hypot(delta.dx, delta.dy) < Self.teleport, let (axis, _) = edge(source, here) else { slide = nil; return nil }
            let (along, _) = landing(from: source, to: here, axis: axis, at: axis.along(p), leaving: q)
            let target = axis.point(along: along, across: axis.across(p))
            remember(from: source, at: p, to: here, target: target, axis: axis)
            return abs(along - axis.along(p)) < Self.close ? nil : go(p, target, now)
        }
        // Deltas are whole numbers: zero for a very slow pointer, though its position does change.
        let seen = CGVector(dx: p.x - (before ?? p).x, dy: p.y - (before ?? p).y)
        let push = justMoved ? seen : CGVector(dx: delta.dx == 0 ? seen.dx : delta.dx, dy: delta.dy == 0 ? seen.dy : delta.dy)
        // What the edge cut off this report, so that a fast pointer does not seem to stick there.
        let lost = real == nil || justMoved ? .zero : CGVector(dx: abs(delta.dx) - abs(seen.dx), dy: abs(delta.dy) - abs(seen.dy))
        if let target = blocked(at: p, on: here, delta: push, lost: lost, now: now) { return target }
        return real != nil ? nil : early(at: p, after: before, on: here, now: now)
    }

    /// Crosses just before macOS would. Corrected only afterwards, the pointer shows for a moment at the wrong height.
    /// Lands just past the edge, so that a wrong guess of the speed cannot throw it far.
    private mutating func early(at p: CGPoint, after before: CGPoint?, on here: Int, now: TimeInterval) -> CGPoint? {
        guard let before, let q = recent.last(where: { now - $0.at >= Self.span }) else { return nil }
        let way = hypot(p.x - q.p.x, p.y - q.p.y)
        guard way > 0 else { return nil }
        let reach = max(way * CGFloat(Self.ahead / (now - q.at)), 1.5 * hypot(p.x - before.x, p.y - before.y)) + Self.margin
        let next = CGPoint(x: p.x + (p.x - q.p.x) / way * reach, y: p.y + (p.y - q.p.y) / way * reach)
        guard next != p, let there = index(next), there != here, let (axis, forward) = edge(here, there) else { return nil }
        let (along, _) = landing(from: here, to: there, axis: axis, at: axis.along(next), leaving: p)
        guard abs(along - axis.along(next)) >= Self.close else { return nil }     // macOS gets this one right
        let g = displays[there].frame
        let target = axis.point(along: along, across: forward ? axis.near(g) + Self.inside : axis.far(g) - Self.inside - 1)
        remember(from: here, at: next, to: there, target: target, axis: axis)
        return go(p, target, now)
    }

    /// The pointer pushes against an edge and macOS has no display right behind it.
    private mutating func blocked(at p: CGPoint, on here: Int, delta: CGVector, lost: CGVector, now: TimeInterval) -> CGPoint? {
        let f = displays[here].frame
        let axes: [Axis] = abs(delta.dx) >= abs(delta.dy) ? [.vertical, .horizontal] : [.horizontal, .vertical]
        for axis in axes {
            let push = axis.across(delta), pos = axis.across(p)
            let outward = push > 0 ? pos >= axis.far(f) - Layout.slack : push < 0 && pos < axis.near(f) + Layout.slack
            guard outward else { continue }
            let beyond = axis.point(along: axis.along(p), across: push > 0 ? axis.far(f) + 1 : axis.near(f) - 1)
            if real == nil, index(beyond) != nil { continue }     // macOS takes it across by itself
            var best: (display: Int, along: CGFloat, cut: CGFloat)?
            for j in displays.indices where j != here {
                guard let (a, forward) = edge(here, j), a == axis, forward == (push > 0) else { continue }
                let (along, cut) = landing(from: here, to: j, axis: axis, at: axis.along(p), leaving: p)
                if best == nil || cut < best!.cut { best = (j, along, cut) }
            }
            guard let b = best else { continue }
            let g = displays[b.display].frame
            let deep = real == nil ? 1 : 3 + min(max(axis.across(lost), 0), 150)
            let target = axis.point(along: b.along, across: push > 0 ? axis.near(g) + deep : axis.far(g) - deep - 1)
            remember(from: here, at: p, to: b.display, target: target, axis: axis)
            return go(p, target, now)
        }
        return nil
    }

    /// Where a position on one display is on the other, kept on that display; `cut` is how much had to be cut off.
    private func landing(from i: Int, to j: Int, axis: Axis, at along: CGFloat, leaving q: CGPoint) -> (CGFloat, cut: CGFloat) {
        let a = displays[i].frame, b = displays[j].frame
        if let s = slide, s.from == j, s.to == i {
            let back = axis.along(s.origin) + along - axis.along(s.landing)
            return (keep(back, axis, b), 0)
        }
        var want = along
        if let m = Layout.map(from: displays[i], to: displays[j], axis: axis, matches: matches) {
            want = axis.low(b) + CGFloat(m.there(Double((along - axis.low(a)) / axis.length(a)))) * axis.length(b)
        }
        let kept = keep(want, axis, b)
        return (kept, abs(kept - want))
    }

    /// Whole points: macOS cuts off the fraction, and the pointer would creep up a little with every crossing.
    private func keep(_ v: CGFloat, _ axis: Axis, _ r: CGRect) -> CGFloat { min(max(v.rounded(), axis.low(r)), axis.high(r) - 1) }

    private mutating func remember(from i: Int, at p: CGPoint, to j: Int, target: CGPoint, axis: Axis) {
        if let s = slide, s.from == j { slide = nil; return }
        slide = nil
        let (_, cut) = landing(from: i, to: j, axis: axis, at: axis.along(p), leaving: p)
        if cut > 1 { slide = (i, p, j, target) }
    }

    private mutating func go(_ old: CGPoint, _ target: CGPoint, _ now: TimeInterval) -> CGPoint {
        last = target
        waiting = (old, target, now + Self.settle)
        return target
    }

    private func index(_ p: CGPoint) -> Int? { displays.firstIndex { $0.frame.contains(p) } }

    /// How two displays touch, and whether going from i to j is rightward or downward.
    private func edge(_ i: Int, _ j: Int) -> (Axis, forward: Bool)? {
        let a = displays[i].frame, b = displays[j].frame
        for axis in [Axis.vertical, .horizontal] {
            let reach = min(axis.high(a), axis.high(b)) - max(axis.low(a), axis.low(b))
            guard reach > 0 else { continue }
            // Of three that all touch, the place of one follows from the lines with another, a little off.
            let slack = real != nil && Layout.map(from: displays[i], to: displays[j], axis: axis, matches: matches) != nil ? Self.gap : Layout.slack
            if abs(axis.far(a) - axis.near(b)) < slack { return (axis, true) }
            if abs(axis.near(a) - axis.far(b)) < slack { return (axis, false) }
        }
        return nil
    }
}

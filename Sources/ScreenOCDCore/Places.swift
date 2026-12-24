import CoreGraphics
import Foundation

/// Where a window was: on which display, and how far from its corner. That stays true when the displays are arranged anew.
public struct Place: Equatable, Sendable {
    public let display: String
    let size: CGSize        // of the display
    let rect: CGRect

    /// Nil when the window is on no display at all.
    public init?(_ window: CGRect, on d: [Display]) {
        func shared(_ x: Display) -> CGFloat { let r = x.frame.intersection(window); return r.isNull ? 0 : r.width * r.height }
        guard let best = d.max(by: { shared($0) < shared($1) }), shared(best) > 0 else { return nil }
        display = best.id
        size = best.frame.size
        rect = window.offsetBy(dx: -best.frame.minX, dy: -best.frame.minY)
    }

    /// Where it belongs now. Nil when it is there already, and when its display is missing or has another size.
    public func target(from now: CGRect, on d: [Display]) -> CGRect? {
        guard let x = d.first(where: { $0.id == display }), abs(x.frame.width - size.width) < 1, abs(x.frame.height - size.height) < 1 else { return nil }
        let r = rect.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
        let off = [r.minX - now.minX, r.minY - now.minY, r.width - now.width, r.height - now.height]
        return off.contains { abs($0) > 2 } ? r : nil
    }
}

/// One picture across all displays as they stand on the desk.
public enum Spread {
    /// Two frames of a centimetre each, in heights of the first display. A first guess: the eye has the last word.
    public static func usualGap(_ d: [Display]) -> CGFloat { d.first.map { 20 * oneMM($0) } ?? 0 }

    public static func oneMM(_ first: Display) -> CGFloat { 1 / max(first.mmPerPoint * first.frame.height, 50) }

    /// The part of the picture each display shows, from 0 to 1, from the top left. It fills them all; what is too much is cut
    /// off evenly on both sides. What lies behind the frames is not shown, so that lines run straight through them.
    public static func parts(_ frames: [CGRect], picture: CGSize) -> [CGRect] {
        let all = frames.reduce(CGRect.null) { $0.union($1) }
        guard !all.isEmpty, picture.width > 0, picture.height > 0 else { return frames.map { _ in CGRect(x: 0, y: 0, width: 1, height: 1) } }
        let k = max(all.width / picture.width, all.height / picture.height)
        let w = picture.width * k, h = picture.height * k
        return frames.map {
            CGRect(x: ($0.minX - all.minX + (w - all.width) / 2) / w, y: ($0.minY - all.minY + (h - all.height) / 2) / h, width: $0.width / w, height: $0.height / h)
        }
    }
}

/// Rulers and slanted lines beside the gap, to set it by. In millimetres on the desk, so that they go on from one display to the next.
public struct Guides: Equatable {
    public struct Seam: Equatable {
        public let axis: Axis
        /// At the right or the lower edge.
        public let far: Bool
    }
    /// Where the display is on the desk, from the top left of them all.
    public let frame: CGRect
    public let seams: [Seam]

    public static func of(_ frames: [CGRect], gap: CGFloat, oneMM: CGFloat) -> [Guides] {
        let all = frames.reduce(CGRect.null) { $0.union($1) }
        return frames.indices.map { i in
            let f = frames[i]
            var seams: [Seam] = []
            for (j, o) in frames.enumerated() where j != i {
                for ax in [Axis.vertical, .horizontal] where min(ax.high(f), ax.high(o)) > max(ax.low(f), ax.low(o)) {
                    for (far, space) in [(true, ax.near(o) - ax.far(f)), (false, ax.near(f) - ax.far(o))] {
                        let s = Seam(axis: ax, far: far)
                        if abs(space - gap) < oneMM / 2, !seams.contains(s) { seams.append(s) }
                    }
                }
            }
            return Guides(frame: CGRect(x: (f.minX - all.minX) / oneMM, y: (f.minY - all.minY) / oneMM, width: f.width / oneMM, height: f.height / oneMM), seams: seams)
        }
    }
}

/// macOS's own record of the wallpapers. A moving or changing one cannot be had back in any other way.
public enum WallpaperStore {
    /// Whether nothing but our pictures has been chosen since: then the old record can go back as a whole.
    public static func onlyOurs(now: Data, before: Data, folder: URL) -> Bool {
        let ours = Data(folder.absoluteString.utf8)
        guard let n = choices(now), let b = choices(before), !n.isEmpty, !b.isEmpty else { return false }
        return n.allSatisfy { ($0["Configuration"] as? Data)?.range(of: ours) != nil || b.contains($0) }
    }

    public static func mentions(_ folder: URL, in store: Data) -> Bool { store.range(of: Data(folder.absoluteString.utf8)) != nil }

    /// What to keep for undoing when a picture is about to be spread: the record of now while it has none of ours in it, else
    /// the one from before our first. Nil when another wallpaper was chosen in between: then neither is right for all.
    public static func toKeep(now: Data, before: Data?, folder: URL) -> Data? {
        guard mentions(folder, in: now) else { return now }
        return before.flatMap { onlyOurs(now: now, before: $0, folder: folder) ? $0 : nil }
    }

    private static func choices(_ store: Data) -> [NSDictionary]? {
        guard let root = try? PropertyListSerialization.propertyList(from: store, format: nil) else { return nil }
        var out: [NSDictionary] = []
        func walk(_ x: Any) {
            if let d = x as? [String: Any] {
                for (k, v) in d { if k == "Choices", let c = v as? [NSDictionary] { out += c } else { walk(v) } }
            } else if let a = x as? [Any] { a.forEach(walk) }
        }
        walk(root)
        return out
    }
}

import CoreGraphics

extension Layout {
    /// The displays as they stand on the desk, in their real proportions: the first one is 1 high.
    /// `gap` is what their frames take up between two pictures. Nil when some have no lines yet.
    public static func picture(_ d: [Display], matches: [Match], gap: CGFloat = 0) -> [CGRect]? {
        guard let h = Sizes.heights(d, matches: matches) else { return nil }
        var frames = zip(d, h).map { CGRect(x: 0, y: 0, width: $1 * $0.frame.width / $0.frame.height, height: $1) }
        var placed: Set<Int> = [0], queue = [0]
        while !queue.isEmpty {
            let i = queue.removeFirst()
            for m in matches where m.isUsable {
                guard let a = d.firstIndex(where: { $0.id == m.first }), let b = d.firstIndex(where: { $0.id == m.second }), a == i || b == i else { continue }
                let j = a == i ? b : a, ax = m.axis
                guard placed.insert(j).inserted else { continue }
                queue.append(j)
                let there = a == i ? m.toSecond(0.5) : m.toFirst(0.5)
                let along = ax.low(frames[i]) + 0.5 * ax.length(frames[i]) - CGFloat(there) * ax.length(frames[j])
                let across = a == i ? ax.far(frames[i]) + gap : ax.near(frames[i]) - gap - (ax.far(frames[j]) - ax.near(frames[j]))
                frames[j].origin = ax.point(along: along, across: across)
            }
        }
        return placed.count == d.count ? frames : nil
    }
}

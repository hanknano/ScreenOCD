import AppKit
import ScreenOCDCore

/// The same grey patch on both sides of the shared edge.
final class PatchView: NSView {
    var patch = NSRect.zero { didSet { needsDisplay = true; place() } }
    private let card = HintCard()
    var hint: Hint? { didSet { card.hint = hint; if card.superview == nil { addSubview(card) }; place() } }
    var onClick: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { onClick?() }
    override func keyDown(with e: NSEvent) { if onKey?(e) != true { super.keyDown(with: e) } }

    override func draw(_ dirty: NSRect) {
        NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1).setFill()
        bounds.fill()
        // A patch, not the whole display: OLED monitors dim themselves when much of the picture is bright.
        NSColor(srgbRed: 0.8, green: 0.8, blue: 0.8, alpha: 1).setFill()
        patch.fill()
    }

    private func place() {
        let z = card.frame.size, below = patch.maxY + 40 + z.height < bounds.height - 20
        card.setFrameOrigin(NSPoint(x: bounds.midX - z.width / 2, y: below ? patch.maxY + 40 : max(20, patch.minY - 40 - z.height)))
    }
}

/// Makes each pair of neighbouring displays look equally bright and equally white, by eye.
@MainActor
final class Leveler {
    typealias Screens = [(screen: NSScreen, display: Display)]
    private let screens: Screens
    private let pairs: [Neighbours]
    private let panels: [Panel]
    private let before: [Level?]
    private let matches: [Match]
    private let done: (Bool) -> Void
    private(set) var views: [PatchView] = []
    private var windows: [NSWindow] = []
    private var step = 0
    private var finished = false
    private var left: NSObjectProtocol?
    private var warm = 0.0, green = 0.0
    private var wanted: [Level?]
    private var base: [Level?]
    private let queue = Panel.queue
    private var busy: Set<Int> = []

    init(_ screens: Screens, panels: [Panel], matches: [Match], done: @escaping (Bool) -> Void) {
        self.screens = screens
        self.panels = panels
        self.matches = matches
        self.done = done
        before = panels.map(\.level)
        wanted = before
        base = before
        let levels = before
        pairs = Layout.neighbours(screens.map(\.display)).filter { levels[$0.first] != nil || levels[$0.second] != nil }
        views = screens.map { s, _ in PatchView(frame: NSRect(origin: .zero, size: s.frame.size)) }
        for v in views {
            v.onKey = { [weak self] in self?.key($0) ?? false }
            v.onClick = { [weak self] in self?.next() }
        }
    }

    var isPossible: Bool { !pairs.isEmpty }
    var displays: [Display] { screens.map(\.display) }
    var levelsBefore: [String: Level] { Dictionary(zip(displays.map(\.id), before).compactMap { id, l in l.map { (id, $0) } }) { a, _ in a } }

    /// The one to change: the one whose colours can be changed too, else the second.
    private var target: Int {
        let p = pairs[step]
        if wanted[p.second] == nil { return p.first }
        return wanted[p.second]?.rgb == nil && wanted[p.first]?.rgb != nil && step == 0 ? p.first : p.second
    }
    private var other: Int { let p = pairs[step]; return target == p.first ? p.second : p.first }

    func start() {
        for (i, s) in screens.enumerated() { windows.append(overlay(s.screen, views[i])) }
        NSApp.activate(ignoringOtherApps: true)
        left = onLeaving { [weak self] in self?.finish(keep: false) }
        show()
    }

    func show() {
        let p = pairs[step], a = displays[p.first], b = displays[p.second]
        for v in views { v.patch = .zero; v.hint = nil }
        // The same stretch of the shared edge on both, the size of a hand.
        let m = matches.first { $0.first == a.id && $0.second == b.id && $0.axis == p.axis } ?? Layout.guess(a, b, axis: p.axis)
        for (i, f, atEnd) in [(p.first, m.onFirst, true), (p.second, m.onSecond, false)] {
            let v = views[i], tall = p.axis == .vertical, length = tall ? v.bounds.height : v.bounds.width
            let from = CGFloat(f[0] + (f[1] - f[0]) * 0.25) * length, size = CGFloat(f[1] - f[0]) * 0.5 * length
            let across = tall ? v.bounds.width : v.bounds.height
            v.patch = tall ? NSRect(x: atEnd ? across - size : 0, y: from, width: size, height: size)
                           : NSRect(x: from, y: atEnd ? across - size : 0, width: size, height: size)
        }
        base[target] = wanted[target]
        warm = 0
        green = 0
        describe()
        if windows.indices.contains(target) {
            windows[target].makeKeyAndOrderFront(nil)
            windows[target].makeFirstResponder(views[target])
        }
    }

    private func describe() {
        guard let l = wanted[target] else { return }
        let percent = Int((l.brightness / panels[target].top * 100).rounded())
        var lines = [tr("level.until")], keys = [("↑ ↓", tr("key.light"))]
        if l.brightness >= panels[target].top, wanted[other] != nil { lines.append(tr("level.top", displays[other].name)) }
        if l.rgb != nil { keys += [("← →", tr("key.warm")), ("⌥ ← →", tr("key.green"))] }
        keys += [("⇧", tr("key.fast")), ("↩", tr("key.keep")), ("esc", tr("key.back"))]
        views[target].hint = Hint("\(displays[target].name) · \(percent)%", lines, keys: keys, step: step + 1, of: pairs.count)
    }

    private func key(_ e: NSEvent) -> Bool {
        guard !finished else { return true }
        let big = e.modifierFlags.contains(.shift) ? 5.0 : 1, option = e.modifierFlags.contains(.option)
        switch e.keyCode {
        case 53: finish(keep: false)
        case 36, 76: next()
        case 126: brighter(option ? other : target, by: big)
        case 125: brighter(option ? other : target, by: -big)
        case 123, 124:
            guard let rgb = base[target]?.rgb else { return true }
            let d = e.keyCode == 123 ? big : -big
            if option { green = min(max(green + d, -40), 40) } else { warm = min(max(warm + d, -40), 40) }
            wanted[target]?.rgb = Level.gains(from: rgb, warm: warm, green: green)
            apply(target)
        default: return false
        }
        return true
    }

    private func brighter(_ i: Int, by steps: Double) {
        guard let l = wanted[i] else { return }
        wanted[i]?.brightness = min(max(l.brightness + steps * panels[i].step, 0), panels[i].top)
        apply(i)
        describe()
    }

    /// Sends the newest level only; what was asked for while the monitor was busy is skipped.
    private func apply(_ i: Int) {
        guard !busy.contains(i), let new = wanted[i] else { return }
        busy.insert(i)
        let panel = panels[i]
        queue.async { [weak self] in
            panel.set(new)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.busy.remove(i)
                    if self.wanted[i] != new { self.apply(i) }
                }
            }
        }
    }

    private func next() {
        guard !finished else { return }
        step += 1
        step < pairs.count ? show() : finish(keep: true)
    }

    func finish(keep: Bool) {
        guard !finished else { return }
        finished = true
        left.map(NotificationCenter.default.removeObserver)
        windows.forEach { $0.orderOut(nil) }
        windows = []
        if !keep {
            wanted = before
            for i in panels.indices { apply(i) }
        }
        let panels = panels, wanted = wanted
        // Last word to each display, after whatever is still on its way.
        queue.async { for (p, w) in zip(panels, wanted) { if let w, p.level != w { p.set(w) } } }
        done(keep && wanted != before)
    }
}

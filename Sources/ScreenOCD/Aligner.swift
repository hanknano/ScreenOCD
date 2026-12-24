import AppKit
import ScreenOCDCore

func tr(_ key: String, _ args: CVarArg...) -> String { String(format: NSLocalizedString(key, comment: ""), arguments: args) }

/// One line across a display, with a card next to it that says what to do.
final class LineView: NSView {
    var axis = Axis.vertical
    var position: CGFloat? { didSet { needsDisplay = true; place() } }
    /// The line that is being moved.
    var moves = false
    let card = HintCard()
    var hint: Hint? { didSet { card.hint = hint; if card.superview == nil { addSubview(card) }; place() } }
    var onMove: ((CGFloat) -> Void)?
    var onClick: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirty: NSRect) {
        // A nearly invisible fill keeps clicks here instead of in the window below.
        NSColor(white: 0, alpha: 0.35).setFill()
        bounds.fill()
        guard let p = position else { return }
        let line = axis == .vertical ? NSRect(x: 0, y: p - 1, width: bounds.width, height: 2) : NSRect(x: p - 1, y: 0, width: 2, height: bounds.height)
        // White on black: visible on any picture.
        NSColor(white: 0, alpha: 0.5).setFill()
        line.insetBy(dx: axis == .vertical ? 0 : -1, dy: axis == .vertical ? -1 : 0).fill()
        (moves ? NSColor.controlAccentColor : .white).setFill()
        line.fill()
    }

    private func place() {
        guard let p = position, hint != nil else { return }
        let z = card.frame.size
        var o = CGPoint(x: bounds.midX - z.width / 2, y: bounds.midY - z.height / 2)
        if axis == .vertical {
            o.y = p + 28 + z.height < bounds.height - 20 ? p + 28 : p - 28 - z.height
        } else {
            o.x = p + 28 + z.width < bounds.width - 20 ? p + 28 : p - 28 - z.width
        }
        card.setFrameOrigin(o)
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        onMove?(axis == .vertical ? p.y : p.x)
    }
    override func mouseDown(with e: NSEvent) { onClick?() }
    override func keyDown(with e: NSEvent) { if onKey?(e) != true { super.keyDown(with: e) } }
}

private final class Overlay: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// A window over everything on one display.
@MainActor
func overlay(_ screen: NSScreen, _ view: NSView) -> NSWindow {
    let w = Overlay(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.isOpaque = false
    w.backgroundColor = .clear
    w.level = .screenSaver
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    w.contentView = view
    w.setFrame(screen.frame, display: true)
    w.orderFrontRegardless()
    return w
}

/// Going to another program ends it: what covers the displays must not stay there without the keyboard.
@MainActor
func onLeaving(_ end: @escaping @MainActor () -> Void) -> NSObjectProtocol {
    NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { end() } }
}

/// Two lines for each pair of neighbouring displays: one stays, you move the other until they are level.
@MainActor
final class Aligner {
    typealias Screens = [(screen: NSScreen, display: Display)]
    private let screens: Screens
    private let pairs: [Neighbours]
    private let done: ([Match]?) -> Void
    private(set) var views: [LineView] = []
    private var windows: [NSWindow] = []
    private var matches: [Match] = []
    private var step = 0        // two for each pair
    private var again = false
    private var finished = false
    private var left: NSObjectProtocol?

    init(_ screens: Screens, done: @escaping ([Match]?) -> Void) {
        self.screens = screens
        self.pairs = Layout.neighbours(screens.map(\.display))
        self.done = done
        for (s, _) in screens {
            let v = LineView(frame: NSRect(origin: .zero, size: s.frame.size))
            v.onKey = { [weak self] in self?.key($0) ?? false }
            views.append(v)
        }
    }

    var isPossible: Bool { !pairs.isEmpty }
    var displays: [Display] { screens.map(\.display) }

    func start() {
        for (i, s) in screens.enumerated() {
            windows.append(overlay(s.screen, views[i]))
        }
        NSApp.activate(ignoringOtherApps: true)
        left = onLeaving { [weak self] in self?.finish(nil) }
        show()
    }

    func show() {
        let pair = pairs[step / 2], line = step % 2
        if line == 0 && matches.count == step / 2 {
            matches.append(Layout.guess(screens[pair.first].display, screens[pair.second].display, axis: pair.axis))
        }
        let m = matches[step / 2]
        for v in views { v.position = nil; v.hint = nil; v.moves = false; v.onMove = nil; v.onClick = nil }
        let a = views[pair.first], b = views[pair.second]
        for v in [a, b] { v.axis = pair.axis }
        a.position = CGFloat(m.onFirst[line]) * length(a)
        let upright = pair.axis == .vertical
        a.hint = Hint(tr("look"), [tr(upright ? "look.right" : "look.below", screens[pair.second].display.name)])
        b.moves = true
        b.position = CGFloat(m.onSecond[line]) * length(b)
        b.hint = Hint(tr(upright ? "move.level" : "move.inline"), again ? [tr("again")] : [],
                      keys: [(upright ? "↑ ↓" : "← →", tr("key.nudge")), ("↩", tr("key.ok")), ("esc", tr("key.cancel"))], step: step + 1, of: pairs.count * 2)
        b.onMove = { [weak b] in b?.position = $0 }
        b.onClick = { [weak self] in self?.accept() }
        if windows.indices.contains(pair.second) {
            windows[pair.second].makeKeyAndOrderFront(nil)
            windows[pair.second].makeFirstResponder(b)
        }
    }

    private func length(_ v: LineView) -> CGFloat { v.axis == .vertical ? v.bounds.height : v.bounds.width }

    func accept() {
        guard !finished else { return }
        let i = step / 2, b = views[pairs[i].second]
        guard let p = b.position else { return }
        matches[i].onSecond[step % 2] = Double(p / length(b))
        again = false
        step += 1
        if step % 2 == 0, !matches[i].isUsable {
            matches.removeLast()
            step -= 2
            again = true
        }
        step < pairs.count * 2 ? show() : finish(matches)
    }

    private func key(_ e: NSEvent) -> Bool {
        guard !finished else { return true }
        let b = views[pairs[step / 2].second]
        let nudge: CGFloat = e.modifierFlags.contains(.shift) ? 10 : 1
        switch e.keyCode {
        case 53: finish(nil)
        case 36, 76: accept()
        case 126, 123: b.position = b.position.map { max(0, $0 - nudge) }
        case 125, 124: b.position = b.position.map { min(length(b), $0 + nudge) }
        default: return false
        }
        return true
    }

    func finish(_ result: [Match]?) {
        guard !finished else { return }
        finished = true
        left.map(NotificationCenter.default.removeObserver)
        windows.forEach { $0.orderOut(nil) }
        windows = []
        done(result)
    }
}

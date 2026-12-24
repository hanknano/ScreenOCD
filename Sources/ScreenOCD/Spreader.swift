import AppKit
import ImageIO
import ScreenOCDCore
import UniformTypeIdentifiers

/// Shows the display's part of the picture.
final class SpreadView: NSView {
    var picture: CGImage?
    var part = CGRect(x: 0, y: 0, width: 1, height: 1) { didSet { needsDisplay = true } }
    /// Only while setting the gap: the file is drawn without.
    var guides: Guides? { didSet { needsDisplay = true } }
    private let card = HintCard()
    var hint: Hint? {
        didSet {
            card.hint = hint
            if card.superview == nil { addSubview(card) }
            card.setFrameOrigin(NSPoint(x: bounds.midX - card.frame.width / 2, y: bounds.height * 0.12))
        }
    }
    var onKey: ((NSEvent) -> Bool)?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func keyDown(with e: NSEvent) { if onKey?(e) != true { super.keyDown(with: e) } }
    override func draw(_ dirty: NSRect) {
        guard let picture, let c = NSGraphicsContext.current?.cgContext else { return }
        Self.draw(picture, part, in: c, size: bounds.size)
        if let guides { draw(guides, in: c) }
    }

    private func draw(_ g: Guides, in c: CGContext) {
        // Some displays report nonsense for their size.
        guard g.frame.width > 1, g.frame.height > 1, g.frame.maxX < 1e5, g.frame.maxY < 1e5 else { return }
        let mm = bounds.width / g.frame.width
        for s in g.seams {
            let side = s.axis == .vertical
            // From the edge inwards, and along it from the top left of all displays.
            func at(_ inwards: CGFloat, _ along: CGFloat) -> CGPoint {
                let a = along - s.axis.low(g.frame), length = side ? g.frame.width : g.frame.height, b = s.far ? length - inwards : inwards
                return CGPoint(x: (side ? b : a) * mm, y: bounds.height - (side ? a : b) * mm)
            }
            func strip(_ wide: CGFloat) -> CGRect {
                let a = at(0, s.axis.low(g.frame)), b = at(wide, s.axis.low(g.frame) + s.axis.length(g.frame))
                return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            }
            c.saveGState()
            c.clip(to: strip(110))
            c.setFillColor(CGColor(gray: 0, alpha: 0.45))
            c.fill(strip(20))
            // Down to the right everywhere: across minus down is the same all along a line.
            let f = g.frame, lines = CGMutablePath()
            for d in stride(from: ((f.minX - f.maxY) / 50).rounded(.up) * 50, through: f.maxX - f.minY, by: 50) {
                for (n, y) in [f.minY, f.maxY].enumerated() {
                    let p = CGPoint(x: (d + y - f.minX) * mm, y: bounds.height - (y - f.minY) * mm)
                    if n == 0 { lines.move(to: p) } else { lines.addLine(to: p) }
                }
            }
            let ticks = CGMutablePath(), low = s.axis.low(f), high = low + s.axis.length(f)
            for n in stride(from: Int((low / 5).rounded(.up)), through: Int(high / 5), by: 1) {
                let a = CGFloat(n) * 5
                ticks.move(to: at(0, a))
                ticks.addLine(to: at(n % 10 == 0 ? 11 : n % 2 == 0 ? 7 : 4, a))
            }
            for (width, gray) in [(1.2, 0.0), (0.45, 1.0)] {
                c.setStrokeColor(CGColor(gray: gray, alpha: gray == 0 ? 0.5 : 1))
                c.setLineWidth(width * mm)
                c.addPath(lines)
                c.addPath(ticks)
                c.strokePath()
            }
            let font = NSFont.monospacedDigitSystemFont(ofSize: 5 * mm, weight: .semibold)
            for n in stride(from: Int((low / 50).rounded(.up)), through: Int(high / 50), by: 1) where CGFloat(n) * 50 > low + 4 && CGFloat(n) * 50 < high - 4 {
                let t = NSAttributedString(string: "\(n * 5)", attributes: [.font: font, .foregroundColor: NSColor.white]), z = t.size(), p = at(15.5, CGFloat(n) * 50)
                t.draw(at: CGPoint(x: p.x - z.width / 2, y: p.y - z.height / 2))
            }
            c.restoreGState()
        }
    }

    /// The same for the view and for the file, so that the desktop looks the way it was set.
    nonisolated static func draw(_ picture: CGImage, _ part: CGRect, in c: CGContext, size: CGSize) {
        let w = size.width / part.width, h = size.height / part.height
        // Behind pictures with holes.
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.fill(CGRect(origin: .zero, size: size))
        c.interpolationQuality = .high
        c.draw(picture, in: CGRect(x: -part.minX * w, y: size.height - (1 - part.minY) * h, width: w, height: h))
    }
}

/// One picture across all displays. The width of the frames between them is set by eye.
@MainActor
final class Spreader {
    typealias Screens = [(screen: NSScreen, display: Display)]
    private let screens: Screens
    private let matches: [Match]
    private let picture: CGImage
    private let done: (CGFloat?) -> Void
    private(set) var gap: CGFloat
    private(set) var views: [SpreadView] = []
    private var windows: [NSWindow] = []
    private var left: NSObjectProtocol?
    private var finished = false

    /// `done` gets the gap, or nothing when it was cancelled.
    init?(_ screens: Screens, matches: [Match], picture: CGImage, gap: CGFloat?, done: @escaping (CGFloat?) -> Void) {
        let d = screens.map(\.display)
        guard Layout.picture(d, matches: matches) != nil else { return nil }
        self.screens = screens
        self.matches = matches
        self.picture = picture
        self.gap = gap ?? Spread.usualGap(d)
        self.done = done
        views = screens.map { s, _ in SpreadView(frame: NSRect(origin: .zero, size: s.frame.size)) }
        for v in views {
            v.picture = picture
            v.onKey = { [weak self] in self?.key($0) ?? false }
        }
        lay()
    }

    var displays: [Display] { screens.map(\.display) }
    private var parts: [CGRect] {
        Spread.parts(Layout.picture(displays, matches: matches, gap: gap) ?? [], picture: CGSize(width: picture.width, height: picture.height))
    }
    private func lay() {
        let mm = Spread.oneMM(displays[0]), g = Guides.of(Layout.picture(displays, matches: matches, gap: gap) ?? [], gap: gap, oneMM: mm)
        for (i, p) in parts.enumerated() {
            views[i].part = p
            views[i].guides = g[i]
        }
        views[0].hint = Hint(tr("spread.until"), [tr("spread.gap", Int((gap / mm).rounded()))],
                             keys: [("← →", tr("key.gap")), ("⇧", tr("key.fast")), ("↩", tr("key.set")), ("esc", tr("key.cancel"))])
    }

    func start() {
        for (i, s) in screens.enumerated() { windows.append(overlay(s.screen, views[i])) }
        NSApp.activate(ignoringOtherApps: true)
        left = onLeaving { [weak self] in self?.finish(false) }
        windows[0].makeKeyAndOrderFront(nil)
        windows[0].makeFirstResponder(views[0])
    }

    private func key(_ e: NSEvent) -> Bool {
        let step = Spread.oneMM(displays[0]) * (e.modifierFlags.contains(.shift) ? 5 : 1)
        switch e.keyCode {
        case 53: finish(false)
        case 36, 76: finish(true)
        case 123: gap = max(gap - step, 0); lay()
        case 124: gap = min(gap + step, 0.5); lay()
        default: return false
        }
        return true
    }

    func finish(_ keep: Bool) {
        guard !finished else { return }
        finished = true
        left.map(NotificationCenter.default.removeObserver)
        windows.forEach { $0.orderOut(nil) }
        windows = []
        done(keep ? gap : nil)
    }

    // MARK: Files

    /// Turned the right way up.
    nonisolated static func load(_ url: URL, atMost pixels: CGFloat) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: Int(pixels),
        ] as CFDictionary)
    }

    struct Job: Sendable { let display: Display, part: CGRect, pixels: CGSize }
    var jobs: [Job] {
        zip(screens, parts).map { s, p in
            Job(display: s.display, part: p, pixels: CGSize(width: s.screen.frame.width * s.screen.backingScaleFactor, height: s.screen.frame.height * s.screen.backingScaleFactor))
        }
    }

    /// Under new names each time: macOS goes on showing the old picture when only the contents change.
    nonisolated static func write(_ jobs: [Job], of picture: CGImage, into folder: URL) -> [String: URL]? {
        let stamp = UUID().uuidString.prefix(8)
        var out: [String: URL] = [:]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let space = picture.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        for (n, j) in jobs.enumerated() {
            let url = folder.appendingPathComponent("\(stamp)-\(n + 1).png")
            guard let c = CGContext(data: nil, width: Int(j.pixels.width), height: Int(j.pixels.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            SpreadView.draw(picture, j.part, in: c, size: j.pixels)
            guard let image = c.makeImage(), let to = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(to, image, nil)
            guard CGImageDestinationFinalize(to) else { return nil }
            out[j.display.id] = url
        }
        return out
    }

    /// Other desktops may still show the ones before: what macOS has on record stays, and the latest.
    nonisolated static func tidy(_ folder: URL, record: Data, keep: Int = 12) {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for u in all.sorted(by: { date($0) > date($1) }).dropFirst(keep) where u.pathExtension == "png" && record.range(of: Data(u.lastPathComponent.utf8)) == nil { try? FileManager.default.removeItem(at: u) }
    }
}

import AppKit
import SwiftUI

/// Glass where macOS has it, else the material of menus.
@MainActor
func glass(_ content: NSView, radius: CGFloat) -> NSView {
    if #available(macOS 26.0, *) {
        let g = NSGlassEffectView(frame: content.frame)
        g.cornerRadius = radius
        // The glass view itself is square: what sticks out would show as dark corners.
        let round = NSView(frame: content.frame)
        round.wantsLayer = true
        round.layer?.cornerRadius = radius
        round.layer?.cornerCurve = .continuous
        round.layer?.masksToBounds = true
        g.autoresizingMask = [.width, .height]
        round.addSubview(g)
        // On the glass, not in it: inside, macOS greys the knobs.
        content.autoresizingMask = [.width, .height]
        round.addSubview(content)
        return round
    }
    let v = NSVisualEffectView(frame: content.frame)
    v.material = .popover
    v.state = .active
    v.wantsLayer = true
    v.layer?.cornerRadius = radius
    v.layer?.masksToBounds = true
    content.autoresizingMask = [.width, .height]
    v.addSubview(content)
    return v
}

private final class KeyPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// The panel below the menu bar icon.
@MainActor
final class PanelWindow {
    private let window = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: PanelView.width, height: 400), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let item: NSStatusItem
    private var outside: Any?, resigned: NSObjectProtocol?, timer: Timer?
    private var size = CGSize(width: PanelView.width, height: 400)
    private var closedAt = Date.distantPast
    /// Every second while it is open.
    var tick: () -> Void = {}

    init(_ item: NSStatusItem, model: PanelModel, controls: Controls) {
        self.item = item
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.hidesOnDeactivate = false
        window.animationBehavior = .utilityWindow
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.onCancel = { [weak self] in self?.close() }
        // Scrolls only on a screen too low for all of it.
        let v = NSHostingView(rootView: ScrollView { PanelView(model: model, controls: controls) { [weak self] in self?.fit($0) } }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never))
        v.sizingOptions = []
        v.frame = NSRect(origin: .zero, size: size)
        window.contentView = glass(v, radius: 18)
    }

    var isOpen: Bool { window.isVisible }

    func toggle() {
        // The click that closed it by taking the focus away must not open it again.
        if isOpen { close() } else if Date().timeIntervalSince(closedAt) > 0.25 { open() }
    }

    private func open() {
        place()
        window.makeKeyAndOrderFront(nil)
        item.button?.highlight(true)
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        resigned = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func close() {
        guard isOpen else { return }
        timer?.invalidate()
        timer = nil
        outside.map(NSEvent.removeMonitor)
        outside = nil
        resigned.map(NotificationCenter.default.removeObserver)
        resigned = nil
        closedAt = Date()
        window.orderOut(nil)
        item.button?.highlight(false)
    }

    private func fit(_ s: CGSize) {
        guard s.height > 50, s != size else { return }
        size = s
        // Not while SwiftUI is still laying out.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.place() } }
    }

    /// Hangs from the icon, inside the screen.
    private func place() {
        guard let b = item.button, let w = b.window else { return }
        let icon = w.convertToScreen(b.convert(b.bounds, to: nil)), room = (w.screen ?? NSScreen.main)?.visibleFrame ?? icon
        let x = min(max(icon.midX - size.width / 2, room.minX + 8), room.maxX - size.width - 8)
        let top = icon.minY - 5, height = min(size.height, top - room.minY - 8)
        window.setFrame(NSRect(x: x, y: top - height, width: size.width, height: height), display: true)
        window.invalidateShadow()
    }
}

/// Shows a level on one display for a moment.
@MainActor
final class LevelSign {
    private final class Model: ObservableObject {
        @Published var name = ""
        @Published var symbol = "sun.max.fill"
        @Published var value = 0.0
        @Published var tint = Color.primary
    }
    private struct Sign: View {
        @ObservedObject var m: Model
        var body: some View {
            VStack(alignment: .leading, spacing: 7) {
                Text(m.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                HStack(spacing: 9) {
                    Image(systemName: m.symbol).font(.system(size: 14)).frame(width: 20)
                    GeometryReader { g in
                        Capsule().fill(Color.primary.opacity(0.15))
                        Capsule().fill(m.tint).frame(width: max(g.size.width * m.value, m.value > 0 ? 5 : 0))
                    }
                    .frame(height: 5)
                }
            }
            .padding(.horizontal, 18)
            .frame(width: 280, height: 62)
        }
    }
    private let window: NSPanel, model = Model()
    private var hiding: Timer?

    init() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 62), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let v = NSHostingView(rootView: Sign(m: model))
        v.sizingOptions = []
        v.frame = NSRect(x: 0, y: 0, width: 280, height: 62)
        window.contentView = glass(v, radius: 31)
    }

    func show(_ symbol: String, _ value: Double, on id: CGDirectDisplayID, name: String, extra: Bool = false) {
        guard let f = NSScreen.screens.first(where: { Displays.number($0) == id })?.visibleFrame else { return }
        model.name = name
        model.symbol = symbol
        model.value = min(max(value, 0), 1)
        model.tint = extra ? .orange : .primary
        window.setFrameOrigin(NSPoint(x: f.midX - 140, y: f.maxY - 62 - 14))
        NSAnimationContext.runAnimationGroup { $0.duration = 0; window.animator().alphaValue = 1 }
        window.orderFrontRegardless()
        hiding?.invalidate()
        hiding = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.3; self?.window.animator().alphaValue = 0 }
            }
        }
    }
}

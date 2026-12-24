import AppKit
import Metal
import os
import QuartzCore

/// More light than the brightness slider gives, on displays that keep some for HDR: a see-through window over the whole
/// display multiplies what is below it. The way it is done is Crisp's (MIT).
@MainActor
final class Extra {
    private let id: CGDirectDisplayID
    private var wanted = 0.0
    private var window: NSWindow?, painter: Painter?, timer: Timer?

    /// Four times the light at most: beyond that colours wash out.
    private static let most = 4.0

    init(_ id: CGDirectDisplayID) { self.id = id }

    static func has(_ id: CGDirectDisplayID) -> Bool { (screen(id)?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1) > 1.05 }

    private static func screen(_ id: CGDirectDisplayID) -> NSScreen? { NSScreen.screens.first { Displays.number($0) == id } }

    /// 0 is off, 1 all there is.
    var value: Double {
        get { wanted }
        set {
            wanted = newValue < 0.02 ? 0 : min(newValue, 1)
            if wanted == 0 { stop() } else if window == nil { start() } else { step() }
        }
    }

    private func start() {
        guard let s = Self.screen(id), let p = Painter() else { wanted = 0; return }
        let w = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.sharingType = .none       // screenshots stay as they are
        // Lower down, macOS sometimes shows a window that covers everything directly, without multiplying: plain white.
        w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: s.frame.size))
        v.wantsLayer = true
        v.layer = p.layer
        w.contentView = v
        w.alphaValue = 0        // until the first picture is there
        w.orderFrontRegardless()
        window = w
        painter = p
        p.start()
        // The panel takes a second or two to follow, and gives less when it gets hot.
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        step()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        painter?.stop()
        painter = nil
        window?.close()
        window = nil
    }

    private func step() {
        guard let s = Self.screen(id) else { value = 0; return }
        if window?.frame != s.frame { window?.setFrame(s.frame, display: true) }
        // No new pictures any more: macOS is about to show the window as it is, plain white.
        let shown: CGFloat = painter?.isShowing == true ? 1 : 0
        if window?.alphaValue != shown { window?.alphaValue = shown }
        let room = s.maximumExtendedDynamicRangeColorComponentValue
        // The eye sees ratios: equal steps of the slider, equal ratios of light. A little above 1 is what makes macOS turn the panel up.
        painter?.light = min(pow(Self.most, wanted), max(room, 1.12))
    }
}

/// Fills the window with one value, five times a second: without new pictures macOS stops multiplying after about a
/// second. On a queue of its own, so that a busy main thread cannot cause that.
private final class Painter: @unchecked Sendable {
    let layer = CAMetalLayer()
    private let commands: MTLCommandQueue
    private let queue = DispatchQueue(label: "screenocd.extra", qos: .userInteractive)
    private let value = OSAllocatedUnfairLock(initialState: 1.0)
    private let shown = OSAllocatedUnfairLock(initialState: (at: -10.0, waiting: 0))
    private var timer: DispatchSourceTimer?

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var isShowing: Bool { Self.now - shown.withLock { $0.at } < 0.6 }

    var light: Double {
        get { value.withLock { $0 } }
        set {
            guard value.withLock({ v in defer { v = newValue }; return abs(v - newValue) > 0.002 }) else { return }
            queue.async { [weak self] in self?.paint() }
        }
    }

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        commands = q
        layer.device = d
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        layer.wantsExtendedDynamicRangeContent = true
        layer.isOpaque = false
        layer.drawableSize = CGSize(width: 1, height: 1)
        layer.compositingFilter = "multiply"
        layer.allowsNextDrawableTimeout = true
    }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.2, leeway: .milliseconds(20))
        t.setEventHandler { [weak self] in self?.paint() }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func paint() {
        // Never more than two on their way: asking for a third would wait, and the next picture come too late.
        let room = shown.withLock { s in
            if s.waiting >= 2, Self.now - s.at < 1 { return false }
            s.waiting = s.waiting >= 2 ? 1 : s.waiting + 1
            return true
        }
        guard room else { return }
        guard let d = layer.nextDrawable(), let c = commands.makeCommandBuffer() else { return }
        let p = MTLRenderPassDescriptor(), v = light
        p.colorAttachments[0].texture = d.texture
        p.colorAttachments[0].loadAction = .clear
        p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].clearColor = MTLClearColor(red: v, green: v, blue: v, alpha: 1)
        c.makeRenderCommandEncoder(descriptor: p)?.endEncoding()
        d.addPresentedHandler { [shown] _ in shown.withLock { $0 = (Self.now, max($0.waiting - 1, 0)) } }
        c.present(d)
        c.commit()
    }
}

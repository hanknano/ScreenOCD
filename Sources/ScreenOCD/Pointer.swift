import AppKit
import ScreenOCDCore

/// Watches pointer moves, also while something is dragged, and puts the pointer where it belongs. Neither needs a permission.
@MainActor
final class Pointer {
    private var monitors: [Any] = []
    private var engine: Engine?
    private static let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

    func run(_ engine: Engine?) {
        self.engine = engine
        if engine == nil {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
        } else if monitors.isEmpty {
            // The global monitor does not see moves over our own menu, the local one does.
            if let m = NSEvent.addGlobalMonitorForEvents(matching: Self.moves, handler: { [weak self] e in
                MainActor.assumeIsolated { self?.moved(e) }
            }) { monitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: Self.moves, handler: { [weak self] e in
                MainActor.assumeIsolated { self?.moved(e) }
                return e
            }) { monitors.append(m) }
        }
    }

    private func moved(_ event: NSEvent) {
        guard let e = event.cgEvent else { return }
        let delta = CGVector(dx: e.getDoubleValueField(.mouseEventDeltaX), dy: e.getDoubleValueField(.mouseEventDeltaY))
        guard let target = engine?.move(to: e.location, delta: delta, now: event.timestamp) else { return }
        // Without this macOS ignores the mouse for a quarter of a second after a warp (seen in Crisp, MIT).
        CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
        CGWarpMouseCursorPosition(target)
        engine?.moved(at: ProcessInfo.processInfo.systemUptime)
    }
}

import AppKit
import ScreenOCDCore

/// The number the window list knows a window by. Not in the headers, but the only link between the two.
@_silgen_name("_AXUIElementGetWindow") private func number(of window: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

/// After sleep, or when a monitor is plugged in again, macOS leaves windows heaped on one display and sometimes picks
/// another size. This puts both back the way they last were with these displays. It remembers in memory only.
@MainActor
final class Keeper {
    typealias Windows = [CGWindowID: (pid: pid_t, place: Place)]
    private var windows: [String: [(at: TimeInterval, all: Windows)]] = [:]     // the last two for each set of displays
    private var modes: [String: [String: CGDisplayMode]] = [:]
    private var key: String?                // the displays everything has settled on; nil while they come and go
    private var late: Windows = [:]         // out of reach so far: on another desktop, or the Mac is locked
    /// Those of them that were out of sight at the last look.
    private var unseen: Set<CGWindowID> = []
    private var turn = 0
    private var quiet: TimeInterval = 0
    private var allowed = false
    private var timer: Timer?
    private var space: NSObjectProtocol?
    private let queue = DispatchQueue(label: "screenocd.windows", qos: .utility)
    /// Sizes on trial and displays on the move are nothing to remember.
    var isBusy: () -> Bool = { false }
    /// A display dropped out, perhaps only for a moment.
    var onLost: () -> Void = {}

    var isOn: Bool { timer != nil }
    static var isAllowed: Bool { AXIsProcessTrusted() }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func turn(_ on: Bool, asking: Bool = false) {
        guard on != isOn else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()      // lives as long as the program
        if on {
            if asking { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
            AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
            key = Profiles.key(Displays.connected().map(\.display))
            allowed = Self.isAllowed
            let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if !self.allowed, Self.isAllowed { self.putLate() }
                    self.allowed = Self.isAllowed
                    self.note()
                }
            }
            t.tolerance = 2
            RunLoop.main.add(t, forMode: .common)
            timer = t
            space = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.late.isEmpty else { return }
                    self.quiet = max(self.quiet, self.now + 4)      // first back in place, then remembered
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { MainActor.assumeIsolated { self.putLate() } }
                }
            }
            CGDisplayRegisterReconfigurationCallback(Self.lost, me)
            note()
        } else {
            timer?.invalidate()
            timer = nil
            space.map(NSWorkspace.shared.notificationCenter.removeObserver)
            space = nil
            CGDisplayRemoveReconfigurationCallback(Self.lost, me)
            interrupted()
            windows = [:]
            modes = [:]
            quiet = 0
        }
    }

    private static let lost: CGDisplayReconfigurationCallBack = { _, flags, me in
        guard flags.contains(.removeFlag) || flags.contains(.disabledFlag), let me else { return }
        MainActor.assumeIsolated {
            let k = Unmanaged<Keeper>.fromOpaque(me).takeUnretainedValue()
            guard k.key != nil else { return }
            k.interrupted()
            k.onLost()
        }
    }

    // MARK: Remember

    private func note(atOnce: Bool = false) {
        let screens = Displays.connected(), d = screens.map(\.display), k = Profiles.key(d), t = turn
        guard let key, key == k, !isBusy(), now >= quiet, !screens.contains(where: { CGDisplayIsAsleep(Displays.number($0.screen)) != 0 }) else { return }
        noteSizes()
        if atOnce { return remember(Self.look(d), k) }
        queue.async { [weak self] in
            let look = Self.look(d)
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.turn == t, self.key == k { self.remember(look, k) } } }
        }
    }

    nonisolated private static func look(_ d: [Display]) -> (all: Windows, visible: Set<CGWindowID>) {
        let l = list()
        return (l.compactMapValues { w in Place(w.frame, on: d).map { (w.pid, $0) } }, Set(l.filter(\.value.visible).keys))
    }

    private func remember(_ look: (all: Windows, visible: Set<CGWindowID>), _ k: String) {
        let all = look.all
        if Self.isAllowed {
            // Come into sight just now, like those of a program that was hidden: once more. In sight and still not put back: its
            // program would not, and by now it is where somebody wants it.
            let shown = late.filter { look.visible.contains($0.key) }, new = shown.filter { unseen.contains($0.key) }
            late = late.filter { shown[$0.key] == nil || new[$0.key] != nil }
            unseen = Set(late.keys).subtracting(look.visible)
            if !new.isEmpty { put(new, in: 0, since: now - 11) }
        }
        // Where those belong that are still in the wrong place.
        windows[k] = (windows[k] ?? []).suffix(1) + [(now, all.merging(late.filter { all[$0.key] != nil }) { _, belongs in belongs })]
    }

    private func noteSizes() {
        let screens = Displays.connected(), k = Profiles.key(screens.map(\.display))
        guard key == k, !isBusy() else { return }
        modes[k] = Dictionary(screens.compactMap { s in CGDisplayCopyDisplayMode(Displays.number(s.screen)).map { (s.display.id, $0) } }) { a, _ in a }
    }

    /// Displays come and go, or sleep: what windows do now is not what anybody wanted.
    func interrupted() {
        // macOS may have moved windows already when the last look was taken.
        if let key, let l = windows[key], l.count > 1, now - l[1].at < 3 { windows[key] = [l[0]] }
        forget()
    }

    /// The Mac is about to sleep, or was locked. Nothing has moved yet.
    func leaving() {
        if isOn { note(atOnce: true) }
        forget()
    }

    private func forget() {
        key = nil
        late = [:]
        unseen = []
        turn += 1
    }

    func isSettled(on d: [Display]) -> Bool { !isOn || key == Profiles.key(d) }

    // MARK: Put back

    /// Before the displays are arranged.
    func putSizesBack() {
        let screens = Displays.connected(), d = screens.map(\.display)
        guard isOn, key == nil, let old = modes[Profiles.key(d)] else { return }
        // While they touch only at a corner it must not outlast the app.
        _ = Displays.putBack(screens.compactMap { s in old[s.display.id].map { (s.screen, $0) } }, Layout.isConnected(d) ? .forSession : .forAppOnly)
    }

    /// After they are arranged. macOS moves windows itself for a while, hence a second look.
    func putWindowsBack() {
        guard isOn else { return }
        guard key == nil else {
            noteSizes()     // one the user has just chosen
            return putLate()
        }
        // Behind the lock screen windows cannot be moved, and macOS moves them once more afterwards. We are called again then.
        guard !Self.isLocked else { return }
        let k = Profiles.key(Displays.connected().map(\.display))
        key = k
        turn += 1
        quiet = now + 12
        guard let all = windows[k]?.last?.all else { return }
        late = all
        for wait in [1.0, 4, 9] { put(all, in: wait, since: now) }
    }

    private func putLate() {
        guard isOn, key != nil, !late.isEmpty else { return }
        put(late, in: 0, since: now)
    }

    private static var isLocked: Bool { (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true }

    /// `since` when all this began.
    private func put(_ wanted: Windows, in wait: Double, since: TimeInterval) {
        let t = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.turn == t else { return }
                guard Self.isAllowed else { return self.allowed = false }
                // Never out of somebody's hand.
                if CGEventSource.buttonState(.combinedSessionState, button: .left) { return self.put(wanted, in: 1, since: since) }
                // Dragged in the meantime: what is in front has been put there by somebody, not by macOS.
                let dragged = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDragged) < self.now - since
                let front = dragged ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
                let d = Displays.connected().map(\.display)
                self.queue.async {
                    let found = Self.list()
                    var moves: [pid_t: [CGWindowID: CGRect]] = [:], fine: Set<CGWindowID> = []
                    for (id, w) in wanted {
                        guard w.pid != front, let f = found[id]?.frame, let to = w.place.target(from: f, on: d) else {
                            fine.insert(id)
                            continue
                        }
                        moves[w.pid, default: [:]][id] = to
                    }
                    // Asked again before each window: a program that hangs takes a while.
                    let goOn = { DispatchQueue.main.sync { MainActor.assumeIsolated { self.turn == t && self.isOn && Displays.connected().map(\.display) == d } } }
                    for (pid, m) in moves { fine.formUnion(Self.move(m, of: pid, while: goOn)) }
                    DispatchQueue.main.async { MainActor.assumeIsolated { if self.turn == t { fine.forEach { self.late[$0] = nil } } } }
                }
            }
        }
    }

    // MARK: On the queue

    /// Ordinary windows on all desktops. Needs no permission.
    nonisolated static func list() -> [CGWindowID: (pid: pid_t, frame: CGRect, visible: Bool)] {
        let l = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return Dictionary(l.compactMap { w in
            guard w[kCGWindowLayer] as? Int == 0, let id = w[kCGWindowNumber] as? CGWindowID, let pid = w[kCGWindowOwnerPID] as? pid_t, pid != getpid(),
                  let b = w[kCGWindowBounds] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.width >= 60, r.height >= 40 else { return nil }
            return (id, (pid, r, w[kCGWindowIsOnscreen] as? Bool == true))
        }) { a, _ in a }
    }

    /// Those that are where they belong now, or are none of our business.
    nonisolated static func move(_ wanted: [CGWindowID: CGRect], of pid: pid_t, while goOn: () -> Bool = { true }) -> Set<CGWindowID> {
        var list: CFTypeRef?, done: Set<CGWindowID> = []
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &list) == .success, let all = list as? [AXUIElement] else { return [] }
        /// Nil when the program does not answer.
        func has(_ w: AXUIElement, _ name: String) -> Bool? {
            var v: CFTypeRef?
            let e = AXUIElementCopyAttributeValue(w, name as CFString, &v)
            return e == .cannotComplete ? nil : e == .success && v as? Bool == true
        }
        for w in all {
            var id: CGWindowID = 0
            guard number(of: w, &id) == .success, let r = wanted[id] else { continue }
            guard goOn(), let small = has(w, kAXMinimizedAttribute), let full = has(w, "AXFullScreen") else { return done }
            if small || full {
                done.insert(id)
                continue
            }
            var at = r.origin, size = r.size
            guard let p = AXValueCreate(.cgPoint, &at), let s = AXValueCreate(.cgSize, &size) else { continue }
            // The size first and last: on the way it is limited to the display the window is on.
            AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s)
            let moved = AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, p) == .success
            AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, s)
            if moved { done.insert(id) }
        }
        return done
    }
}

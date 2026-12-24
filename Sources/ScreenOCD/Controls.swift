import AppKit
import os
import ScreenOCDCore

/// Brightness and volume of every display.
@MainActor
final class Controls: ObservableObject {
    /// What the panel shows of one display.
    struct Row: Identifiable {
        let id: CGDirectDisplayID
        let name: String
        /// 0 to 1; up to `top` with the extra brightness.
        var brightness: Double?
        let top: Double
        var volume: Double?
        var touched = Date.distantPast
    }
    @Published private(set) var rows: [Row] = []
    /// The display whose slider is in the hand.
    private var held: CGDirectDisplayID?

    /// One display. Touched on `Panel.queue` only, except for the name and the rows.
    private final class Unit: @unchecked Sendable {
        let id: CGDirectDisplayID, name: String, panel: Panel, speaker: Speaker?
        var pressed = Date.distantPast, unmuted: Double?        // for the keys
        var touched: Date?                                      // someone set it; not learned yet
        var led = -1.0                                          // the leader's brightness we last acted on
        init(id: CGDirectDisplayID, name: String, panel: Panel, speaker: Speaker?) { self.id = id; self.name = name; self.panel = panel; self.speaker = speaker }
        var brightness: Double? { panel.level.map { $0.brightness / panel.top } }
        var volume: Double? { panel.volume ?? (speaker?.hasVolume == true ? speaker?.volume : nil) }
        @discardableResult
        func set(brightness v: Double) -> Bool {
            guard var l = panel.level else { return false }
            l.brightness = panel.top == 1 ? v : (v * panel.top).rounded()
            return panel.set(l)
        }
        @discardableResult
        func set(volume v: Double) -> Bool {
            if panel.volume != nil { return panel.set(volume: v) }
            speaker?.set(v)
            return true
        }
    }

    /// `leads`: an Apple display. Kept here because the panel itself may only be asked on its queue.
    private var units: [(unit: Unit, bright: Bool, leads: Bool)] = []
    private var extras: [CGDirectDisplayID: Extra] = [:]
    private var asked = 0
    private var looking = false
    private let sign = LevelSign()
    var onFound: ((KeyMap) -> Void)?
    var onLearned: (([String: Follow]) -> Void)?
    var follows: [String: Follow] = [:]
    /// While brightness is being matched by eye or put back.
    var paused: Bool { get { hold.withLock { $0 } } set { hold.withLock { $0 = newValue }; if newValue { noExtra() } } }
    private let hold = OSAllocatedUnfairLock(initialState: false)
    private var learning = false
    private var following: Timer?

    /// Back to normal light.
    func noExtra() { extras.values.forEach { $0.value = 0 } }

    /// Asks every display what it has. Takes up to a second for a monitor.
    func find() {
        noExtra()       // after sleep or with other displays, start from normal light
        find(again: [6, 15, 30])
    }

    private func find(again: [Double]) {
        asked += 1
        looking = true
        let turn = asked, screens = Displays.connected().map { (Displays.number($0.screen), $0.display.name) }
        Panel.queue.async { [weak self] in
            let speakers = Speaker.all(), names = screens.map(\.1)
            let found = zip(screens, Panel.open(screens.map(\.0), volume: true)).map { s, p in
                // By name; two displays of the same name cannot be told apart.
                let mine = CGDisplayIsBuiltin(s.0) != 0 ? speakers.filter(\.isBuiltin) : speakers.filter { !$0.isBuiltin && $0.name.hasPrefix(s.1) }
                return Unit(id: s.0, name: s.1, panel: p, speaker: mine.count == 1 && names.filter { $0 == s.1 }.count == 1 ? mine[0] : nil)
            }
            let values = found.map { ($0.brightness, $0.volume, $0.panel.isApple) }
            let missing = found.contains { $0.brightness == nil || $0.panel.hidesVolume }
            let map = KeyMap(found.map {
                KeyMap.Unit(id: $0.id, name: $0.name, isBuiltin: CGDisplayIsBuiltin($0.id) != 0, hasBrightness: $0.brightness != nil, hasVolume: $0.panel.volume != nil)
            })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, turn == self.asked else { return }
                    self.looking = false
                    self.onFound?(map)
                    self.units = zip(found, values).map { ($0, $1.0 != nil, $1.2) }
                    self.rows = zip(found, values).map { Row(id: $0.id, name: $0.name, brightness: $1.0, top: $1.2 && Extra.has($0.id) ? 2 : 1, volume: $1.1) }
                    // Just plugged in or woken up, a monitor may not answer yet.
                    if missing, let wait = again.first {
                        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { MainActor.assumeIsolated { if turn == self.asked { self.find(again: Array(again.dropFirst())) } } }
                    }
                }
            }
        }
    }

    private func extra(_ id: CGDirectDisplayID, _ x: Double) {
        guard !paused else { return }
        let e = extras[id] ?? Extra(id)
        extras[id] = e
        e.value = x
    }

    func set(brightness x: Double, of id: CGDirectDisplayID) {
        guard !paused, let i = rows.firstIndex(where: { $0.id == id }), let u = units.first(where: { $0.unit.id == id })?.unit else { return }
        rows[i].brightness = x
        rows[i].touched = Date()
        if rows[i].top > 1 { extra(id, max(x - 1, 0)) }
        Self.send("b\(id)") { [hold] in
            guard !hold.withLock({ $0 }) else { return }
            if u.set(brightness: min(x, 1)) { u.touched = Date() }
        }
    }

    func hold(_ id: CGDirectDisplayID, _ on: Bool) {
        held = on ? id : nil
        if !on, let i = rows.firstIndex(where: { $0.id == id }) { rows[i].touched = Date() }
    }

    func set(volume x: Double, of id: CGDirectDisplayID) {
        guard let i = rows.firstIndex(where: { $0.id == id }), let u = units.first(where: { $0.unit.id == id })?.unit else { return }
        rows[i].volume = x
        rows[i].touched = Date()
        Self.send("v\(id)") { u.set(volume: x) }
    }

    /// One press of a key.
    func press(_ press: Keys.Press, on id: CGDirectDisplayID) {
        guard let u = units.first(where: { $0.unit.id == id })?.unit else { return }
        let hasExtra = rows.contains { $0.id == id && $0.top > 1 }
        if case .brightness(let up, let fine) = press, let e = extras[id]?.value, e > 0 { return more(e, up, fine, u) }
        let at = Date()
        Panel.queue.async { [weak self] in
            // Something else may have changed it since the last press.
            if Date().timeIntervalSince(u.pressed) > 3 { u.panel.reread() }
            u.pressed = Date()
            let symbol: String, value: Double, took: Bool
            switch press {
            case .brightness(let up, let fine):
                guard let b = u.brightness else { return }
                if up, hasExtra, b > 0.999 {
                    return DispatchQueue.main.async { MainActor.assumeIsolated {
                        // Not when the slider has been moved since.
                        if let self, self.rows.contains(where: { $0.id == id && $0.touched < at }) { self.more(0, up, fine, u) }
                    } }
                }
                value = KeySteps.next(from: b, up: up, fine: fine, top: u.panel.top)
                took = u.set(brightness: value)
                if took { u.touched = Date() }
                symbol = "sun.max.fill"
            case .volume(let up, let fine):
                guard let v = u.panel.volume else { return }
                value = KeySteps.next(from: v, up: up, fine: fine, top: u.panel.loudest)
                took = u.set(volume: value)
                symbol = value > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill"
            case .mute:
                guard let v = u.panel.volume else { return }
                value = v > 0 ? 0 : u.unmuted ?? 0.25
                if v > 0 { u.unmuted = v }
                took = u.set(volume: value)
                symbol = value > 0 ? "speaker.wave.2.fill" : "speaker.slash.fill"
            }
            // It does not answer any more: look for it again, and leave the keys to macOS until it is found.
            if !took {
                return DispatchQueue.main.async { MainActor.assumeIsolated {
                    // Once for all the presses that were waiting.
                    guard let self, !self.looking, self.units.contains(where: { $0.unit === u }) else { return }
                    self.onFound?(KeyMap())
                    self.find(again: [6, 15, 30])
                } }
            }
            // What the display has now, not what was asked of it.
            let now = symbol == "sun.max.fill" ? u.brightness : u.volume
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.sign.show(symbol, now ?? value, on: id, name: u.name) } }
        }
    }

    /// The keys above full brightness.
    private func more(_ now: Double, _ up: Bool, _ fine: Bool, _ u: Unit) {
        let x = KeySteps.next(from: now, up: up, fine: fine)
        extra(u.id, x)
        sign.show("sun.max.fill", x > 0 ? x : 1, on: u.id, name: u.name, extra: x > 0)
    }

    /// The displays with loudspeakers whose volume can be set.
    var ears: [Listener.Ear] {
        rows.compactMap { r in
            guard let v = r.volume, let u = units.first(where: { $0.unit.id == r.id })?.unit, let s = u.speaker else { return nil }
            return .init(screen: r.id, name: r.name, device: s.id, volume: v, isMuted: s.isMuted) { x in
                Panel.queue.async {
                    u.set(volume: x)
                    // A monitor's own volume does not end what macOS has muted.
                    if x > 0, s.isMuted { s.mute(false) }
                }
            } mute: { Panel.queue.async { s.mute() } }
        }
    }

    // MARK: One bright, all bright

    /// The Apple display that leads, and the monitors that can follow.
    private var team: (leader: Unit, others: [Unit])? {
        let all = units.filter(\.bright), apple = all.filter(\.leads).map(\.unit)
        guard let leader = apple.first(where: { $0.id == CGMainDisplayID() }) ?? apple.first else { return nil }
        let others = all.filter { !$0.leads }.map(\.unit)
        return others.isEmpty ? nil : (leader, others)
    }
    var canFollow: Bool { team != nil }
    var isFollowing: Bool { following != nil }

    func follow(_ on: Bool) {
        following?.invalidate()
        following = nil
        guard on else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.step() } }
        t.tolerance = 0.3
        RunLoop.main.add(t, forMode: .common)
        following = t
    }

    /// They look equal now: remember it.
    func learn() {
        guard let (leader, others) = team else { return }
        learning = true         // nobody follows what was true before
        Panel.queue.async { [weak self] in
            leader.panel.reread()
            others.forEach { $0.panel.reread(); $0.touched = nil; $0.led = -1 }
            self?.tell(leader, others)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.learning = false } }
        }
    }

    nonisolated private func tell(_ leader: Unit, _ now: [Unit]) {
        guard let l = leader.brightness else { return }
        let said = now.compactMap { u in u.brightness.map { (u.panel.uuid, $0) } }
        DispatchQueue.main.async { MainActor.assumeIsolated {
            for (id, own) in said { self.follows[id, default: Follow()].learn(leader: l, own: own) }
            self.onLearned?(self.follows)
        } }
    }

    private func step() {
        guard !paused, !learning, let (leader, others) = team, CGDisplayIsAsleep(leader.id) == 0 else { return }
        let follows = follows
        Panel.queue.async { [weak self, hold] in
            guard !hold.withLock({ $0 }) else { return }
            leader.panel.reread()      // an Apple display answers at once
            guard let l = leader.brightness, l > 0.01 else { return }      // asleep or dimmed right down
            for u in others {
                if let t = u.touched {
                    // Set by hand: that is how it should look from now on. Wait until the hand is off.
                    if Date().timeIntervalSince(t) > 1.5 { u.touched = nil; u.led = l; self?.tell(leader, [u]) }
                    continue
                }
                guard let f = follows[u.panel.uuid], let want = f.own(at: l) else { self?.tell(leader, [u]); continue }
                guard abs(l - u.led) >= 0.01, let now = u.brightness else { continue }
                let top = u.panel.top, goal = (want * top).rounded(), at = (now * top).rounded()
                // One value after the other, so that it glides. The rest comes with the next round.
                let far = min(abs(goal - at), 8)
                var n = 0.0
                while n < far, u.touched == nil, !hold.withLock({ $0 }) { n += 1; u.set(brightness: (at + (goal > at ? n : -n)) / top) }
                if u.brightness.map({ ($0 * top).rounded() }) == goal { u.led = l }
            }
        }
    }

    /// Other programs, the keys and the light in the room change them too.
    func update() {
        let now = units.map(\.unit)
        Panel.queue.async { [weak self] in
            for u in now {
                u.panel.reread()
                let b = u.brightness, v = u.volume
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    // An answer that was on its way must not pull the knob out of the hand.
                    guard let self, self.held != u.id, let i = self.rows.firstIndex(where: { $0.id == u.id }), Date().timeIntervalSince(self.rows[i].touched) > 1.5 else { return }
                    let e = self.extras[u.id]?.value ?? 0, shown = e > 0 ? 1 + e : b
                    if let shown, self.rows[i].brightness != shown { self.rows[i].brightness = shown }
                    if let v, self.rows[i].volume != v { self.rows[i].volume = v }
                } }
            }
        }
    }

    // A slider sends far more values than a monitor can take: only the latest goes out.
    nonisolated private static let lock = NSLock()
    nonisolated(unsafe) private static var latest: [String: @Sendable () -> Void] = [:]
    private static func send(_ key: String, _ action: @escaping @Sendable () -> Void) {
        let waiting = lock.withLock { latest.updateValue(action, forKey: key) != nil }
        guard !waiting else { return }
        Panel.queue.async { lock.withLock { latest.removeValue(forKey: key) }?() }
    }
}

import AppKit
import ScreenOCDCore
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class App: NSObject, NSApplicationDelegate {
    private let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ScreenOCD/displays.json")
    private var profiles = Profiles()
    private let pointer = Pointer()
    private let controls = Controls()
    private lazy var keys = Keys { [weak self] press, id in
        // While brightness is being matched by eye the keys do nothing.
        if self?.leveler != nil, case .brightness = press { return }
        self?.controls.press(press, on: id)
    }
    private var aligner: Aligner?
    private var leveler: Leveler?
    private var listener: Listener?
    private var spreader: Spreader?
    private var choosing = false
    private let keeper = Keeper()
    private var resizing = false
    private var holding = false         // keeps the displays together
    private var waking = 0
    private var refused: [Display] = [] // macOS did not take these apart
    private var running: [Display] = []
    private var seen: [String: CGRect] = [:]
    private var item: NSStatusItem?
    private var panel: PanelWindow?
    private let model = PanelModel()
    private var settling: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        do { profiles = try Profiles.load(file) } catch {
            // Set aside, so that saving a new line-up does not wipe out the others in it.
            let aside = file.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: file, to: aside)
            say(tr("load.failed"), "\(aside.path)\n\(error.localizedDescription)")
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "align.vertical.center", accessibilityDescription: "ScreenOCD")
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        self.item = item
        model.act = { [weak self] in self?.act($0) }
        let p = PanelWindow(item, model: model, controls: controls)
        p.tick = { [weak self] in
            self?.controls.update()
            self?.noteKeys()
        }
        panel = p
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.displaysChanged()
            }
        }
        // The way to a monitor is a new one after sleep, and macOS does not always report a change.
        let awake: @Sendable (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { self?.woke() } }
        }
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main, using: awake)
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main, using: awake)
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keeper.leaving() }
        }
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.keeper.leaving()
                    self?.controls.noExtra()
                    self?.stop()
                    self?.keys.map = KeyMap()      // until the monitors answer again
                }
            }
        }
        refresh()
        controls.onFound = { [weak self] in self?.keys.map = $0 }
        controls.follows = profiles.follows ?? [:]
        controls.onLearned = { [weak self] in
            self?.profiles.follows = $0
            self?.save()
        }
        controls.find()
        controls.follow(profiles.following == true)
        if profiles.keys == true { keys.turn(true) }
        keeper.isBusy = { [weak self] in self.map { $0.needsTogether || $0.spreader != nil || $0.settling?.isValid == true } ?? true }
        keeper.onLost = { [weak self] in
            // It may be back before anybody asks: then nothing looks different, but the windows have moved.
            self?.seen = [:]
            self?.running = []
            self?.displaysChanged()
        }
        if profiles.keeping == true { keeper.turn(true) }
        if matches == nil, Displays.connected().count > 1 { align() }
    }

    /// These need the displays side by side.
    private var needsTogether: Bool { aligner != nil || leveler != nil || resizing || holding }
    private var isBusy: Bool { needsTogether || spreader != nil || choosing }

    /// A display can drop out for a moment and come back; act on what is there once it has been quiet for two seconds.
    private func displaysChanged() {
        let now = places(Displays.connected().map(\.display))
        // Our own doing, or only the light: macOS reports that here too.
        if now == places(running) || now == seen { return }
        pointer.run(nil)
        panel?.close()      // the icon may be somewhere else now
        controls.noExtra()
        keys.map = KeyMap()     // keys nobody can act on go to macOS
        // A display came or went: what covers the others must not wait.
        let ids = Set(now.keys)
        if let l = leveler, Set(l.displays.map(\.id)) != ids { l.finish(keep: false) }
        if let a = aligner, Set(a.displays.map(\.id)) != ids { a.finish(nil) }
        if let s = spreader, Set(s.displays.map(\.id)) != ids { s.finish(false) }
        listener?.finish(keep: false)
        if !keeper.isSettled(on: Displays.connected().map(\.display)) { keeper.interrupted() }
        settling?.invalidate()
        settling = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let l = self.leveler, l.displays != Displays.connected().map(\.display) { l.finish(keep: false) }
                if let a = self.aligner, a.displays != Displays.connected().map(\.display) { a.finish(nil) }
                if let s = self.spreader, s.displays != Displays.connected().map(\.display) { s.finish(false) }
                self.settling = nil
                self.arrangeAgain()
                self.controls.find()
            }
        }
    }

    private func arrangeAgain() {
        let awake = !isAsleep
        // Another one may have come without having been noticed.
        if !keeper.isSettled(on: Displays.connected().map(\.display)) { keeper.interrupted() }
        if awake { keeper.putSizesBack() }
        refresh()
        if awake { keeper.putWindowsBack() }
    }

    /// While the displays slept macOS may have put them back side by side, and refused to have them moved.
    /// Some displays take their time.
    private func woke(again: [Double] = [3, 6, 12, 30]) {
        refused = []
        waking += 1
        let turn = waking
        arrangeAgain()
        controls.find()
        guard isAsleep, let wait = again.first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated { if let self, turn == self.waking { self.woke(again: Array(again.dropFirst())) } }
        }
    }

    private var isAsleep: Bool { Displays.connected().contains { CGDisplayIsAsleep(Displays.number($0.screen)) != 0 } }

    private func stop() {
        aligner?.finish(nil)
        leveler?.finish(keep: false)
        listener?.finish(keep: false)
        spreader?.finish(false)
    }

    /// Nil when there are none for these displays, or when they have changed places since.
    private var matches: [Match]? {
        let d = Displays.connected().map(\.display)
        return profiles.sets[Profiles.key(d)].flatMap { Layout.contradicts(d, matches: $0) ? nil : $0 }
    }

    private func refresh() {
        // Nothing can be arranged now; `woke` does it, or the next change macOS reports, whatever it is.
        if isAsleep {
            running = []
            seen = [:]
            return pointer.run(nil)
        }
        defer { seen = places(Displays.connected().map(\.display)) }
        let screens = Displays.connected(), d = screens.map(\.display)
        let on = profiles.enabled && !needsTogether && d.count > 1
        let desk = matches.flatMap { Layout.together(d, matches: $0) }
        if on, places(refused) != places(desk ?? []), let matches, let desk, !Layout.isEven(desk, matches: matches), !Displays.crispCrosses, let o = Layout.apart(d) {
            if d.map(\.frame.origin) != o { _ = Displays.move(screens.map(\.screen), to: o, forever: false) }
            let now = Displays.connected().map(\.display)
            if now.map(\.frame.origin) == o {
                running = now
                return pointer.run(Engine(displays: desk, matches: matches, real: now.map(\.frame)))
            }
            refused = desk
        }
        // For now only: what macOS has saved stays the way it was.
        func areApart() -> Bool { !Layout.isConnected(Displays.connected().map(\.display)) }
        if let desk, areApart() { _ = Displays.move(screens.map(\.screen), to: desk.map(\.frame.origin), forever: false) }
        // Without us nobody gets from one to the other: rather what macOS has saved.
        if areApart() { CGRestorePermanentDisplayConfiguration() }
        running = on && matches != nil ? Displays.connected().map(\.display) : []
        pointer.run(running.isEmpty ? nil : Engine(displays: running, matches: matches ?? []))
    }

    private func places(_ d: [Display]) -> [String: CGRect] { Dictionary(d.map { ($0.id, $0.frame) }) { a, _ in a } }

    /// Lines, patches and new sizes need the displays side by side.
    private func whileTogether(_ go: @escaping () -> Void) {
        let before = Displays.connected().map(\.display)
        controls.noExtra()      // macOS stands still for a moment while displays move
        holding = true
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + (Displays.connected().map(\.display) == before ? 0 : 1)) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.holding = false
                // Never save new sizes while the displays touch only at a corner: the pointer could not cross without us.
                if Layout.isConnected(Displays.connected().map(\.display)) { go() } else { self.say(tr("arrange.failed"), "") }
                if !self.isBusy { self.refresh() }
            }
        }
    }

    @objc private func togglePanel() {
        if panel?.isOpen == false {
            model.showsSizes = false
            describe()
            controls.update()
        }
        panel?.toggle()
    }

    private func act(_ a: PanelModel.Action) {
        switch a {
        case .cross: toggle()
        case .follow: toggleFollow()
        case .keys: toggleKeys()
        case .keep: toggleKeeping()
        case .undoWallpaper: undoWallpaper()
        case .login: login()
        case .undoLevels: undoLevel()
        case .quit: NSApp.terminate(nil)
        default:
            // These take over the displays or ask something.
            panel?.close()
            switch a {
            case .align: align()
            case .level: level()
            case .listen: listen()
            case .wallpaper: chooseWallpaper()
            case .size(let m): resize(m)
            case .undoSizes: undoSizes()
            case .allowKeys: Keys.openSettings()
            default: break
            }
        }
        describe()
    }

    /// Everything the panel shows besides the sliders.
    private func describe() {
        let screens = Displays.connected(), d = screens.map(\.display), ids = d.map(\.id)
        var s = PanelState()
        s.isMatched = matches != nil
        s.canMatch = s.isMatched || !Layout.neighbours(d).isEmpty
        s.picture = matches.flatMap { Layout.picture(d, matches: $0) } ?? d.map(\.frame)
        for (x, d) in screens {
            let mm = d.reportedMM, inch = (mm.width * mm.width + mm.height * mm.height).squareRoot() / 25.4
            s.sizes[Displays.number(x)] = "\(Int(d.frame.width)) × \(Int(d.frame.height))" + (inch > 5 ? " · " + tr("inches", Int(inch.rounded())) : "")
        }
        s.crosses = profiles.enabled
        s.canHear = controls.ears.count > 1
        s.canFollow = controls.canFollow
        s.follows = controls.isFollowing
        s.keys = keys.isOn
        s.keeps = keeper.isOn
        s.canUndoWallpaper = ids.contains { profiles.wallpapersBefore?[$0] != nil }
        s.canUndoSizes = ids.contains { profiles.sizesBefore?[$0] != nil }
        s.canUndoLevels = ids.contains { profiles.levelsBefore?[$0] != nil }
        s.opensAtLogin = SMAppService.mainApp.status == .enabled
        if let matches { sizes(matches, into: &s) }
        model.state = s
        noteKeys()
    }

    private func noteKeys() {
        let n: PanelState.KeysNote = !keys.isOn ? .none : !keys.isWorking ? .permission : Keys.crispHasKeys ? .crisp : .none
        if model.state.keysNote != n { model.state.keysNote = n }
        let ask = n == .permission || keeper.isOn && !Keeper.isAllowed
        if model.state.needsPermission != ask { model.state.needsPermission = ask }
        if model.state.canFollow != controls.canFollow { model.state.canFollow = controls.canFollow }
    }

    private func align() {
        guard !isBusy else { return }
        whileTogether { [weak self] in self?.startAligning() }
    }

    private func startAligning() {
        let screens = Displays.connected(), key = Profiles.key(screens.map(\.display))
        let a = Aligner(screens) { [weak self] result in
            guard let self else { return }
            aligner = nil
            if let result {
                profiles.sets[key] = result
                profiles.enabled = true
                save()
                arrange()
            }
            refresh()
        }
        guard a.isPossible else { return }
        aligner = a
        controls.noExtra()
        refresh()
        a.start()
    }

    // MARK: Same size

    private func sizes(_ matches: [Match], into s: inout PanelState) {
        let screens = Displays.connected(), d = screens.map(\.display), modes = screens.compactMap { Displays.modes($0.screen) }
        guard let heights = Sizes.heights(d, matches: matches), modes.count == d.count else { return }
        let now = modes.map(\.current)
        s.difference = tr("sizes.left", percent(Sizes.difference(now, heights: heights)))
        s.choices = Sizes.options(current: now, available: modes.map(\.all), heights: heights).enumerated().map { n, o in
            let parts = d.indices.filter { o.modes[$0] != now[$0] }.map { i -> (name: String, size: String) in
                let hz = o.modes[i].hz < now[i].hz - 1 ? tr("sizes.hz", Int(now[i].hz.rounded()), Int(o.modes[i].hz.rounded())) : ""
                return (d[i].name, "\(o.modes[i].width) × \(o.modes[i].height)\(hz)")
            }
            return .init(id: n, parts: parts, detail: tr("sizes.left", percent(o.difference)), modes: Dictionary(zip(d.map(\.id), o.modes)) { a, _ in a })
        }
    }

    private func percent(_ x: Double) -> String { x.formatted(.percent.precision(.fractionLength(x < 0.0995 ? 1 : 0))) }

    private func resize(_ want: [String: Mode]) {
        set(want) { [weak self] before in self?.profiles.sizesBefore = before.merging(self?.profiles.sizesBefore ?? [:]) { _, first in first } }
    }

    private func undoSizes() {
        if let want = profiles.sizesBefore { set(want) { [weak self] now in self?.profiles.sizesBefore = want.filter { now[$0.key] == nil } } }
    }

    /// Changes the sizes, then asks. No answer within 15 seconds puts them back: a display may have stayed black.
    private func set(_ want: [String: Mode], kept: @escaping ([String: Mode]) -> Void) {
        guard !isBusy else { return }
        whileTogether { [weak self] in self?.change(want, kept: kept) }
    }

    private func change(_ want: [String: Mode], kept: @escaping ([String: Mode]) -> Void) {
        let screens = Displays.connected()
        let before = Dictionary(screens.compactMap { s in Displays.modes(s.screen).map { (s.display.id, $0.current) } }) { a, _ in a }
        func pick(_ m: [String: Mode]) -> [(screen: NSScreen, mode: Mode)] { Displays.connected().compactMap { s in m[s.display.id].map { (s.screen, $0) } } }
        guard Displays.resize(pick(want), forever: false) else { return say(tr("sizes.failed"), "") }
        resizing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let keep = self.confirm(), same = Displays.connected().map(\.display.id) == screens.map(\.display.id)
                let saved = keep && same && Displays.resize(pick(want), forever: true)
                if saved {
                    self.arrange()
                    kept(before)
                    self.save()
                } else {
                    // Nothing has been saved yet, so macOS still knows how it was.
                    CGRestorePermanentDisplayConfiguration()
                    // Unless another program had set the sizes for the time being only.
                    let back = pick(before).filter { Displays.modes($0.screen)?.current != $0.mode }
                    if !back.isEmpty { _ = Displays.resize(back, forever: false) }
                    if keep { self.say(tr("sizes.failed"), "") }
                }
                self.resizing = false
                self.refresh()
            }
        }
    }

    private func confirm() -> Bool {
        let a = NSAlert()
        a.messageText = tr("keep")
        a.addButton(withTitle: tr("keep.yes"))
        a.addButton(withTitle: tr("keep.no"))
        var left = 15
        a.informativeText = tr("keep.time", left)
        let t = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                left -= 1
                a.informativeText = tr("keep.time", left)
                if left <= 0 { NSApp.abortModal() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        defer { t.invalidate() }
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    private func arrange() {
        let screens = Displays.connected()
        if let matches, let o = Layout.arranged(screens.map(\.display), matches: matches), !Displays.move(screens.map(\.screen), to: o) { say(tr("arrange.failed"), "") }
    }

    // MARK: Brightness and white

    private func level() {
        guard !isBusy else { return }
        whileTogether { [weak self] in self?.openPanels() }
    }

    private func openPanels() {
        holding = true
        let ids = Displays.connected().map { Displays.number($0.screen) }
        Panel.queue.async { [weak self] in
            let panels = Panel.open(ids)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let screens = Displays.connected()
                    guard let self else { return }
                    self.holding = false
                    defer { if self.leveler == nil { self.refresh() } }
                    guard !self.isBusy,
                          screens.map({ Displays.number($0.screen) }) == ids else { return }
                    var before: [String: Level] = [:]
                    let l = Leveler(screens, panels: panels, matches: self.matches ?? []) { [weak self] changed in
                        guard let self else { return }
                        self.leveler = nil
                        self.controls.paused = false
                        if changed {
                            self.controls.learn()
                            self.profiles.levelsBefore = before.merging(self.profiles.levelsBefore ?? [:]) { _, first in first }
                            self.save()
                        }
                        self.refresh()
                    }
                    guard l.isPossible else { return self.say(tr("level.none"), tr("level.none.why")) }
                    before = l.levelsBefore
                    self.leveler = l
                    self.controls.paused = true
                    self.refresh()
                    l.start()
                }
            }
        }
    }

    private func listen() {
        guard !isBusy, listener == nil else { return }
        listener = Listener(controls.ears) { [weak self] _ in self?.listener = nil }
        if let l = listener, !l.start() {
            listener = nil
            say(tr("sound.none"), "")
        }
    }

    private func undoLevel() {
        guard leveler == nil, let before = profiles.levelsBefore else { return }
        let screens = Displays.connected(), ids = screens.map { Displays.number($0.screen) }, levels = screens.map { before[$0.display.id] }
        let names = screens.map(\.display.id)
        controls.paused = true
        Panel.queue.async { [weak self] in
            var restored: Set<String> = []
            for (i, p) in Panel.open(ids).enumerated() { if let l = levels[i], p.set(l) { restored.insert(names[i]) } }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.controls.paused = false
                    let left = before.filter { !restored.contains($0.key) }
                    self.profiles.levelsBefore = left.isEmpty ? nil : left
                    self.save()
                    self.describe()
                    if restored.isEmpty { self.say(tr("level.none"), tr("level.none.why")) } else { self.controls.learn() }
                }
            }
        }
    }

    private func toggle() {
        profiles.enabled.toggle()
        save()
        refresh()
    }

    private func toggleFollow() {
        controls.follow(!controls.isFollowing)
        profiles.following = controls.isFollowing
        save()
    }

    private func toggleKeeping() {
        keeper.turn(!keeper.isOn, asking: true)
        profiles.keeping = keeper.isOn
        save()
    }

    // MARK: One picture over all displays

    private var pictures: URL { file.deletingLastPathComponent().appendingPathComponent("Wallpaper", isDirectory: true) }

    private func chooseWallpaper() {
        guard !isBusy, listener == nil, matches != nil else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.level = .modalPanel       // must not get lost behind other windows
        p.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        choosing = true
        p.begin { [weak self] answer in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard answer == .OK, let url = p.url else { return self.choosing = false }
                // As sharp as all displays side by side can show.
                let most = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.reduce(0, +)
                DispatchQueue.global(qos: .userInitiated).async {
                    let picture = Spreader.load(url, atMost: most)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self.choosing = false
                            if let picture { self.spread(picture) } else { self.say(tr("spread.unreadable"), url.lastPathComponent) }
                        }
                    }
                }
            }
        }
    }

    private func spread(_ picture: CGImage) {
        let screens = Displays.connected(), key = Profiles.key(screens.map(\.display))
        guard !isBusy, listener == nil, let matches else { return say(tr("spread.changed"), "") }
        spreader = Spreader(screens, matches: matches, picture: picture, gap: profiles.gaps?[key].map { CGFloat($0) }) { [weak self] gap in
            guard let self else { return }
            let jobs = self.spreader?.jobs ?? []
            self.spreader = nil
            guard let gap else { return }
            self.profiles.gaps = (self.profiles.gaps ?? [:]).merging([key: Double(gap)]) { _, new in new }
            let folder = self.pictures
            self.choosing = true        // until it hangs
            DispatchQueue.global(qos: .userInitiated).async {
                let files = Spreader.write(jobs, of: picture, into: folder)
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    self.choosing = false
                    func shape(_ d: Display) -> String { "\(d.id) \(d.frame.size)" }
                    guard jobs.map({ shape($0.display) }) == Displays.connected().map({ shape($0.display) }) else { return self.say(tr("spread.changed"), "") }
                    self.hang(files ?? [:])
                } }
            }
        }
        guard let s = spreader else { return say(tr("spread.changed"), "") }
        controls.noExtra()
        s.start()
    }

    private func isOurs(_ u: URL?) -> Bool { u?.deletingLastPathComponent().path == pictures.path }

    private func hang(_ files: [String: URL]) {
        let w = NSWorkspace.shared
        var before = profiles.wallpapersBefore ?? [:], failed = files.isEmpty
        if !files.isEmpty {
            let keep = (try? Data(contentsOf: Self.store)).flatMap { WallpaperStore.toKeep(now: $0, before: try? Data(contentsOf: storeBefore), folder: pictures) }
            try? FileManager.default.removeItem(at: storeBefore)
            try? keep?.write(to: storeBefore, options: .atomic)
        }
        for (s, d) in Displays.connected() {
            guard let url = files[d.id] else { continue }
            if let old = w.desktopImageURL(for: s), !isOurs(old) {
                let o = w.desktopImageOptions(for: s)
                before[d.id] = .init(url: old, scaling: (o?[.imageScaling] as? NSNumber)?.uintValue, clipping: (o?[.allowClipping] as? NSNumber)?.boolValue)
            }
            do {
                try w.setDesktopImageURL(url, for: s, options: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true])
            } catch { failed = true }
        }
        profiles.wallpapersBefore = before.isEmpty ? nil : before
        save()
        if let record = try? Data(contentsOf: Self.store) { Spreader.tidy(pictures, record: record) }
        if failed { say(tr("spread.failed"), "") }
    }

    private static let store = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    private var storeBefore: URL { file.deletingLastPathComponent().appendingPathComponent("wallpaper-before.plist") }

    /// The whole record goes back, unless another wallpaper has been chosen since.
    private func putStoreBack() -> Bool {
        guard let now = try? Data(contentsOf: Self.store), let before = try? Data(contentsOf: storeBefore),
              WallpaperStore.onlyOurs(now: now, before: before, folder: pictures) else { return false }
        // It reads its record only when it starts, and macOS starts it again at once. Not asked nicely: it would save first.
        // Twice, should it have saved just in between.
        for _ in 0..<2 where (try? Data(contentsOf: Self.store)) != before {
            guard (try? before.write(to: Self.store, options: .atomic)) != nil else { return false }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            p.arguments = ["-KILL", "WallpaperAgent"]
            if (try? p.run()) != nil { p.waitUntilExit() }
        }
        return (try? Data(contentsOf: Self.store)) == before
    }

    private func undoWallpaper() {
        if putStoreBack() {
            profiles.wallpapersBefore = nil
            // Nothing shows them any more.
            for u in [pictures, storeBefore] { try? FileManager.default.removeItem(at: u) }
            return save()
        }
        var left = profiles.wallpapersBefore ?? [:], failed = false, others: [String] = []
        for (s, d) in Displays.connected() {
            guard let old = left[d.id] else { continue }
            guard isOurs(NSWorkspace.shared.desktopImageURL(for: s)) else {
                others.append(d.id)
                continue
            }
            var o: [NSWorkspace.DesktopImageOptionKey: Any] = [:]
            o[.imageScaling] = old.scaling
            o[.allowClipping] = old.clipping
            if (try? NSWorkspace.shared.setDesktopImageURL(old.url, for: s, options: o)) != nil {
                left[d.id] = nil
            } else { failed = true }
        }
        profiles.wallpapersBefore = left.isEmpty ? nil : left
        save()
        if failed { return say(tr("spread.failed"), "") }
        guard !others.isEmpty else { return }
        // Another one has been chosen there since, or ours is on another desktop. macOS takes a moment to put on record what has just been set.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.profiles.wallpapersBefore == left else { return }
                if (try? Data(contentsOf: Self.store)).map({ WallpaperStore.mentions(self.pictures, in: $0) }) ?? true { return self.say(tr("spread.elsewhere"), "") }
                let rest = left.filter { !others.contains($0.key) }
                self.profiles.wallpapersBefore = rest.isEmpty ? nil : rest
                self.save()
            }
        }
    }

    private func toggleKeys() {
        keys.turn(!keys.isOn, asking: true)
        profiles.keys = keys.isOn
        save()
    }

    private func login() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { say(tr("login.failed"), error.localizedDescription) }
    }

    private func save() {
        do { try profiles.save(file) } catch { say(tr("save.failed"), error.localizedDescription) }
    }

    private func say(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

@main
enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        // One at a time: two of them would both move the pointer. The lock goes when the program ends, however it ends.
        let lock = open(NSTemporaryDirectory() + "io.github.hanknano.screenocd.lock", O_CREAT | O_RDWR, 0o600)
        guard lock < 0 || flock(lock, LOCK_EX | LOCK_NB) == 0 else { exit(0) }
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

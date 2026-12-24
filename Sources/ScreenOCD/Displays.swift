import AppKit
import ScreenOCDCore

enum Displays {
    static func number(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    static func uuid(_ id: CGDirectDisplayID) -> String {
        guard let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "\(id)" }
        return CFUUIDCreateString(nil, u) as String
    }

    /// NSScreen lists a mirrored set once, which is what we want.
    static func connected() -> [(screen: NSScreen, display: Display)] {
        NSScreen.screens.map { s in
            let id = number(s)
            return (s, Display(id: uuid(id), name: s.localizedName, frame: CGDisplayBounds(id), reportedMM: CGDisplayScreenSize(id)))
        }
    }

    // MARK: Sizes

    static func mode(_ m: CGDisplayMode) -> Mode { Mode(width: m.width, height: m.height, hz: m.refreshRate) }

    /// Sharp sizes only, each once: at the present refresh rate when there is one, else at the highest.
    static func modes(_ s: NSScreen) -> (current: Mode, all: [Mode])? {
        let id = number(s)
        guard let now = CGDisplayCopyDisplayMode(id) else { return nil }
        var best: [Int: Mode] = [:]
        for m in every(id) where m.pixelWidth > m.width && m.isUsableForDesktopGUI() && abs(m.width * now.height - m.height * now.width) <= now.height * 2 {
            let old = best[m.width]
            if old == nil || (old!.hz != now.refreshRate && (m.refreshRate == now.refreshRate || m.refreshRate > old!.hz)) { best[m.width] = mode(m) }
        }
        best[now.width] = mode(now)
        return (mode(now), Array(best.values))
    }

    private static func every(_ id: CGDirectDisplayID) -> [CGDisplayMode] {
        CGDisplayCopyAllDisplayModes(id, [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary) as? [CGDisplayMode] ?? []
    }

    /// Puts back the exact modes from before. Numbers can change when a monitor comes back, so they only decide between equals.
    static func putBack(_ old: [(screen: NSScreen, mode: CGDisplayMode)], _ until: CGConfigureOption) -> Bool {
        func same(_ a: CGDisplayMode, _ b: CGDisplayMode) -> Bool { mode(a) == mode(b) && a.pixelWidth == b.pixelWidth }
        let wrong = old.compactMap { s, m -> (CGDirectDisplayID, CGDisplayMode)? in
            let id = number(s)
            guard let now = CGDisplayCopyDisplayMode(id), !same(now, m) else { return nil }
            let fits = every(id).filter { same($0, m) }
            return (fits.first { $0.ioDisplayModeID == m.ioDisplayModeID } ?? fits.first).map { (id, $0) }
        }
        var c: CGDisplayConfigRef?
        guard !wrong.isEmpty, CGBeginDisplayConfiguration(&c) == .success else { return false }
        for (id, m) in wrong where CGConfigureDisplayWithDisplayMode(c, id, m, nil) != .success {
            CGCancelDisplayConfiguration(c)
            return false
        }
        return CGCompleteDisplayConfiguration(c, until) == .success
    }

    /// Unless `forever`, macOS undoes it by itself when ScreenOCD ends, also when it crashes.
    static func resize(_ wanted: [(screen: NSScreen, mode: Mode)], forever: Bool) -> Bool {
        var c: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&c) == .success else { return false }
        for (s, m) in wanted {
            let id = number(s)
            let fits = every(id).filter { mode($0) == m }
            guard let x = fits.max(by: { $0.pixelWidth < $1.pixelWidth }), CGConfigureDisplayWithDisplayMode(c, id, x, nil) == .success else {
                CGCancelDisplayConfiguration(c)
                return false
            }
        }
        return CGCompleteDisplayConfiguration(c, forever ? .permanently : .forAppOnly) == .success
    }

    /// Same as dragging the displays in System Settings; macOS remembers it. Unless `forever`: then it is undone when ScreenOCD ends.
    static func move(_ screens: [NSScreen], to origins: [CGPoint], forever: Bool = true) -> Bool {
        var c: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&c) == .success else { return false }
        for (s, o) in zip(screens, origins) {
            guard CGConfigureDisplayOrigin(c, number(s), Int32(o.x), Int32(o.y)) == .success else {
                CGCancelDisplayConfiguration(c)
                return false
            }
        }
        return CGCompleteDisplayConfiguration(c, forever ? .permanently : .forAppOnly) == .success
    }

    /// Crisp has a switch that also takes the pointer past edges. It would send it to the wrong place when the displays are apart.
    static var crispCrosses: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.crisp.app").isEmpty
            && CFPreferencesCopyAppValue("crisp.crossDisplayGaps" as CFString, "com.crisp.app" as CFString) as? Bool == true
    }
}

import AppKit
import CoreAudio
import os
import ScreenOCDCore

/// The keyboard's brightness, volume and mute keys. The way the tap is set up and taken down is Crisp's (MIT): a tap that
/// is handled wrongly when the permission goes away freezes the mouse and the keyboard of the whole Mac.
@MainActor
final class Keys {
    enum Press: Sendable { case brightness(up: Bool, fine: Bool), volume(up: Bool, fine: Bool), mute }

    /// Shared with the tap's thread, which answers from this alone and never waits for the main thread.
    private struct Shared {
        var map = KeyMap()
        var output: SoundOutput?
        var heard = false       // since the tap was made
        var waiting = 0         // presses the main thread has not acted on yet
    }
    private let shared = OSAllocatedUnfairLock(initialState: Shared())
    private let act: (Press, CGDirectDisplayID) -> Void
    private var tap: (port: CFMachPort, source: CFRunLoopSource)?
    private var timer: Timer?
    private var stoppedAt: TimeInterval = 0
    private(set) var isOn = false

    /// `act` runs on the main thread.
    init(_ act: @escaping (Press, CGDirectDisplayID) -> Void) { self.act = act }

    var map: KeyMap {
        get { shared.withLock { $0.map } }
        set { shared.withLock { $0.map = newValue } }
    }

    /// Whether presses arrive. On macOS 27.3 an app allowed for chosen apps only gets a tap that never hears anything.
    var isWorking: Bool {
        guard tap != nil else { return false }
        if #available(macOS 27.3, *) { return shared.withLock { $0.heard } || CGPreflightPostEventAccess() }
        return true
    }

    /// `asking` shows macOS's own question for the permission. Without it nothing is asked.
    func turn(_ on: Bool, asking: Bool = false) {
        guard on != isOn else { return }
        isOn = on
        if on {
            listen(true)
            if asking { _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
            check()
            // macOS does not say when the permission comes or goes. A tap left standing after it has gone blocks all
            // input for about a second, so this has to be quicker than that. Only while the keys are on.
            let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            timer?.invalidate()
            timer = nil
            remove()
            listen(false)
        }
    }

    static func openSettings() {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility").map { _ = NSWorkspace.shared.open($0) }
    }

    private func check() {
        let allowed = AXIsProcessTrusted()
        if tap != nil, !allowed {
            interrupted()
        } else if tap == nil, isOn, allowed, ProcessInfo.processInfo.systemUptime - stoppedAt >= 3 {
            // Three seconds: right after it was taken away macOS still says the permission is there.
            make()
        }
    }

    private func interrupted() {
        stoppedAt = ProcessInfo.processInfo.systemUptime
        remove()
    }

    private func make() {
        // Key presses too: with the lid closed macOS can leave out the media event and send only the plain key.
        let mask = CGEventMask(1) << 14 | CGEventMask(1) << CGEventType.keyDown.rawValue
        // Not retained: the object lives as long as the program.
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, me in
            guard let me else { return Unmanaged.passUnretained(event) }
            return Unmanaged<Keys>.fromOpaque(me).takeUnretainedValue().takes(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()), let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        shared.withLock { $0.heard = false; $0.waiting = 0 }
        CFRunLoopAddSource(Self.loop, source, .commonModes)
        CFRunLoopWakeUp(Self.loop)
        tap = (port, source)
    }

    private func remove() {
        guard let t = tap else { return }
        CGEvent.tapEnable(tap: t.port, enable: false)
        CFRunLoopRemoveSource(Self.loop, t.source, .commonModes)
        CFMachPortInvalidate(t.port)
        tap = nil
    }

    // MARK: On the tap's thread

    /// Every key press on the Mac waits for the tap, so it has a thread of its own.
    private static let loop: CFRunLoop = {
        nonisolated(unsafe) var loop: CFRunLoop!
        let ready = DispatchSemaphore(value: 0)
        let t = Thread {
            loop = CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(), forMode: .common)     // keeps it going without a tap
            ready.signal()
            while true { CFRunLoopRun() }
        }
        t.name = "screenocd.keys"
        t.qualityOfService = .userInteractive
        t.start()
        ready.wait()
        return loop
    }()

    nonisolated private func takes(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Never switched on again from here: when the permission has gone, that freezes all input.
            DispatchQueue.main.async { MainActor.assumeIsolated { self.interrupted() } }
            return false
        }
        let now = shared.withLock { s in s.heard = true; return s }
        guard let press = Self.press(type, event) else { return false }
        let target: CGDirectDisplayID?
        if case .brightness = press {
            var id: CGDirectDisplayID = 0, n: UInt32 = 0
            guard let p = CGEvent(source: nil)?.location, CGGetDisplaysWithPoint(p, 1, &id, &n) == .success, n == 1 else { return false }
            target = now.map.brightness(under: id)
        } else {
            target = now.map.volume(for: now.output)
        }
        guard let target, !Self.crispHasKeys else { return false }
        // A held key repeats: with the main thread busy, only a few presses are kept.
        let room = shared.withLock { s in
            guard s.waiting < 4 else { return false }
            s.waiting += 1
            return true
        }
        if room {
            DispatchQueue.main.async {
                self.shared.withLock { $0.waiting = max($0.waiting - 1, 0) }
                MainActor.assumeIsolated { self.act(press, target) }
            }
        }
        return true
    }

    nonisolated private static func press(_ type: CGEventType, _ event: CGEvent) -> Press? {
        let fine = event.flags.contains([.maskAlternate, .maskShift])
        if type == .keyDown {
            switch event.getIntegerValueField(.keyboardEventKeycode) {
            case 144, 113: return .brightness(up: true, fine: fine)     // 113 and 107 are F15 and F14 on other makers' keyboards
            case 145, 107: return .brightness(up: false, fine: fine)
            default: return nil
            }
        }
        // Subtype 8 are the media keys; bit 8 is set when the key goes up.
        guard type.rawValue == 14, let e = NSEvent(cgEvent: event), e.subtype.rawValue == 8, e.data1 & 0x100 == 0 else { return nil }
        switch (e.data1 >> 16) & 0xFF {
        case 0: return .volume(up: true, fine: fine)
        case 1: return .volume(up: false, fine: fine)
        case 2: return .brightness(up: true, fine: fine)
        case 3: return .brightness(up: false, fine: fine)
        case 7: return .mute
        default: return nil
        }
    }

    /// Crisp has no setting that says so; it takes the keys whenever it is allowed to. Its tap in macOS's list shows it.
    nonisolated static var crispHasKeys: Bool {
        var n: UInt32 = 0
        guard CGGetEventTapList(0, nil, &n) == .success, n > 0 else { return false }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(n))
        guard CGGetEventTapList(n, &taps, &n) == .success else { return false }
        return taps.prefix(Int(n)).contains {
            $0.enabled && $0.options == .defaultTap && $0.eventsOfInterest & (1 << 14) != 0
                && NSRunningApplication(processIdentifier: $0.tappingProcess)?.bundleIdentifier == "com.crisp.app"
        }
    }

    // MARK: Sound output

    private var output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private let queue = DispatchQueue(label: "screenocd.output")
    private lazy var changed: AudioObjectPropertyListenerBlock = { [shared] _, _ in
        let o = Speaker.output()
        shared.withLock { $0.output = o }
    }

    private func listen(_ on: Bool) {
        let system = AudioObjectID(kAudioObjectSystemObject)
        if on {
            AudioObjectAddPropertyListenerBlock(system, &output, queue, changed)
            queue.async { [shared] in let o = Speaker.output(); shared.withLock { $0.output = o } }
        } else {
            AudioObjectRemovePropertyListenerBlock(system, &output, queue, changed)
        }
    }
}

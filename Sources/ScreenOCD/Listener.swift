import AppKit
import AVFoundation
import ScreenOCDCore

/// Plays the same soft noise on two loudspeakers in turn, until they sound equally loud.
@MainActor
final class Listener {
    struct Ear: Sendable { let screen: CGDirectDisplayID, name: String, device: AudioDeviceID, volume: Double, isMuted: Bool, set: @Sendable (Double) -> Void, mute: @Sendable () -> Void }

    private final class KeyView: NSView {
        var onKey: ((NSEvent) -> Bool)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with e: NSEvent) { if onKey?(e) != true { super.keyDown(with: e) } }
    }
    private final class Card: NSPanel { override var canBecomeKey: Bool { true } }

    private let ears: [Ear]
    private let done: (Bool) -> Void
    private var state: Loudness
    private var players: [(engine: AVAudioEngine, node: AVAudioPlayerNode)] = []
    private var sound: AVAudioPCMBuffer?
    private var turn = 0, timer: Timer?, finished = false
    private var resigned: NSObjectProtocol?
    private let window = Card(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true), view = KeyView(), card = HintCard()

    init?(_ ears: [Ear], done: @escaping (Bool) -> Void) {
        guard let s = Loudness(volumes: ears.map(\.volume)) else { return nil }
        self.ears = ears
        self.done = done
        state = s
    }

    /// False when a loudspeaker cannot be played on.
    func start() -> Bool {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!, noise = Loudness.noise(seconds: 0.7, rate: 48000)
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(noise.count)) else { return false }
        b.frameLength = b.frameCapacity
        for (i, x) in noise.enumerated() { b.floatChannelData![0][i] = x }
        sound = b
        for e in ears {
            guard let p = Self.player(on: e.device, format: format) else {
                players.forEach { $0.engine.stop() }
                return false
            }
            players.append(p)
        }
        for (e, v) in zip(ears, state.volumes) where v != e.volume || e.isMuted { e.set(v) }
        view.addSubview(card)
        view.onKey = { [weak self] in self?.key($0) ?? false }
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .screenSaver
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = view
        show()
        // Whoever goes elsewhere is done with it.
        resigned = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.finish(keep: false) } }
        let t = Timer(timeInterval: 0.95, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.play() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        play()
        return true
    }

    static func player(on device: AudioDeviceID, format: AVAudioFormat) -> (engine: AVAudioEngine, node: AVAudioPlayerNode)? {
        let engine = AVAudioEngine(), node = AVAudioPlayerNode()
        var id = device
        guard let unit = engine.outputNode.audioUnit,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else { return nil }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        guard (try? engine.start()) != nil else { return nil }
        node.play()
        return (engine, node)
    }

    private func play() {
        guard let sound else { return }
        if turn > 0, !window.isKeyWindow { return finish(keep: false) }      // no key would reach it
        let i = turn % 2 == 0 ? 0 : state.target
        turn += 1
        players[i].node.scheduleBuffer(sound, at: nil, options: .interrupts)
        describe(playing: i)
    }

    private func describe(playing i: Int) {
        let t = state.target
        card.hint = Hint(tr("sound.until", ears[t].name), [(i == 0 ? "● " : "○ ") + ears[0].name + "      " + (i == t ? "● " : "○ ") + ears[t].name + " · \(Int((state.volumes[t] * 100).rounded()))%"],
                         keys: [("↑ ↓", tr("key.loud")), ("⇧", tr("key.fast")), ("↩", tr("key.keep")), ("esc", tr("key.back"))], step: t, of: state.steps)
        guard let f = NSScreen.screens.first(where: { Displays.number($0) == ears[t].screen })?.frame ?? NSScreen.main?.frame else { return }
        let z = card.frame.size
        window.setFrame(NSRect(x: f.midX - z.width / 2, y: f.midY - z.height / 2, width: z.width, height: z.height), display: true)
    }

    private func show() {
        describe(playing: 0)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
    }

    private func key(_ e: NSEvent) -> Bool {
        guard !finished else { return true }
        let step = e.modifierFlags.contains(.shift) ? 0.05 : 0.01
        switch e.keyCode {
        case 126: change(step)
        case 125: change(-step)
        case 36, 76: state.next() ? show() : finish(keep: true)
        case 53: finish(keep: false)
        default: return false
        }
        return true
    }

    private func change(_ d: Double) {
        state.change(by: d)
        ears[state.target].set(state.volumes[state.target])
        describe(playing: turn % 2 == 1 ? 0 : state.target)
    }

    func finish(keep: Bool) {
        guard !finished else { return }
        finished = true
        resigned.map(NotificationCenter.default.removeObserver)
        timer?.invalidate()
        players.forEach { $0.node.stop(); $0.engine.stop() }
        window.orderOut(nil)
        if !keep {
            for (e, v) in zip(ears, state.before) {
                e.set(v)
                if e.isMuted { e.mute() }
            }
        }
        done(keep)
    }
}

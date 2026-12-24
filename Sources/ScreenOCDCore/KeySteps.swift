import Foundation

/// Where the brightness and volume keys go, and how far each press moves. The steps and the matching of the sound
/// output follow Crisp (MIT).
public enum KeySteps {
    /// The next of macOS's sixteen steps, or of the quarter steps between them, from 0 to 1. `top` is how many whole
    /// values the display knows: a step it would round back to where it is gets skipped, or the key would seem stuck.
    public static func next(from v: Double, up: Bool, fine: Bool = false, top: Double = 1) -> Double {
        let n = fine ? 64.0 : 16, slack = 0.02      // a value read back is never quite on the step
        var k = up ? (v * n + slack).rounded(.down) + 1 : (v * n - slack).rounded(.up) - 1
        while k > 0, k < n {
            if top <= 1 || (k / n * top).rounded() != (v * top).rounded() { return k / n }
            k += up ? 1 : -1
        }
        return up ? 1 : 0
    }
}

/// Where macOS sends the sound.
public struct SoundOutput: Equatable, Sendable {
    public let name: String
    /// DisplayPort or HDMI.
    public let isDisplay: Bool
    /// macOS can set the volume itself.
    public let hasVolume: Bool

    public init(name: String, isDisplay: Bool, hasVolume: Bool) {
        self.name = name
        self.isDisplay = isDisplay
        self.hasVolume = hasVolume
    }
}

/// The connected displays as the keys see them. Nil always means: leave the key to macOS.
public struct KeyMap: Equatable, Sendable {
    public struct Unit: Equatable, Sendable {
        public let id: UInt32
        public let name: String
        public let isBuiltin: Bool
        public let hasBrightness: Bool
        /// A volume of its own, which macOS cannot set.
        public let hasVolume: Bool

        public init(id: UInt32, name: String, isBuiltin: Bool, hasBrightness: Bool, hasVolume: Bool) {
            self.id = id
            self.name = name
            self.isBuiltin = isBuiltin
            self.hasBrightness = hasBrightness
            self.hasVolume = hasVolume
        }
    }

    public var units: [Unit]
    public init(_ units: [Unit] = []) { self.units = units }

    public func brightness(under id: UInt32) -> UInt32? {
        units.first { $0.id == id && !$0.isBuiltin && $0.hasBrightness }?.id
    }

    /// The monitor that plays the sound. Two of the same name cannot be told apart.
    public func volume(for output: SoundOutput?) -> UInt32? {
        guard let output, output.isDisplay, !output.hasVolume else { return nil }
        let monitors = units.filter { !$0.isBuiltin }
        var mine = monitors.filter { Self.plain($0.name) == Self.plain(output.name) }
        if mine.isEmpty, monitors.count == 1 { mine = monitors }
        return mine.count == 1 && mine[0].hasVolume ? mine[0].id : nil
    }

    /// macOS numbers displays of the same model: "Model (2)".
    static func plain(_ name: String) -> String { name.replacingOccurrences(of: #" \(\d+\)$"#, with: "", options: .regularExpression) }
}

import AppKit
import IOKit
import ScreenOCDCore

// Private macOS calls, the ones MonitorControl, m1ddc and Crisp (all MIT) use. Apple displays answer to
// DisplayServices, other monitors to DDC/CI over I2C.
@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ a: CFAllocator?, _ s: io_service_t) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ s: CFTypeRef, _ chip: UInt32, _ offset: UInt32, _ data: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn
@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ s: CFTypeRef, _ chip: UInt32, _ offset: UInt32, _ data: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

private enum Apple {
    static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    static func symbol<T>(_ name: String, _ type: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: type) } }
    static let can = symbol("DisplayServicesCanChangeBrightness", (@convention(c) (CGDirectDisplayID) -> Bool).self)
    static let get = symbol("DisplayServicesGetBrightness", (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
    static let set = symbol("DisplayServicesSetBrightness", (@convention(c) (CGDirectDisplayID, Float) -> Int32).self)
}

/// Where in the machine a display is plugged in, as a path in the registry.
private enum Socket {
    private static let info = dlsym(dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY), "CoreDisplay_DisplayCreateInfoDictionary")
        .map { unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?).self) }
    static func of(_ id: CGDirectDisplayID) -> String? { (info?(id)?.takeRetainedValue() as? [String: Any])?["IODisplayLocation"] as? String }
    /// The part of the path that a display and its channel have in common.
    static func number(_ path: String?) -> String? { path?.range(of: "dispext[0-9]*", options: .regularExpression).map { String(path![$0]) } }
    static func at(_ e: io_registry_entry_t) -> String? { IORegistryEntryCopyPath(e, kIOServicePlane)?.takeRetainedValue() as String? }
}

/// One display's brightness, colour strength and volume. Talking to a monitor takes up to a tenth of a second: not on the main thread.
final class Panel: @unchecked Sendable {
    /// Everything said to any display goes through here, in order.
    static let queue = DispatchQueue(label: "screenocd.panels", qos: .userInitiated)

    private let id: CGDirectDisplayID
    let uuid: String
    private let channel: CFTypeRef?
    /// Adjusts itself to the light in the room, unless that is switched off in System Settings.
    var isApple: Bool { channel == nil && level != nil }
    /// Largest value the display takes, and the smallest step worth making.
    private(set) var top = 1.0
    private(set) var step = 0.01
    private(set) var level: Level?
    /// Of a monitor's own loudspeakers or headphone socket, 0 to 1. Nil when it has none, and for Apple displays.
    private(set) var volume: Double?
    private(set) var loudest = 100.0

    private static let brightness: UInt8 = 0x10, sound: UInt8 = 0x62, colours: [UInt8] = [0x16, 0x18, 0x1A]

    private init(id: CGDirectDisplayID, channel: CFTypeRef?) {
        self.id = id
        uuid = Displays.uuid(id)
        self.channel = channel
        if channel == nil {
            var v: Float = 0
            if Apple.can?(id) == true, Apple.get?(id, &v) == 0 { level = Level(brightness: Double(v)) }
        } else if let b = read(Self.brightness) {
            top = Double(b.max)
            step = max(1, (top / 100).rounded())
            let rgb = Self.colours.compactMap { read($0) }.map { Double($0.now) }
            level = Level(brightness: Double(b.now), rgb: rgb.count == 3 && rgb.contains { $0 > 0 } ? rgb : nil)
        }
    }

    static func open(_ ids: [CGDirectDisplayID], volume: Bool = false) -> [Panel] {
        let monitors = ids.filter { Apple.can?($0) != true }
        let channels = monitors.isEmpty ? [:] : pair(monitors)
        return ids.map {
            let p = Panel(id: $0, channel: channels[$0])
            if volume, let v = p.read(sound), p.obeys(v) { p.hear(v) }
            return p
        }
    }

    /// Monitors without loudspeakers often report a volume and ignore every change. One step and back tells; asked once
    /// for a monitor that does obey, at every start for one that does not.
    private func obeys(_ v: (now: Int, max: Int)) -> Bool {
        let key = "volume.obeys.\(uuid)"
        if UserDefaults.standard.bool(forKey: key) { return true }
        let other = v.now > 0 ? v.now - 1 : 1
        guard write(Self.sound, Double(other)) else { return false }
        usleep(100_000)
        let took = read(Self.sound)?.now == other
        _ = write(Self.sound, Double(v.now))
        if took { UserDefaults.standard.set(true, forKey: key) }
        return took
    }

    /// It has a volume, seen before, but does not say so now.
    var hidesVolume: Bool { channel != nil && volume == nil && UserDefaults.standard.bool(forKey: "volume.obeys.\(uuid)") }

    private func hear(_ v: (now: Int, max: Int)) {
        loudest = Double(v.max)
        volume = Double(v.now) / loudest
    }

    @discardableResult
    func set(volume v: Double) -> Bool {
        guard volume != nil, Displays.uuid(id) == uuid, write(Self.sound, (v * loudest).rounded()) else { return false }
        volume = v
        return true
    }

    /// Brightness and volume as they are now; what does not answer stays as it was.
    func reread() {
        guard let old = level, Displays.uuid(id) == uuid else { return }
        var v: Float = 0
        if channel == nil {
            if Apple.get?(id, &v) == 0 { level?.brightness = Double(v) }
        } else if let b = read(Self.brightness) {
            level = Level(brightness: Double(b.now), rgb: old.rgb)
        }
        if volume != nil, let v = read(Self.sound) { hear(v) }
    }

    /// False when the display did not take it. After a reconnect the same number can mean another display.
    @discardableResult
    func set(_ new: Level) -> Bool {
        guard let old = level, Displays.uuid(id) == uuid else { return false }
        var ok = true
        if channel == nil {
            ok = Apple.set?(id, Float(new.brightness)) == 0
        } else {
            if new.brightness != old.brightness { ok = write(Self.brightness, new.brightness) }
            if let a = new.rgb, let b = old.rgb { for i in 0..<3 where a[i] != b[i] { ok = write(Self.colours[i], a[i]) && ok } }
        }
        // Only what the display took counts; after a failure it is asked again.
        if ok { level = new } else { reread() }
        return ok
    }

    // MARK: DDC/CI

    private func send(_ bytes: [UInt8]) -> Bool {
        guard let channel else { return false }
        var b = bytes + [bytes.reduce(0x6E ^ 0x51, ^)]
        // Twice, as the other tools do: some monitors act on the second message only.
        for _ in 0..<2 {
            usleep(10_000)
            guard IOAVServiceWriteI2C(channel, 0x37, 0x51, &b, UInt32(b.count)) == kIOReturnSuccess else { return false }
        }
        return true
    }

    private func write(_ code: UInt8, _ value: Double) -> Bool {
        let v = UInt16(min(max(value, 0), 65535))
        return send([0x84, 0x03, code, UInt8(v >> 8), UInt8(v & 0xFF)])
    }

    /// Two equal answers in a row: single ones are sometimes garbage.
    private func read(_ code: UInt8) -> (now: Int, max: Int)? {
        var last: (now: Int, max: Int)?
        for _ in 0..<5 {
            guard let r = readOnce(code) else { continue }
            if let l = last, l == r { return r }
            last = r
        }
        return nil
    }

    private func readOnce(_ code: UInt8) -> (now: Int, max: Int)? {
        guard let channel, send([0x82, 0x01, code]) else { return nil }
        usleep(50_000)
        var r = [UInt8](repeating: 0, count: 11)
        guard IOAVServiceReadI2C(channel, 0x37, 0x51, &r, 11) == kIOReturnSuccess,
              r[0] == 0x6E, r[2] == 0x02, r[3] == 0, r[4] == code, r[0..<10].reduce(0x50, ^) == r[10] else { return nil }
        let top = Int(r[6]) << 8 | Int(r[7]), now = Int(r[8]) << 8 | Int(r[9])
        return top > 0 && now <= top ? (now, top) : nil
    }

    /// Finds each monitor's channel by where it is plugged in, else by maker, model and serial number. A channel that cannot be told apart is
    /// left alone: setting the wrong monitor is worse than setting none.
    private static func pair(_ ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: CFTypeRef] {
        struct Who: Equatable { var vendor, model, serial: UInt32 }
        func number(_ v: Any?) -> UInt32 { (v as? NSNumber).map { UInt32(truncatingIfNeeded: $0.int64Value) } ?? 0 }
        func property(_ e: io_registry_entry_t, _ key: String) -> Any? { IORegistryEntryCreateCFProperty(e, key as CFString, nil, 0)?.takeRetainedValue() }
        var it: io_iterator_t = 0
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(it) }
        var last: (who: Who, socket: String?)?, all: [String: (who: Who, socket: String?)] = [:], listed: [(before: (who: Who, socket: String?)?, number: String?, channel: CFTypeRef)] = []
        while case let e = IOIteratorNext(it), e != 0 {
            defer { IOObjectRelease(e) }
            if let a = (property(e, "DisplayAttributes") as? [String: Any])?["ProductAttributes"] as? [String: Any] {
                let w = Who(vendor: number(a["LegacyManufacturerID"]), model: number(a["ProductID"]), serial: number(a["SerialNumber"]))
                last = (w, Socket.at(e))
                if let n = Socket.number(last?.socket) { all[n] = last }
            }
            if IOObjectConformsTo(e, "DCPAVServiceProxy") != 0, (property(e, "Location") as? String ?? "External") == "External",
               let c = IOAVServiceCreateWithService(nil, e)?.takeRetainedValue() {
                listed.append((last, Socket.number(Socket.at(e)), c))
                last = nil      // the next channel belongs to another display, even if that one does not say who it is
            }
        }
        // By the number in both paths; where there is none, a display is listed right before its channel.
        typealias Channel = (who: Who?, socket: String?, channel: CFTypeRef)
        let found = listed.map { l -> Channel in
            // Not one that has a number of its own: that is another display.
            let d = l.number.flatMap { all[$0] } ?? (l.number == nil || Socket.number(l.before?.socket) == nil ? l.before : nil)
            return (d?.who, d?.socket, l.channel)
        }
        var out: [CGDirectDisplayID: CFTypeRef] = [:]
        let whos = ids.map { Who(vendor: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0), serial: CGDisplaySerialNumber($0)) }
        for (id, who) in zip(ids, whos) {
            func alike(_ w: Who?) -> Bool { w?.vendor == who.vendor && w?.model == who.model }
            let same = found.filter { $0.who == who }, here = Socket.of(id).map { s in found.filter { $0.socket == s && alike($0.who) } } ?? []
            if here.count == 1 {
                out[id] = here[0].channel
            } else if same.count == 1, whos.filter({ $0 == who }).count == 1 {
                out[id] = same[0].channel
            } else if whos.filter(alike).count == 1, found.filter({ alike($0.who) }).count == 1 {
                out[id] = found.first { alike($0.who) }?.channel
            }
        }
        return out
    }
}

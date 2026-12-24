import AudioToolbox
import CoreAudio
import ScreenOCDCore

/// A loudspeaker whose volume macOS sets itself. Monitors on DisplayPort or HDMI have none, theirs goes over DDC/CI (`Panel`).
struct Speaker {
    let id: AudioDeviceID
    let name: String
    let isBuiltin: Bool
    /// macOS can set its volume.
    let hasVolume: Bool

    static func all() -> [Speaker] {
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var out = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain), streams: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &out, 0, nil, &streams) == noErr, streams > 0, let name = name(id) else { return nil }
            return Speaker(id: id, name: name, isBuiltin: number(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn, hasVolume: canSet(id))
        }
    }

    /// Where macOS sends the sound now.
    static func output() -> SoundOutput? {
        guard let id = number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice), id != 0, let name = name(id) else { return nil }
        let kind = number(id, kAudioDevicePropertyTransportType)
        return SoundOutput(name: name, isDisplay: kind == kAudioDeviceTransportTypeDisplayPort || kind == kAudioDeviceTransportTypeHDMI, hasVolume: canSet(id))
    }

    private static func canSet(_ id: AudioDeviceID) -> Bool {
        var v = main, can: DarwinBoolean = false
        return AudioObjectHasProperty(id, &v) && AudioObjectIsPropertySettable(id, &v, &can) == noErr && can.boolValue
    }

    private static func number(_ id: AudioObjectID, _ what: AudioObjectPropertySelector) -> UInt32? {
        var a = address(what), v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    /// 0 to 1.
    var volume: Double? {
        var a = Self.main, v: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? Double(v) : nil
    }

    func set(_ volume: Double) {
        var a = Self.main, v = Float32(min(max(volume, 0), 1))
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        // Turning the volume up ends mute, as the keys do.
        if v > 0 { mute(false) }
    }

    var isMuted: Bool {
        var a = Self.silence, v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr && v != 0
    }

    func mute(_ on: Bool = true) {
        var a = Self.silence, v: UInt32 = on ? 1 : 0
        if AudioObjectHasProperty(id, &a) { AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) }
    }

    private static let silence = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static let main = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private static func name(_ id: AudioDeviceID) -> String? {
        var a = address(kAudioObjectPropertyName), v: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr else { return nil }
        return v?.takeRetainedValue() as String?
    }
}

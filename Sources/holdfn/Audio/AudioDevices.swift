import CoreAudio
import Foundation

/// Enumerate and resolve microphone input devices.
///
/// AVAudioEngine follows the system default input unless told otherwise, which
/// is wrong for anyone with a headset, an interface, or a virtual device they
/// do not want holdfn listening through.
enum AudioDevices {
    struct Device: Equatable {
        let id: AudioDeviceID
        let uid: String
        let name: String
    }

    /// Every device with at least one input channel, in system order —
    /// except the ones no person ever meant to pick.
    static func inputs() -> [Device] {
        allDeviceIDs().compactMap { id in
            guard inputChannelCount(id) > 0 else { return nil }
            guard let name = stringProperty(id, kAudioObjectPropertyName),
                let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
                !isPlumbing(uid: uid, name: name)
            else { return nil }
            return Device(id: id, uid: uid, name: name)
        }
    }

    /// Aggregates macOS and holdfn/meetfacts build for themselves.
    ///
    /// `CADefaultDeviceAggregate-38903-4` is CoreAudio's own wrapper around
    /// the default device; `quill-tap` and `meetfacts-tap` are the aggregates
    /// the system-audio tap runs on. Both appear as real input devices and
    /// neither is a microphone — choosing one records silence.
    ///
    /// Matched on the name as well as the uid because a private aggregate gets
    /// a fresh UUID for a uid every time.
    static func isPlumbing(uid: String, name: String) -> Bool {
        let haystack = uid + " " + name
        return ["CADefaultDeviceAggregate", "quill-tap", "parrot-tap", "meetfacts-tap", "holdfn-tap"]
            .contains { haystack.localizedCaseInsensitiveContains($0) }
    }

    /// The system default input's id, without resolving it to a Device.
    ///
    /// `defaultInput()` maps through `inputs()` and returns nil for anything
    /// not in that list — fine for display, wrong for remembering a device we
    /// have to put back.
    static func defaultInputID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
            id != AudioDeviceID(kAudioObjectUnknown)
        else { return nil }
        return id
    }

    /// What to put back after a take, given the system default at the time and
    /// the device we are about to open. Nil when there is nothing to undo.
    static func defaultToRestore(
        current: AudioDeviceID?, opening: AudioDeviceID
    ) -> AudioDeviceID? {
        guard let current, current != opening else { return nil }
        return current
    }

    static func defaultInput() -> Device? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr
        else { return nil }
        return inputs().first { $0.id == id }
    }

    /// Bluetooth and headphone jacks that macOS promotes to default *input*
    /// when you plug them in for listening. Dictation through those is silence
    /// or an `installTap` abort; the built-in mic is the dictation device.
    static func isHeadset(name: String, transport: UInt32) -> Bool {
        if transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
        {
            return true
        }
        let n = name.lowercased()
        return n.contains("airpods") || n.contains("headphone") || n.contains("headset")
            || n.contains("earphone") || n.contains("earbuds") || n.contains("find my")
    }

    static func isHeadset(_ device: Device) -> Bool {
        isHeadset(name: device.name, transport: transportType(device.id))
    }

    static func builtInInput() -> Device? {
        inputs().first { transportType($0.id) == kAudioDeviceTransportTypeBuiltIn }
    }

    /// Device to open, or nil to follow the system default.
    /// An explicit pick always wins. Otherwise a headset default falls back
    /// to the built-in mic so plugging earphones does not steal dictation.
    static func captureDevice(preferredUID: String?) -> Device? {
        if let uid = preferredUID, let found = find(uid) { return found }
        guard let system = defaultInput(), isHeadset(system) else { return nil }
        guard let builtIn = builtInInput(), builtIn.uid != system.uid else { return nil }
        return builtIn
    }

    static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else {
            return kAudioDeviceTransportTypeUnknown
        }
        return value
    }

    /// Point HAL's default input at `id` so AVAudioEngine's auto-aggregate
    /// binds to that device. `setDeviceID` on an already-materialized
    /// `inputNode` does not retarget a process that started with a headset.
    @discardableResult
    static func setDefaultInput(_ id: AudioDeviceID) -> OSStatus {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var deviceID = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, size, &deviceID)
    }

    /// Resolve a user-supplied string to a device.
    ///
    /// Matched in order of how specific the match is — an exact UID beats an
    /// exact name beats a prefix — so `--input-device "MacBook"` works without
    /// letting a vague substring silently outrank an exact match.
    static func find(_ query: String, in devices: [Device] = inputs()) -> Device? {
        let q = query.lowercased()
        return devices.first { $0.uid.lowercased() == q }
            ?? devices.first { $0.name.lowercased() == q }
            ?? devices.first { $0.name.lowercased().hasPrefix(q) }
            ?? devices.first { $0.name.lowercased().contains(q) }
    }

    // MARK: - CoreAudio plumbing

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard
            AudioObjectGetPropertyDataSize(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
            size > 0
        else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids
    }

    private static func inputChannelCount(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(
            raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func stringProperty(
        _ id: AudioDeviceID, _ selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        // Unmanaged, not CFString: CoreAudio hands back a +1 reference, and
        // pointing at an ARC-managed CFString variable is undefined.
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
            let cf = value?.takeRetainedValue()
        else { return nil }
        return cf as String
    }
}

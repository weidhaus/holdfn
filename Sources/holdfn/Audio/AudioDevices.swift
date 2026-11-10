import CoreAudio
import Foundation
import IOKit

/// Enumerate and resolve microphone input devices.
///
/// The system default input is wrong for anyone with a headset, an interface,
/// or a virtual device they do not want holdfn listening through — so holdfn
/// decides which device to open itself, and opens it directly.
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

    /// Put a borrowed default back only while it is still the one holdfn set.
    /// Anything else means the user or another app chose since, and undoing
    /// that is not holdfn's call.
    static func shouldRestoreDefault(current: AudioDeviceID?, weSet: AudioDeviceID?) -> Bool {
        guard let weSet else { return false }
        return current == weSet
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
    /// or a call-quality profile; the built-in mic is the dictation device.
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

    /// The built-in output's data source with headphones in the jack
    /// (`kIOAudioOutputPortSubTypeHeadphones`).
    static let headphonesSource: UInt32 = 0x6864_706E  // 'hdpn'

    /// Whether the system output goes into someone's ears rather than the
    /// room: the headphone jack, or a headset by the rules for inputs —
    /// Bluetooth, or a name that says so ("External Headphones" is the
    /// built-in output with something plugged in). Pure, so `selftest` can
    /// drive it.
    /// ponytail: a Bluetooth speaker counts as headphones, and a USB headset
    /// whose name does not say so as a speaker. The Bluetooth device class
    /// if either is ever seen.
    static func isHeadphones(name: String, transport: UInt32, dataSource: UInt32?) -> Bool {
        dataSource == headphonesSource || isHeadset(name: name, transport: transport)
    }

    /// The system output — where `NSSound` plays — is headphones.
    static func outputIsHeadphones() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
            id != AudioDeviceID(kAudioObjectUnknown), let name = stringProperty(id, kAudioObjectPropertyName)
        else { return false }
        address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)
        var source: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        let known = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &source) == noErr
        return isHeadphones(name: name, transport: transportType(id), dataSource: known ? source : nil)
    }

    static func isBluetooth(_ transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeBluetooth
            || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Background Music and its kind: an input that carries whatever another
    /// app plays into it, which for dictation is silence.
    static func isVirtual(_ transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeVirtual
    }

    /// What a take opens, and on what grounds.
    struct Choice: Equatable {
        enum Mode: Equatable {
            /// The device the user pinned.
            case pinned
            /// The built-in mic, standing in for one take for a pinned device
            /// that last delivered nothing.
            case fallback
            /// The system default — or the built-in mic in its place when the
            /// default is a headset or virtual. Re-resolved when the default
            /// changes.
            case followingDefault
        }
        let device: Device
        let mode: Mode
    }

    /// The device a take opens. Everything it depends on comes in as an
    /// argument, so `selftest` can drive it without hardware.
    ///
    /// An explicit pick always wins, unless it is the one being `avoiding`-ed
    /// for a take. Otherwise a headset or virtual default gives way to the
    /// built-in mic, so plugging earphones does not steal dictation. Neither
    /// substitution happens with the lid closed: a MacBook cuts its built-in
    /// microphone in hardware then, so it would only trade one silent take for
    /// another.
    static func choose(
        pinnedUID: String?, avoiding: String?, devices: [Device], defaultID: AudioDeviceID?,
        lidClosed: Bool, transport: (AudioDeviceID) -> UInt32
    ) -> Choice? {
        let builtIn = devices.first { transport($0.id) == kAudioDeviceTransportTypeBuiltIn }
        if let uid = pinnedUID, let pinned = find(uid, in: devices) {
            if avoiding == pinned.uid, !lidClosed, let builtIn, builtIn.uid != pinned.uid {
                return Choice(device: builtIn, mode: .fallback)
            }
            return Choice(device: pinned, mode: .pinned)
        }
        let system = devices.first { $0.id == defaultID }
        if let system, !isVirtual(transport(system.id)),
            !isHeadset(name: system.name, transport: transport(system.id))
        {
            return Choice(device: system, mode: .followingDefault)
        }
        if let builtIn, !lidClosed { return Choice(device: builtIn, mode: .followingDefault) }
        if let system, !isVirtual(transport(system.id)) {
            return Choice(device: system, mode: .followingDefault)
        }
        return devices.first { !isVirtual(transport($0.id)) }
            .map { Choice(device: $0, mode: .followingDefault) }
    }

    /// `choose` against the hardware as it is right now.
    static func captureChoice(preferredUID: String?, avoiding: String? = nil) -> Choice? {
        choose(
            pinnedUID: preferredUID, avoiding: avoiding, devices: inputs(),
            defaultID: defaultInputID(), lidClosed: isLidClosed(), transport: transportType)
    }

    /// The lid, from the power-management root. Absent on a Mac without one,
    /// which reads as open.
    static func isLidClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let value = IORegistryEntryCreateCFProperty(
            root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return (value as? Bool) ?? false
    }

    /// Any device by id, including the ones `inputs()` hides — what the input
    /// unit reports it is bound to is worth naming even when it is plumbing.
    static func device(_ id: AudioDeviceID) -> Device? {
        guard let name = stringProperty(id, kAudioObjectPropertyName),
            let uid = stringProperty(id, kAudioDevicePropertyDeviceUID)
        else { return nil }
        return Device(id: id, uid: uid, name: name)
    }

    static func isAlive(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else {
            return false
        }
        return value != 0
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

    /// Change the system default input. Only ever for a Bluetooth headset
    /// the user pinned (see `AudioCapture.borrowDefaultIfBluetooth`): every
    /// other app that follows the default — a meeting in progress included —
    /// moves with it.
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

/// The default input a Bluetooth borrow gives back (`AudioCapture`), on
/// disk while the borrow lasts: written as it begins, removed as it ends.
/// A crash in between left the system input on the headset's call profile
/// for good; the next launch puts it back (`restoreAfterCrash`). By uid,
/// because a device's id need not outlive coreaudiod.
struct BorrowedInput: Codable, Equatable {
    /// The default input before the borrow.
    var restore: String
    /// The headset HoldFn made the default.
    var set: String

    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/holdfn/borrowed-input.json")
    }

    func write(to url: URL = Self.url) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static func clear(at url: URL = url) {
        try? FileManager.default.removeItem(at: url)
    }

    /// What `restoreAfterCrash` asks of the hardware, so `selftest` can
    /// stand in for it.
    struct Devices {
        var defaultUID: () -> String?
        /// Make the input with this uid the default: false when it is not here.
        var setDefault: (String) -> Bool

        static var system: Devices {
            Devices(
                defaultUID: { AudioDevices.defaultInputID().flatMap(AudioDevices.device)?.uid },
                setDefault: { uid in
                    AudioDevices.inputs().first { $0.uid == uid }.map { AudioDevices.setDefaultInput($0.id) == noErr } ?? false
                })
        }
    }

    /// At launch, before the mic opens: a borrow the last run did not give
    /// back is given back now, to the input recorded as it began — only
    /// while the default is still the headset it set, as an ordinary end
    /// does (`AudioDevices.shouldRestoreDefault`). The record goes either
    /// way, before the hardware is asked anything: a crash in there must not
    /// come back at every launch. What it did, for the log, or nil when
    /// there was none.
    @discardableResult
    static func restoreAfterCrash(at url: URL = url, devices: Devices = .system) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try? Data(contentsOf: url)
        clear(at: url)
        guard let data, let borrow = try? JSONDecoder().decode(Self.self, from: data) else {
            return "a borrowed input's record did not read — the default input is left as it is"
        }
        guard devices.defaultUID() == borrow.set else {
            return "the default input changed since the last run borrowed it — left as it is"
        }
        guard devices.setDefault(borrow.restore) else {
            return "the default input from before the last run's borrow (\(borrow.restore)) is not here — left on \(borrow.set)"
        }
        return "the last run ended with the default input borrowed — put back on \(borrow.restore)"
    }
}

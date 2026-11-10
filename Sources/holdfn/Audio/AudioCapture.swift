import AVFoundation
import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// How loud a take actually was, as a verdict rather than a number.
///
/// A microphone that hears *something* is not the same as one you can dictate
/// through, and the only failure the check used to report was an exact zero —
/// so a device picking up 0.011 while someone talked into it passed.
enum MicLevel {
    case silent
    /// Audible, but below what speech at a normal distance produces. Usually
    /// the input volume slider rather than the microphone.
    case tooQuiet
    case fine

    /// Thresholds are heuristics, not physics: RMS around 0.01 is the noise
    /// floor of a working-but-idle input, and speech into a mic a foot away
    /// lands well above 0.05. Between the two is the band worth warning about.
    static func of(peak: Float) -> MicLevel {
        if peak < 0.01 { return .silent }
        if peak < 0.05 { return .tooQuiet }
        return .fine
    }
}

private let stampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)

/// One stderr line with the time on it. The agent's log has no other clock,
/// and without one a silent take cannot be lined up with anything.
func logStamped(_ line: String) {
    FileHandle.standardError.write(Data("\(Date.now.formatted(stampStyle)) \(line)\n".utf8))
}

/// Captures microphone audio while recording is active and returns a 16 kHz
/// mono Float32 buffer when stopped.
///
/// Through Core Audio's input-only HAL unit (`kAudioUnitSubType_HALOutput`,
/// Apple TN2091), bound straight to the chosen device. AVAudioEngine, which
/// this replaced, could only be pointed at a device reliably by rewriting the
/// system default input (b4fa264, 45e4444) — a setting meeting apps follow
/// mid-call, and whose every change stops every other AVAudioEngine client on
/// the Mac. The default is now left alone, with one exception: see
/// `adjustBorrow(for:)`.
///
/// Threads: the public API and the unit's lifecycle are main-thread only. The
/// HAL calls `inputProc` on its I/O thread, which hands each buffer to
/// `processing`; the sample buffer is only ever touched under `lock`.
final class AudioCapture: @unchecked Sendable {
    enum CaptureError: LocalizedError, CustomStringConvertible {
        case noInputDevice
        case halFailed(String, OSStatus)
        case invalidInputFormat(sampleRate: Double, channels: UInt32)
        case converterCreationFailed

        var description: String {
            switch self {
            case .noInputDevice: return "no input device"
            case .halFailed(let step, let status): return "\(step) failed (OSStatus \(status))"
            case .invalidInputFormat(let rate, let channels):
                return String(format: "input format unusable (%.0f Hz, %d ch)", rate, Int(channels))
            case .converterCreationFailed: return "no converter to 16 kHz"
            }
        }

        var errorDescription: String? { description }
    }

    static let targetSampleRate: Double = 16_000

    /// A device reporting 0 Hz or no channels cannot be read — what one in the
    /// middle of reconfiguring, or just woken, can say for a moment.
    static func isUsableInput(sampleRate: Double, channelCount: AVAudioChannelCount) -> Bool {
        sampleRate > 0 && channelCount > 0
    }

    /// Hardware changes arrive in bursts — a Bluetooth reconnect publishes
    /// several within milliseconds — so a rebuild waits this long after the last.
    static let debounce: TimeInterval = 0.3
    /// How long the HAL is not trusted after waking (Chromium's
    /// kStartDelayInSecsForPowerEvents).
    static let wakeGrace: TimeInterval = 5
    /// More rebuilds than this inside `rebuildWindow` is a device flapping, not
    /// one that changed: stop chasing it for the take and say so.
    static let rebuildLimit = 3
    static let rebuildWindow: TimeInterval = 60

    // MARK: - State

    private var unit: AudioUnit?
    /// The I/O callback's refcon. Lives exactly as long as `unit`.
    private var context: InputContext?
    private var listeners: [Listener] = []
    fileprivate let processing = DispatchQueue(label: "com.holdfn.capture.processing")
    private let listenerQueue = DispatchQueue(label: "com.holdfn.capture.hal")

    private let lock = NSLock()
    /// All guarded by `lock`: the processing queue writes them, main reads.
    private var samples: [Float] = []
    private var tally = TakeSignal()
    private var leadingZeroFrames = 0
    private var dropped = 0
    private var recording = false
    private var monitoring = false
    private var latestLevel: Float = 0

    /// Main-thread only, from here down.
    private var monitorOpenedMic = false
    private var idleShutdown: DispatchWorkItem?
    private var pendingChange: DispatchWorkItem?
    private var pendingReasons: [String] = []
    private var rebuildTimes: [TimeInterval] = []
    private var wokeAt: TimeInterval?
    private var wakeObserver: NSObjectProtocol?
    private var openMode: AudioDevices.Choice.Mode = .followingDefault
    /// The pinned uid the next take skips, because it last delivered nothing.
    private var skipPinnedUID: String?
    /// The default input holdfn borrowed for a Bluetooth headset: what to put
    /// back, and what holdfn set — the latter is how a change made since by
    /// anyone else is recognised and left alone — and when, on the uptime
    /// clock (`headsetSettling`).
    private var borrowed: (restore: AudioDeviceID?, set: AudioDeviceID, at: TimeInterval)?
    /// So the "not connected" warning is logged once per disappearance.
    private var warnedMissingUID: String?
    /// Same: one line when macOS promotes a headset to default input.
    private var warnedHeadsetUID: String?

    /// Set to log buffer counts and every close.
    var debug = false

    /// How long to keep the mic open after a take. Keeping it warm removes the
    /// spin-up that otherwise clips the start of every take. Zero closes it
    /// immediately, which is the most private setting and the least snappy.
    var idleSeconds: TimeInterval = 30

    /// Hold the mic open for the whole session. Fastest, but the macOS
    /// recording indicator stays lit the entire time holdfn runs — an
    /// always-hot mic is a real thing to opt into, never a default.
    var alwaysOn = false

    /// Preferred input device, by uid, or nil to follow the system default.
    ///
    /// Held as a uid and resolved at each open rather than once at launch: a
    /// Bluetooth headset that is off at login, or a USB mic unplugged
    /// mid-session, must not stop holdfn working — and must be picked up again
    /// when it comes back, without restarting the daemon.
    var preferredDeviceUID: String?

    /// The device the input unit reports it is bound to — read back from the
    /// unit, not assumed. Kept after the mic closes, so a take can still be
    /// reported against the device it ran on.
    private(set) var activeDevice: AudioDevices.Device?

    /// What went wrong with this take that the samples alone will not show —
    /// a rebuild that failed or was refused. Reset by `start()`.
    private(set) var takeProblem: String?

    /// Called for every audio buffer with the buffer's RMS level (0…~1).
    /// Invoked on an arbitrary thread; hop to main if you touch UI.
    var onLevel: ((Float) -> Void)?

    init() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.didWake() }
    }

    deinit {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        closeMic()
    }

    var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recording
    }

    /// True while the mic is open — recording or merely kept warm. This is what
    /// the macOS recording indicator reflects, so it is what an honest UI
    /// should show.
    var isMicOpen: Bool { unit != nil }

    /// The device to name to a person: the one actually bound.
    var deviceName: String {
        activeDevice?.name ?? AudioDevices.defaultInput()?.name ?? "the system default input"
    }

    /// The seconds after waking, when silence proves nothing.
    var inWakeGrace: Bool {
        guard let wokeAt else { return false }
        return ProcessInfo.processInfo.systemUptime - wokeAt < Self.wakeGrace
    }

    /// How long a borrowed Bluetooth headset is given to come up. Becoming
    /// the default input moves it from its listening profile (A2DP) to the
    /// call profile (HFP), and until that is done it sends nothing or exact
    /// zeros. The switch is commonly put at one to two seconds; 2.5 covers a
    /// slow one, and is still short enough that a headset that is really
    /// dead shows as dead on any take held past it. Every Bluetooth take
    /// pays it, because the borrowed default goes back at each take's end.
    static let headsetSwitch: TimeInterval = 2.5

    /// A borrowed headset is still switching to its microphone: nothing it
    /// sends yet says the device is dead.
    var headsetSettling: Bool {
        guard let borrowed else { return false }
        return ProcessInfo.processInfo.systemUptime - borrowed.at < Self.headsetSwitch
    }

    /// The default input is borrowed for a Bluetooth headset, and `stop()`
    /// has started its hold: closing now would switch it back per take.
    var isBorrowing: Bool { borrowed != nil }

    // MARK: - What a take received

    struct TakeSignal: Equatable {
        var buffers = 0
        var peak: Float = 0
        /// Exact 0.0 from the start of the take until the first sample that is
        /// not, or until now if none has been.
        var leadingZeroSeconds: Double = 0
        var signalSeen = false
    }

    enum Liveness: Equatable { case ok, noBuffers, noSignal }

    /// A real microphone's noise floor is never exactly zero for 300 ms. A
    /// dongle whose headset is off, a muted interface, or a missing permission
    /// is — so that counts the same as no buffers at all.
    static func liveness(_ signal: TakeSignal) -> Liveness {
        if signal.buffers == 0 { return .noBuffers }
        if !signal.signalSeen, signal.leadingZeroSeconds >= 0.3 { return .noSignal }
        return .ok
    }

    var takeSignal: TakeSignal {
        lock.lock()
        defer { lock.unlock() }
        var signal = tally
        signal.leadingZeroSeconds = Double(leadingZeroFrames) / Self.targetSampleRate
        return signal
    }

    // MARK: - Takes

    /// Open the mic ahead of any take. Only used for `alwaysOn` — and not
    /// for a Bluetooth headset, which would hold the borrowed default input
    /// all day (`adjustBorrow(for:)`).
    func warmUp() throws {
        guard alwaysOn else { return }
        if let device = AudioDevices.captureChoice(preferredUID: preferredDeviceUID, avoiding: skipPinnedUID)?.device,
            AudioDevices.isBluetooth(AudioDevices.transportType(device.id))
        { return }
        try open(reason: "always on")
    }

    /// Begin a take. Idempotent — calling while already recording is a no-op.
    /// True when the take opened the mic, false when it found it open — warm
    /// from an earlier take, held by the Mic Check, or always on — so a take
    /// that turns out to be none can close only what it opened.
    @discardableResult
    func start() throws -> Bool {
        guard !isRecording else { return false }
        let wasOpen = unit != nil
        idleShutdown?.cancel()
        idleShutdown = nil
        // A take now owns the open mic; when it ends the idle timer decides.
        monitorOpenedMic = false
        takeProblem = nil
        rebuildTimes = []
        try reopenIfStale(reason: "take")

        lock.lock()
        samples.removeAll(keepingCapacity: true)
        tally = TakeSignal()
        leadingZeroFrames = 0
        dropped = 0
        recording = true
        lock.unlock()
        return !wasOpen
    }

    /// End the take and return its samples (16 kHz mono Float32). The mic stays
    /// open for `idleSeconds` so the next take starts instantly.
    @discardableResult
    func stop() -> [Float] {
        guard isRecording else { return [] }
        // Buffers the I/O thread already handed over belong to this take.
        processing.sync {}

        lock.lock()
        recording = false
        let captured = samples
        let delivered = tally.buffers
        let lost = dropped
        samples.removeAll(keepingCapacity: true)
        lock.unlock()

        if lost > 0 { logStamped("[audio] \(lost) buffer(s) dropped this take") }
        if debug { logStamped("[audio] \(delivered) buffers") }
        // No buffers at all means the unit is dead; keeping it warm would hand
        // the next take the same nothing.
        if delivered == 0 {
            closeMic()
        } else {
            scheduleIdleShutdown()
        }
        return captured
    }

    /// Close the mic now, cancelling any pending idle shutdown.
    func shutdown() {
        idleShutdown?.cancel()
        idleShutdown = nil
        closeMic()
    }

    /// A copy of everything captured so far (16 kHz mono Float32), without
    /// stopping. Safe to call from any thread while recording — the live
    /// transcript preview polls this.
    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    /// The take has had no buffers for a while: rebuild once, keeping it.
    func reopenForLiveness() {
        rebuild(reason: "no buffers 0.6s into the take")
    }

    // MARK: - Falling back from a dead pinned device

    enum TakeVerdict: Equatable { case worked, dead, inconclusive }

    /// The pinned uid the next take should skip, or nil to use the pinned
    /// device. A skip lasts one take: a noise-gating headset sends exact zeros
    /// too, so it is never a permanent judgement.
    static func skipAfterTake(
        current: String?, pinnedUID: String?, ranOn: String?, verdict: TakeVerdict
    ) -> String? {
        guard let pinnedUID else { return nil }
        switch verdict {
        case .inconclusive: return current
        case .dead: return ranOn == pinnedUID ? pinnedUID : nil
        case .worked: return nil
        }
    }

    /// Record how the take that just ended went. Returns the stand-in the next
    /// take will use when the pinned device has just been set aside, so the
    /// caller can say so; nil otherwise — including when there is nothing to
    /// fall back to (no built-in mic, or the lid is closed).
    func noteTake(_ verdict: TakeVerdict) -> AudioDevices.Device? {
        let pinned = preferredDeviceUID.flatMap { AudioDevices.find($0)?.uid }
        let before = skipPinnedUID
        skipPinnedUID = Self.skipAfterTake(
            current: before, pinnedUID: pinned, ranOn: activeDevice?.uid, verdict: verdict)
        guard let skip = skipPinnedUID, before == nil else { return nil }
        guard let next = AudioDevices.captureChoice(preferredUID: preferredDeviceUID, avoiding: skip),
            next.mode == .fallback
        else {
            skipPinnedUID = nil
            return nil
        }
        logStamped("[audio] \(activeDevice?.name ?? skip) sent nothing — the next take uses \(next.device.name)")
        return next.device
    }

    // MARK: - Sound check

    /// Hold the mic open for the menu's level meter. Nothing is accumulated:
    /// buffers outside a take are still read and dropped, only their level is
    /// kept. Opens the same device, through the same unit, a take would use.
    func startMonitoring() throws {
        idleShutdown?.cancel()
        idleShutdown = nil
        if unit == nil { monitorOpenedMic = true }
        lock.lock()
        monitoring = true
        latestLevel = 0
        lock.unlock()
        do {
            try reopenIfStale(reason: "mic check")
        } catch {
            stopMonitoring()
            throw error
        }
    }

    /// The meter closed. A mic the meter opened closes with it; one that was
    /// already warm goes back to its own idle timer.
    func stopMonitoring() {
        lock.lock()
        let was = monitoring
        monitoring = false
        lock.unlock()
        guard was, !isRecording else { return }
        if monitorOpenedMic, !alwaysOn {
            monitorOpenedMic = false
            closeMic()
        } else {
            scheduleIdleShutdown()
        }
    }

    /// RMS of the most recent buffer while the sound check is showing.
    var monitorLevel: Float {
        lock.lock()
        defer { lock.unlock() }
        return latestLevel
    }

    var isMonitoring: Bool {
        lock.lock()
        defer { lock.unlock() }
        return monitoring
    }

    /// How long a borrowed default input stays borrowed after a take, so a
    /// burst of takes switches it once.
    static let borrowHold: TimeInterval = 10

    private func scheduleIdleShutdown() {
        guard !isMonitoring else { return }
        // A borrowed default goes back soon after the take, not after the
        // idle wait: meeting apps follow the default input, and a headset
        // left as the default holds them on its call-quality mic. Not at
        // once either: then every take of a burst switches the default
        // twice (each one restarts Meetfacts' mic and pauses its system
        // track) and waits for the headset to come up again.
        if borrowed != nil {
            let work = DispatchWorkItem { [weak self] in self?.closeMic() }
            idleShutdown = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.borrowHold, execute: work)
            return
        }
        guard !alwaysOn else { return }
        guard idleSeconds > 0 else {
            closeMic()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.closeMic() }
        idleShutdown = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleSeconds, execute: work)
    }

    // MARK: - Opening and closing

    /// Why a warm unit cannot serve the next take, or nil to reuse it.
    static func staleReason(
        changePending: Bool, running: Bool, alive: Bool,
        wantedID: AudioDeviceID?, boundID: AudioDeviceID?
    ) -> String? {
        if changePending { return "a hardware change is pending" }
        if !running { return "the input unit stopped" }
        if !alive { return "the device went away" }
        if let wantedID, wantedID != boundID { return "a different device is wanted now" }
        return nil
    }

    private func reopenIfStale(reason: String) throws {
        if let unit {
            let wanted = AudioDevices.captureChoice(
                preferredUID: preferredDeviceUID, avoiding: skipPinnedUID)
            // Inside the wake grace a pending change is the wake itself, and
            // the warm unit serves until it is due.
            if let stale = Self.staleReason(
                changePending: pendingChange != nil && !inWakeGrace,
                running: HAL.isRunning(unit),
                alive: activeDevice.map { AudioDevices.isAlive($0.id) } ?? false,
                wantedID: wanted?.device.id, boundID: activeDevice?.id)
            {
                logStamped("[audio] reopening the mic: \(stale)")
                close()
            }
        }
        try open(reason: reason)
    }

    private func open(reason: String) throws {
        guard unit == nil else { return }
        guard let choice = AudioDevices.captureChoice(
            preferredUID: preferredDeviceUID, avoiding: skipPinnedUID)
        else { throw CaptureError.noInputDevice }
        noteChoice(choice)
        adjustBorrow(for: choice.device)
        do {
            try openUnit(on: choice.device, mode: choice.mode, reason: reason)
        } catch {
            // A device that will not bind: the default for this take, and say so.
            guard choice.mode != .followingDefault,
                let standIn = AudioDevices.captureChoice(preferredUID: nil),
                standIn.device.id != choice.device.id
            else {
                releaseBorrowedDefault()
                throw error
            }
            logStamped(
                "[audio] could not open \(choice.device.name) (\(error)) — using \(standIn.device.name) for this take")
            adjustBorrow(for: standIn.device)
            do {
                try openUnit(on: standIn.device, mode: standIn.mode, reason: reason)
            } catch {
                releaseBorrowedDefault()
                throw error
            }
        }
    }

    private func openUnit(
        on device: AudioDevices.Device, mode: AudioDevices.Choice.Mode, reason: String
    ) throws {
        let unit = try HAL.newInputUnit()
        do {
            try HAL.bind(unit, to: device.id)
            let hardware = try HAL.streamFormat(unit, scope: kAudioUnitScope_Input, bus: 1)
            guard Self.isUsableInput(
                sampleRate: hardware.mSampleRate, channelCount: hardware.mChannelsPerFrame)
            else {
                throw CaptureError.invalidInputFormat(
                    sampleRate: hardware.mSampleRate, channels: hardware.mChannelsPerFrame)
            }
            let client = try HAL.setClientFormat(
                unit, sampleRate: hardware.mSampleRate, channels: hardware.mChannelsPerFrame)
            guard let converter = TapConverter(from: client) else {
                throw CaptureError.converterCreationFailed
            }
            let context = InputContext(unit: unit, format: client, converter: converter, owner: self)
            try HAL.start(unit, context: context)
            self.unit = unit
            self.context = context
            let boundID = HAL.currentDevice(unit) ?? device.id
            activeDevice = AudioDevices.device(boundID) ?? device
            openMode = mode
            registerListeners(device: boundID, followingDefault: mode == .followingDefault)
            let asked = boundID == device.id ? "" : " — asked for \(device.name)"
            logStamped(String(
                format: "[audio] opened %@ (%@)%@ · %.0f Hz, %d ch · %@",
                activeDevice?.name ?? "?", "\(mode)", asked, hardware.mSampleRate,
                Int(hardware.mChannelsPerFrame), reason))
        } catch {
            HAL.dispose(unit)
            throw error
        }
    }

    /// Tear the unit down. A borrowed default is the caller's business: a
    /// rebuild keeps it, closing the mic gives it back.
    private func close() {
        removeListeners()
        guard let unit else { return }
        HAL.dispose(unit)
        self.unit = nil
        context = nil
        if debug { logStamped("[audio] mic closed") }
    }

    private func closeMic() {
        pendingChange?.cancel()
        pendingChange = nil
        pendingReasons = []
        close()
        releaseBorrowedDefault()
    }

    private func noteChoice(_ choice: AudioDevices.Choice) {
        if let uid = preferredDeviceUID, choice.mode == .followingDefault {
            if warnedMissingUID != uid {
                warnedMissingUID = uid
                logStamped(
                    "configured microphone is not connected (\(uid)) — using \(choice.device.name) until it returns")
            }
        } else {
            warnedMissingUID = nil
        }
        if choice.mode == .followingDefault, let system = AudioDevices.defaultInput(),
            system.id != choice.device.id, warnedHeadsetUID != system.uid
        {
            warnedHeadsetUID = system.uid
            logStamped("system default '\(system.name)' is a headset or virtual — using \(choice.device.name)")
        }
    }

    /// The one device that has to be the system default to be heard.
    ///
    /// Opening a Bluetooth headset through the HAL leaves it in its listening
    /// profile (A2DP), which has no microphone; only becoming the default input
    /// moves it to the call profile (HFP) — anarlog's finding. So for a pinned
    /// Bluetooth input alone the default is borrowed, and given back when the
    /// mic closes only if it is still what holdfn set. Every other device is
    /// opened directly, and the default is never touched. The borrow lasts
    /// only while something listens: the mic closes, and the default goes
    /// back, as soon as the take or the Mic Check is over
    /// (`scheduleIdleShutdown`), so the headset is not kept warm.
    private func adjustBorrow(for device: AudioDevices.Device) {
        guard AudioDevices.isBluetooth(AudioDevices.transportType(device.id)) else {
            releaseBorrowedDefault()
            return
        }
        let current = AudioDevices.defaultInputID()
        guard current != device.id else { return }
        let status = AudioDevices.setDefaultInput(device.id)
        guard status == noErr else {
            logStamped(
                "[audio] could not make \(device.name) the default input (OSStatus \(status)) — it may stay silent")
            return
        }
        // The earliest default is the one to give back: the person's own, not
        // one holdfn set for an earlier headset.
        borrowed = (restore: borrowed?.restore ?? current, set: device.id, at: ProcessInfo.processInfo.systemUptime)
        // On disk too, until it is given back: a crash meanwhile is put
        // right at the next launch (`BorrowedInput`).
        if let restore = borrowed?.restore.flatMap(AudioDevices.device)?.uid {
            BorrowedInput(restore: restore, set: device.uid).write()
        }
        logStamped("[audio] borrowed the default input for \(device.name)")
    }

    private func releaseBorrowedDefault() {
        guard let borrowed else { return }
        self.borrowed = nil
        BorrowedInput.clear()
        guard let restore = borrowed.restore else { return }
        guard AudioDevices.shouldRestoreDefault(
            current: AudioDevices.defaultInputID(), weSet: borrowed.set)
        else {
            logStamped("[audio] the default input changed while borrowed — leaving it as it is")
            return
        }
        AudioDevices.setDefaultInput(restore)
    }

    // MARK: - Hardware changes

    private struct Listener {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private func registerListeners(device: AudioDeviceID, followingDefault: Bool) {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let global = kAudioObjectPropertyScopeGlobal
        var wanted: [(AudioObjectID, AudioObjectPropertySelector, AudioObjectPropertyScope, String)] = [
            // The HAL forgets every listener when it restarts; the rebuild this
            // triggers registers them all again.
            (system, kAudioHardwarePropertyServiceRestarted, global, "the audio service restarted"),
            (device, kAudioDevicePropertyDeviceIsAlive, global, "the device went away"),
            (device, kAudioDevicePropertyNominalSampleRate, global, "the sample rate changed"),
            (device, kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput,
             "the input channels changed"),
        ]
        if followingDefault {
            wanted.append(
                (system, kAudioHardwarePropertyDefaultInputDevice, global, "the default input changed"))
        }
        for (object, selector, scope, reason) in wanted {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            // Never act inside the callback: hop to main, where the debounce
            // turns a burst into one rebuild.
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let self else { return }
                DispatchQueue.main.async { self.hardwareChanged(reason) }
            }
            guard AudioObjectAddPropertyListenerBlock(object, &address, listenerQueue, block) == noErr
            else { continue }
            listeners.append(Listener(object: object, address: address, block: block))
        }
    }

    private func removeListeners() {
        for var listener in listeners {
            _ = AudioObjectRemovePropertyListenerBlock(
                listener.object, &listener.address, listenerQueue, listener.block)
        }
        listeners.removeAll()
    }

    private func hardwareChanged(_ reason: String) {
        guard unit != nil else { return }
        if !pendingReasons.contains(reason) { pendingReasons.append(reason) }
        pendingChange?.cancel()
        let graceLeft = wokeAt.map {
            Self.wakeGrace - (ProcessInfo.processInfo.systemUptime - $0)
        } ?? 0
        let work = DispatchWorkItem { [weak self] in self?.applyHardwareChange() }
        pendingChange = work
        DispatchQueue.main.asyncAfter(
            deadline: .now() + max(Self.debounce, graceLeft), execute: work)
    }

    private func applyHardwareChange() {
        let reason = pendingReasons.joined(separator: ", ")
        pendingReasons = []
        pendingChange = nil
        guard unit != nil else { return }
        // The hardware changed under a pinned device that was set aside: it
        // gets another chance — from the next take, not in the middle of this one.
        if !isRecording { skipPinnedUID = nil }
        rebuild(reason: reason)
    }

    private func didWake() {
        wokeAt = ProcessInfo.processInfo.systemUptime
        guard unit != nil else { return }
        logStamped("[audio] woke from sleep — reopening the mic in \(Int(Self.wakeGrace))s")
        hardwareChanged("woke from sleep")
    }

    /// Whether another rebuild is allowed, given when the earlier ones were.
    static func allowRebuild(history: [TimeInterval], now: TimeInterval) -> Bool {
        history.filter { now - $0 < rebuildWindow }.count < rebuildLimit
    }

    /// Swap the unit under a running take, meter or warm mic. Samples so far
    /// stay; the new unit gets a converter for its own rate, so the take keeps
    /// one 16 kHz timebase even when the device's rate changed.
    private func rebuild(reason: String) {
        guard unit != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard Self.allowRebuild(history: rebuildTimes, now: now) else {
            logStamped("[audio] ✗ \(reason) — \(Self.rebuildLimit) rebuilds in a minute already; not again this take")
            if isRecording { takeProblem = "\(deviceName) kept reconfiguring" }
            return
        }
        rebuildTimes = rebuildTimes.filter { now - $0 < Self.rebuildWindow } + [now]
        close()
        do {
            try open(reason: "rebuild: \(reason)")
        } catch {
            logStamped("[audio] ✗ could not reopen the mic after \(reason): \(error)")
            if isRecording { takeProblem = "could not reopen \(deviceName) after \(reason)" }
        }
    }

    // MARK: - Buffers

    /// The processing queue: one buffer from one unit's I/O cycle.
    fileprivate func process(_ buffer: AVAudioPCMBuffer?, status: OSStatus, converter: TapConverter) {
        lock.lock()
        let listening = recording || monitoring
        lock.unlock()
        guard let buffer, let chunk = converter.convert(buffer, steer: listening) else {
            noteDropped(status == noErr ? "conversion to 16 kHz failed" : "render failed, OSStatus \(status)")
            return
        }
        var chunkPeak: Float = 0
        for sample in chunk { chunkPeak = max(chunkPeak, abs(sample)) }

        lock.lock()
        // The mic stays warm between takes; those buffers are read and dropped
        // here, never accumulated and never seen by anything downstream.
        let wanted = recording
        let metering = monitoring
        if wanted {
            samples.append(contentsOf: chunk)
            tally.buffers += 1
            tally.peak = max(tally.peak, chunkPeak)
            if !tally.signalSeen {
                if chunkPeak > 0 { tally.signalSeen = true } else { leadingZeroFrames += chunk.count }
            }
        }
        lock.unlock()

        guard wanted || metering else { return }
        let level = computeRMS(chunk)
        if metering {
            lock.lock()
            latestLevel = level
            lock.unlock()
        }
        if wanted { onLevel?(level) }
    }

    private func noteDropped(_ why: String) {
        lock.lock()
        let wanted = recording
        if wanted { dropped += 1 }
        let first = dropped == 1
        lock.unlock()
        if wanted, first { logStamped("[audio] dropped a buffer: \(why)") }
    }
}

/// Takes one unit's buffers to 16 kHz mono. One per open unit: a rebuild onto
/// a device at another rate gets a converter of its own, so a take that moves
/// from a 48 kHz mic to a 24 kHz headset keeps one timebase instead of playing
/// its second half at the wrong speed.
final class TapConverter: @unchecked Sendable {
    let input: AVAudioFormat
    /// The device's rate, one channel: the channel `pick` reads.
    private let mono: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter
    /// Which input channel is read. Only ever touched on the processing
    /// queue, one buffer at a time.
    private var pick = ChannelPick()

    init?(from input: AVAudioFormat) {
        guard let mono = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: input.sampleRate, channels: 1, interleaved: false),
            let output = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: AudioCapture.targetSampleRate,
                channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: input.channelCount > 1 ? mono : input, to: output)
        else { return nil }
        self.input = input
        self.mono = mono
        self.output = output
        self.converter = converter
    }

    /// Which one input channel a take is read from — never a mix of them.
    /// Creator interfaces (Rodecaster, Vocaster, a Scarlett's loopback) bring
    /// the Mac's own audio in as extra inputs, and a mix of everything loud
    /// transcribed the video playing next to the dictation. So channel 1
    /// until another is at least 6 dB louder for a second on end. One that
    /// has sent only exact zeros — an unused digital input, an empty slot in
    /// an aggregate device — is left at once for one that carries anything:
    /// a voice on input 2 loses no words to it. Pure, so `selftest` can
    /// drive it.
    /// ponytail: a loopback 6 dB louder than the voice for a second still
    /// wins; the mic's own channel by name, if a device ever says which.
    struct ChannelPick {
        private(set) var channel = 0
        private var rival: Int?
        private var rivalFor: Double = 0
        private var silentSoFar = true

        /// 6 dB, as a ratio of RMS levels.
        static let margin: Float = 1.995
        static let dwell: Double = 1

        /// One buffer's RMS level per channel, and how long it lasted; the
        /// channel to read it from.
        mutating func next(levels: [Float], seconds: Double) -> Int {
            guard levels.indices.contains(channel) else { return 0 }
            if levels[channel] > 0 { silentSoFar = false }
            guard let best = levels.indices.filter({ $0 != channel }).max(by: { levels[$0] < levels[$1] }),
                levels[best] > 0, levels[best] >= levels[channel] * Self.margin
            else {
                rival = nil
                rivalFor = 0
                return channel
            }
            rivalFor = rival == best ? rivalFor + seconds : seconds
            rival = best
            if silentSoFar || rivalFor >= Self.dwell {
                channel = best
                rival = nil
                rivalFor = 0
                silentSoFar = false
            }
            return channel
        }
    }

    /// The buffer as one channel at the device's rate. `steer` is whether
    /// this buffer may move the pick: only a take's or the Mic Check's, so
    /// a video playing while the mic sits warm between takes does not.
    private func monoBuffer(_ buffer: AVAudioPCMBuffer, steer: Bool) -> AVAudioPCMBuffer? {
        guard input.channelCount > 1 else { return buffer }
        let frames = Int(buffer.frameLength)
        guard let data = buffer.floatChannelData,
            let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
            let target = out.floatChannelData
        else { return nil }
        var channel = pick.channel
        if steer {
            let levels = (0..<Int(input.channelCount)).map {
                computeRMS(Array(UnsafeBufferPointer(start: data[$0], count: frames)))
            }
            channel = pick.next(levels: levels, seconds: Double(frames) / input.sampleRate)
        }
        target[0].update(from: data[channel], count: frames)
        out.frameLength = buffer.frameLength
        return out
    }

    static func outputCapacity(frames: AVAudioFrameCount, sampleRate: Double) -> AVAudioFrameCount {
        AVAudioFrameCount(Double(frames) * AudioCapture.targetSampleRate / sampleRate) + 64
    }

    /// The buffer at 16 kHz, or nil when it could not be converted — including
    /// a buffer in any format but the one this converter was made for, which
    /// is dropped rather than misread.
    func convert(_ buffer: AVAudioPCMBuffer, steer: Bool = true) -> [Float]? {
        guard buffer.format == input, let buffer = monoBuffer(buffer, steer: steer),
            let out = AVAudioPCMBuffer(
                pcmFormat: output,
                frameCapacity: Self.outputCapacity(
                    frames: buffer.frameLength, sampleRate: input.sampleRate))
        else { return nil }

        nonisolated(unsafe) var consumed = false
        nonisolated(unsafe) let source = buffer
        let inputBlock: AVAudioConverterInputBlock = { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return source
        }
        var error: NSError?
        let status = converter.convert(to: out, error: &error, withInputFrom: inputBlock)
        guard status != .error, let data = out.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
    }
}

/// What the I/O callback needs, reachable from a C function pointer.
private final class InputContext: @unchecked Sendable {
    let unit: AudioUnit
    let format: AVAudioFormat
    let converter: TapConverter
    weak var owner: AudioCapture?

    init(unit: AudioUnit, format: AVAudioFormat, converter: TapConverter, owner: AudioCapture) {
        self.unit = unit
        self.format = format
        self.converter = converter
        self.owner = owner
    }
}

/// The HAL's I/O thread. Renders the input into a fresh buffer and hands it
/// over; conversion and bookkeeping happen on the processing queue, not here.
///
/// ponytail: one allocation and one dispatch per I/O cycle on the real-time
/// thread. A preallocated ring buffer if that ever shows up as dropouts.
private func inputProc(
    refCon: UnsafeMutableRawPointer,
    flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    timeStamp: UnsafePointer<AudioTimeStamp>,
    bus: UInt32,
    frames: UInt32,
    data: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let context = Unmanaged<InputContext>.fromOpaque(refCon).takeUnretainedValue()
    guard let owner = context.owner,
        let buffer = AVAudioPCMBuffer(pcmFormat: context.format, frameCapacity: frames)
    else { return noErr }
    buffer.frameLength = frames
    let status = AudioUnitRender(context.unit, flags, timeStamp, bus, frames, buffer.mutableAudioBufferList)
    nonisolated(unsafe) let rendered = status == noErr ? buffer : nil
    let converter = context.converter
    owner.processing.async { owner.process(rendered, status: status, converter: converter) }
    return status
}

/// The few HAL calls the input unit needs, each turning an OSStatus into a
/// thrown error that says which step failed.
private enum HAL {
    static func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { throw AudioCapture.CaptureError.halFailed(step, status) }
    }

    static func set<T: BitwiseCopyable>(
        _ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope,
        _ element: AudioUnitElement, _ value: T, _ step: String
    ) throws {
        var value = value
        try check(
            AudioUnitSetProperty(unit, property, scope, element, &value, UInt32(MemoryLayout<T>.size)),
            step)
    }

    /// TN2091: input on element 1, output off on element 0 — both before a
    /// device is bound.
    static func newInputUnit() throws -> AudioUnit {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0,
            componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw AudioCapture.CaptureError.halFailed("find the HAL input unit", -1)
        }
        var created: AudioUnit?
        try check(AudioComponentInstanceNew(component, &created), "create the HAL input unit")
        guard let unit = created else {
            throw AudioCapture.CaptureError.halFailed("create the HAL input unit", -1)
        }
        do {
            try set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1), "enable input")
            try set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0), "disable output")
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
        return unit
    }

    static func bind(_ unit: AudioUnit, to id: AudioDeviceID) throws {
        try set(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, id, "bind the device")
    }

    static func currentDevice(_ unit: AudioUnit) -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, &size) == noErr,
            id != AudioDeviceID(kAudioObjectUnknown)
        else { return nil }
        return id
    }

    static func streamFormat(
        _ unit: AudioUnit, scope: AudioUnitScope, bus: AudioUnitElement
    ) throws -> AudioStreamBasicDescription {
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(
            AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, scope, bus, &asbd, &size),
            "read the device format")
        return asbd
    }

    /// Float32, every channel the device has, at its own rate. On input the
    /// HAL unit converts sample format but does not resample — so the rate
    /// stays the device's, and `TapConverter` picks one channel and takes it
    /// to 16 kHz.
    /// Asking it for one channel kept only the first: a mic on input 2 of an
    /// interface, or in an aggregate device, recorded silence.
    static func setClientFormat(_ unit: AudioUnit, sampleRate: Double, channels: UInt32) throws -> AVAudioFormat {
        let layout = channels > 1 ? AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels) : nil
        guard let format = layout.map({
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, interleaved: false, channelLayout: $0)
        }) ?? AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
        else { throw AudioCapture.CaptureError.converterCreationFailed }
        try set(
            unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1,
            format.streamDescription.pointee, "set the client format")
        return format
    }

    static func start(_ unit: AudioUnit, context: InputContext) throws {
        let callback = AURenderCallbackStruct(
            inputProc: inputProc, inputProcRefCon: Unmanaged.passUnretained(context).toOpaque())
        try set(
            unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, callback,
            "install the input callback")
        try check(AudioUnitInitialize(unit), "initialize the input unit")
        try check(AudioOutputUnitStart(unit), "start the input unit")
    }

    static func isRunning(_ unit: AudioUnit) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioUnitGetProperty(
            unit, kAudioOutputUnitProperty_IsRunning, kAudioUnitScope_Global, 0, &running, &size) == noErr
        else { return false }
        return running != 0
    }

    static func dispose(_ unit: AudioUnit) {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }
}

// MARK: - WAV writer

enum WAVWriter {
    /// The same bytes without a file. A take posted to an oMLX server never
    /// needs to touch the disk, and writing it out only to read it back would
    /// leave a copy of someone's dictation in a temporary directory.
    static func data(samples: [Float], sampleRate: Int) -> Data {
        let bytesPerSample = 2
        let dataSize = samples.count * bytesPerSample

        var data = Data(capacity: 44 + dataSize)
        data.append(contentsOf: Array("RIFF".utf8))
        data.append(uint32LE(36 + UInt32(dataSize)))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.append(uint32LE(16))                       // fmt chunk size
        data.append(uint16LE(1))                        // PCM
        data.append(uint16LE(1))                        // mono
        data.append(uint32LE(UInt32(sampleRate)))
        data.append(uint32LE(UInt32(sampleRate * bytesPerSample)))
        data.append(uint16LE(UInt16(bytesPerSample)))   // block align
        data.append(uint16LE(16))                       // bits per sample
        data.append(contentsOf: Array("data".utf8))
        data.append(uint32LE(UInt32(dataSize)))

        // One buffer, copied in once: two bytes appended a sample at a time
        // took 8 ms for 30 s, and 5 ms of every 20 s oMLX preview pass.
        let pcm = samples.map { Int16(max(-1.0, min(1.0, $0)) * 32767.0).littleEndian }
        pcm.withUnsafeBufferPointer { data.append($0) }
        return data
    }

    private static func uint32LE(_ v: UInt32) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 4)
    }
    private static func uint16LE(_ v: UInt16) -> Data {
        var x = v.littleEndian
        return Data(bytes: &x, count: 2)
    }
}

func computeRMS(_ samples: [Float]) -> Float {
    guard !samples.isEmpty else { return 0 }
    var sum: Double = 0
    for s in samples { sum += Double(s * s) }
    return Float((sum / Double(samples.count)).squareRoot())
}

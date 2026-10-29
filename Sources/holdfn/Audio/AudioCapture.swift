import AVFoundation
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

/// Captures microphone audio while recording is active and returns a 16 kHz
/// mono Float32 buffer when stopped. Format-converts on the fly so callers
/// don't have to worry about the input device's native rate.
/// Thread-safe by construction: the sample buffer is only ever touched under
/// `lock`, so the tap thread and the main thread can share one instance.
final class AudioCapture: @unchecked Sendable {
    enum CaptureError: Error {
        case engineStartFailed(Error)
        case converterCreationFailed
        case deviceSelectionFailed(Error)
        case invalidInputFormat
    }

    static let targetSampleRate: Double = 16_000

    /// `installTap` raises NSException (uncaught in Swift → abort) when the
    /// format is 0 Hz / 0 ch — what a reused graph returns after sleep/wake.
    static func isUsableInput(sampleRate: Double, channelCount: AVAudioChannelCount) -> Bool {
        sampleRate > 0 && channelCount > 0
    }

    private var engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var tapInstalled = false
    private var samples: [Float] = []
    private let lock = NSLock()

    /// Buffers the tap has delivered during this take. Zero after a take means
    /// the engine never produced audio at all, which is a different problem
    /// from capturing silence — worth telling them apart in diagnostics.
    private var buffers = 0

    /// Guarded by `lock`: the tap callback reads it on the audio thread while
    /// start/stop write it on main.
    private var recording = false

    /// Guarded by `lock`, like `recording`: the menu's sound check is
    /// showing, so the tap keeps the latest level for it to read.
    private var monitoring = false
    private var latestLevel: Float = 0

    /// Main-thread only: the sound check opened the mic itself, so closing
    /// the meter closes it again rather than leaving it warm.
    private var monitorOpenedEngine = false

    /// Main-thread only: whether the engine is spun up and the tap installed.
    private var engineRunning = false
    /// Main-thread only: set when AVAudioEngineConfigurationChange fires while
    /// the engine is open, so the next take tears it down instead of reusing it.
    private var configurationChanged = false
    private var configObserver: NSObjectProtocol?
    private var idleShutdown: DispatchWorkItem?

    /// Set to log the input format and buffer flow.
    var debug = false

    /// How long to keep the mic open after a take. Keeping it warm removes the
    /// ~200ms spin-up that otherwise clips the start of every take. Zero closes
    /// it immediately, which is the most private setting and the least snappy.
    var idleSeconds: TimeInterval = 30

    /// Hold the mic open for the whole session. Fastest, but the macOS
    /// recording indicator stays lit the entire time holdfn runs — an
    /// always-hot mic is a real thing to opt into, never a default.
    var alwaysOn = false

    /// Preferred input device, by uid, or nil to follow the system default.
    ///
    /// Held as a uid and resolved at each engine start rather than once at
    /// launch: a Bluetooth headset that is off at login, or a USB mic unplugged
    /// mid-session, must not stop holdfn working — and must be picked up again
    /// when it comes back, without restarting the daemon.
    var preferredDeviceUID: String?

    /// The device actually opened, or nil when following the system default.
    private(set) var activeDevice: AudioDevices.Device?

    /// So the "not connected" warning is logged once per disappearance rather
    /// than on every take.
    private var warnedMissingUID: String?

    /// Same: one line when macOS promotes a headset to default input.
    private var warnedHeadsetUID: String?

    /// The system default when the current graph was opened. A headset
    /// plugging in changes this without stopping the engine.
    private var lastDefaultUID: String?

    /// The system default input from before we pointed HAL at our own
    /// device, or nil when we have not changed it.
    ///
    /// Changing the default is how AVAudioEngine's per-process aggregate gets
    /// bound to the right microphone — it will not retarget after `inputNode`
    /// exists. But it is a system-wide setting that every other app reads, so
    /// it is ours only for as long as the mic is open.
    private var restoreDefaultInput: AudioDeviceID?

    /// Called for every audio buffer with the buffer's RMS level (0…~1).
    /// Invoked on an arbitrary thread; hop to main if you touch UI.
    var onLevel: ((Float) -> Void)?

    var isRecording: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recording
    }

    /// True while the mic is open — recording or merely kept warm. This is what
    /// the macOS recording indicator reflects, so it is what an honest UI
    /// should show.
    var isMicOpen: Bool { engineRunning }

    /// Open the mic ahead of any take. Only used for `alwaysOn`.
    func warmUp() throws {
        guard alwaysOn else { return }
        try startEngine()
    }

    /// Begin a take. Idempotent — calling while already recording is a no-op.
    func start() throws {
        guard !isRecording else { return }
        idleShutdown?.cancel()
        idleShutdown = nil
        // A take now owns the open mic; when it ends the idle timer decides.
        monitorOpenedEngine = false
        try reopenIfStale()

        lock.lock()
        samples.removeAll(keepingCapacity: true)
        buffers = 0
        recording = true
        lock.unlock()
    }

    /// Open the mic, or reuse it if it is already warm, without a take.
    private func reopenIfStale() throws {
        // A warm graph can die across sleep while engineRunning stays true:
        // either the format goes 0 Hz (installTap abort) or the engine stops
        // itself and keeps a look-valid format (silent buffers). Plugging a
        // headset also retargets the CAD aggregate under a still-"running"
        // graph — reopen rather than tap the new 24 kHz device at 48 kHz.
        let defaultUID = AudioDevices.defaultInput()?.uid
        let resolvedUID = AudioDevices.captureDevice(preferredUID: preferredDeviceUID)?.uid
        if engineRunning,
            defaultUID != lastDefaultUID
                || resolvedUID != activeDevice?.uid
                || !Self.shouldReuseWarmGraph(
                    flaggedRunning: engineRunning,
                    hardwareRunning: engine.isRunning,
                    formatUsable: isCurrentInputUsable,
                    configurationChanged: configurationChanged)
        {
            FileHandle.standardError.write(Data(
                "  input graph went stale — reopening the mic\n".utf8))
            stopEngine()
        }
        try startEngine()
    }

    // MARK: - Sound check

    /// Hold the mic open for the menu's level meter. Nothing is accumulated:
    /// buffers outside a take are still read and dropped, only their level is
    /// kept. Opens the same device, through the same graph, a take would use.
    func startMonitoring() throws {
        idleShutdown?.cancel()
        idleShutdown = nil
        if !engineRunning { monitorOpenedEngine = true }
        lock.lock()
        monitoring = true
        latestLevel = 0
        lock.unlock()
        do {
            try reopenIfStale()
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
        if monitorOpenedEngine, !alwaysOn {
            monitorOpenedEngine = false
            stopEngine()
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

    /// End the take and return its samples (16 kHz mono Float32). The mic stays
    /// open for `idleSeconds` so the next take starts instantly.
    @discardableResult
    func stop() -> [Float] {
        guard isRecording else { return [] }

        lock.lock()
        recording = false
        let captured = samples
        let delivered = buffers
        samples.removeAll(keepingCapacity: true)
        lock.unlock()

        if debug {
            FileHandle.standardError.write(Data("  [audio] \(delivered) buffers\n".utf8))
        }
        // A take that received zero buffers means the hardware stream never
        // delivered frames — keeping that graph warm makes the next take hit
        // the same dead engine until something else tears it down.
        if delivered == 0 {
            stopEngine()
        } else {
            scheduleIdleShutdown()
        }
        return captured
    }

    /// Close the mic now, cancelling any pending idle shutdown.
    func shutdown() {
        idleShutdown?.cancel()
        idleShutdown = nil
        stopEngine()
    }

    private func scheduleIdleShutdown() {
        guard !alwaysOn else { return }
        // The meter is still reading it; `stopMonitoring` comes back here.
        lock.lock()
        let metering = monitoring
        lock.unlock()
        guard !metering else { return }
        guard idleSeconds > 0 else {
            stopEngine()
            return
        }
        let work = DispatchWorkItem { [weak self] in self?.stopEngine() }
        idleShutdown = work
        DispatchQueue.main.asyncAfter(deadline: .now() + idleSeconds, execute: work)
    }

    private var isCurrentInputUsable: Bool {
        Self.isUsableInputFormat(engine.inputNode.outputFormat(forBus: 0))
    }

    static func isUsableInputFormat(_ format: AVAudioFormat) -> Bool {
        isUsableInput(sampleRate: format.sampleRate, channelCount: format.channelCount)
    }

    /// Which of the input node's two formats to tap with, or nil if neither
    /// can be used.
    ///
    /// The hardware format wins. Reading `engine.inputNode` materializes the
    /// node against whatever the system default input was, and `setDeviceID`
    /// does not restate the node's *output* format — so after switching
    /// devices, `outputFormat` still describes the previous one. `installTap`
    /// asserts `format.sampleRate == inputHWFormat.sampleRate`, and an
    /// NSException is an abort in Swift rather than a catchable error, so
    /// selecting a 16 kHz headset while the built-in mic ran at 48 kHz killed
    /// the daemon on the very next keypress. Where the rates happen to agree
    /// but the channel counts do not — a 48 kHz stereo webcam against a 48 kHz
    /// mono built-in — it does not crash, it just delivers no buffers: the same
    /// bug wearing a quieter hat.
    ///
    /// `outputFormat` is still the fallback, for the post-wake case where the
    /// hardware format reads back as 0 Hz.
    static func tapFormat(hardware: AVAudioFormat, nodeOutput: AVAudioFormat) -> AVAudioFormat? {
        if isUsableInputFormat(hardware) { return hardware }
        if isUsableInputFormat(nodeOutput) { return nodeOutput }
        return nil
    }

    /// A warm graph is only reusable if the hardware engine is still running
    /// *and* the format is still valid. After sleep, AVAudioEngine can stop
    /// itself while leaving our flag and the cached format looking fine —
    /// reusing it records zeros for the whole take.
    static func shouldReuseWarmGraph(
        flaggedRunning: Bool, hardwareRunning: Bool, formatUsable: Bool,
        configurationChanged: Bool = false
    ) -> Bool {
        flaggedRunning && hardwareRunning && formatUsable && !configurationChanged
    }

    /// Drop the current graph. A reused AVAudioEngine keeps an invalid input
    /// format after sleep; the next installTap then aborts the process.
    private func replaceEngine() {
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        converter = nil
        engine = AVAudioEngine()
        engineRunning = false
        configurationChanged = false
    }

    private func startEngine() throws {
        guard !engineRunning else { return }

        replaceEngine()

        // Snap HAL *before* inputNode. Restoring the headset after a take
        // re-wedges this process's CAD aggregate, so take 2 records silence.
        let resolved = resolveDevice()
        activeDevice = resolved
        if let device = resolved {
            // Only when it is not already ours.
            //
            // Writing this property with the value it already holds still
            // fires a system-wide change notification, and an app watching the
            // default input re-reads it — a meeting app can drop the
            // microphone the user picked in its own settings. holdfn snapped
            // it on every take, and "every take" includes the accidental ones
            // a modifier keystroke produces when the push-to-talk key is also
            // a typing key. That is the report: the meeting software loses its
            // microphone while holdfn is idle in the background.
            let previous = AudioDevices.defaultInputID()
            if let restore = AudioDevices.defaultToRestore(
                current: previous, opening: device.id)
            {
                let status = AudioDevices.setDefaultInput(device.id)
                if status == noErr {
                    restoreDefaultInput = restore
                } else {
                    // Discarding this status is why a failure here looked like
                    // a success: the aggregate quietly stays on the old device.
                    FileHandle.standardError.write(Data(
                        "  could not point the system input at \(device.name) (OSStatus \(status))\n"
                            .utf8))
                }
            }
        }
        defer {
            if !engineRunning, let id = restoreDefaultInput {
                AudioDevices.setDefaultInput(id)
                restoreDefaultInput = nil
            }
        }

        let input = engine.inputNode

        if let device = resolved {
            // ponytail: HAL already retargeted via default input; setDeviceID
            // returns 'nope' when the device is already current.
            try? input.auAudioUnit.setDeviceID(device.id)
        }

        // Install the tap BEFORE engine.prepare() and engine.start().
        //
        // Calling engine.start() on an input-only graph before any tap or
        // connection exists leaves the input chain without an active pull path:
        // either the hardware stream never spins up (0 buffers, no orange mic
        // indicator) or a subsequent installTap on the running engine throws an
        // uncaught NSException ("Failed to initialize active nodes in input
        // chain! err = -10868") and crashes the daemon.
        let hardware = input.inputFormat(forBus: 0)
        guard let inputFormat = Self.tapFormat(
            hardware: hardware, nodeOutput: input.outputFormat(forBus: 0))
        else {
            FileHandle.standardError.write(Data(
                String(
                    format: "  input format unusable (%.0f Hz, %d ch)\n",
                    hardware.sampleRate, Int(hardware.channelCount)
                ).utf8))
            throw CaptureError.invalidInputFormat
        }

        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: AudioCapture.targetSampleRate,
            channels: 1,
            interleaved: false
        )!

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw CaptureError.converterCreationFailed
        }
        self.converter = converter

        if debug {
            let name = activeDevice?.name ?? "system default"
            FileHandle.standardError.write(Data(
                "  [audio] opening \(name) — \(inputFormat.sampleRate)Hz \(inputFormat.channelCount)ch\n"
                    .utf8))
        }

        // format: nil uses the hardware format. Passing a stale 48 kHz
        // node format after a 24 kHz headset attaches aborts the process.
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { [weak self] buffer, _ in
            self?.process(buffer: buffer, converter: converter, targetFormat: targetFormat)
        }
        tapInstalled = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            tapInstalled = false
            self.converter = nil
            throw CaptureError.engineStartFailed(error)
        }

        engineRunning = true
        lastDefaultUID = AudioDevices.defaultInput()?.uid
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.configurationChanged = true
        }
    }

    /// Explicit pick, else built-in when the system default is a headset.
    private func resolveDevice() -> AudioDevices.Device? {
        let resolved = AudioDevices.captureDevice(preferredUID: preferredDeviceUID)
        if let uid = preferredDeviceUID {
            if AudioDevices.find(uid) == nil {
                if warnedMissingUID != uid {
                    warnedMissingUID = uid
                    FileHandle.standardError.write(Data(
                        "configured microphone is not connected (\(uid)) — using the system default until it returns\n"
                            .utf8))
                }
            } else {
                warnedMissingUID = nil
            }
        } else if let resolved,
            let system = AudioDevices.defaultInput(),
            resolved.uid != system.uid,
            warnedHeadsetUID != system.uid
        {
            warnedHeadsetUID = system.uid
            FileHandle.standardError.write(Data(
                "system default '\(system.name)' is a headset — using \(resolved.name)\n".utf8))
        }
        return resolved
    }

    private func stopEngine() {
        guard engineRunning || tapInstalled else { return }
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        // Put the system default back before anything else: closing the mic is
        // the moment holdfn stops having a claim on it.
        if let id = restoreDefaultInput {
            AudioDevices.setDefaultInput(id)
            restoreDefaultInput = nil
        }
        engine.stop()
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        converter = nil
        engineRunning = false
        configurationChanged = false
        if debug {
            FileHandle.standardError.write(Data("  [audio] mic closed\n".utf8))
        }
    }

    /// A copy of everything captured so far (16 kHz mono Float32), without
    /// stopping the tap. Safe to call from any thread while recording — the
    /// live transcript preview polls this.
    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    private func process(
        buffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) {
        // Output buffer capacity scales with sample-rate ratio.
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64

        guard let outBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: outCapacity
        ) else { return }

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
        let status = converter.convert(to: outBuffer, error: &error, withInputFrom: inputBlock)
        guard status != .error, let channelData = outBuffer.floatChannelData else { return }

        let count = Int(outBuffer.frameLength)
        let ptr = channelData[0]
        let chunk = Array(UnsafeBufferPointer(start: ptr, count: count))

        lock.lock()
        // The mic stays warm between takes; those buffers are read and dropped
        // here, never accumulated and never seen by anything downstream.
        let wanted = recording
        let metering = monitoring
        if wanted {
            samples.append(contentsOf: chunk)
            buffers += 1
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
}

// MARK: - WAV writer

enum WAVWriter {
    /// Write Float32 mono samples as 16-bit PCM WAV to `path`.
    static func write(samples: [Float], sampleRate: Int, to path: String) throws {
        try data(samples: samples, sampleRate: sampleRate)
            .write(to: URL(fileURLWithPath: path))
    }

    /// The same bytes without a file. A take posted to an oMLX server never
    /// needs to touch the disk, and writing it out only to read it back would
    /// leave a copy of someone's dictation in a temporary directory.
    static func data(samples: [Float], sampleRate: Int) -> Data {
        let bytesPerSample = 2
        let dataSize = samples.count * bytesPerSample

        var data = Data()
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

        for s in samples {
            let clamped = max(-1.0, min(1.0, s))
            let i = Int16(clamped * 32767.0)
            data.append(uint16LE(UInt16(bitPattern: i)))
        }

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

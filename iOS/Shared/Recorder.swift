import AVFoundation
import CallKit
import os

/// The recorder's log (§8.2): session activation, interruptions, route
/// changes and calls. On the Mac: Console, subsystem com.holdfn.HoldFn,
/// category recorder.
let recorderLog = Logger(subsystem: "com.holdfn.HoldFn", category: "recorder")

/// What ended a recording.
enum StopReason: String, Sendable {
    /// Stop, from the app, the Live Activity, the control or Siri.
    case user
    /// An interruption while CXCallObserver reported a call that hadn't ended.
    case call
    /// Any other interruption: an alarm, Siri, another app's audio session.
    case otherApp
    /// Under 200 MB free (§5.3).
    case full
    /// 8 hours (§5.3).
    case limit
}

/// The microphone to `mic.caf` (§8.2): `AVAudioSession` `.record`, activated
/// in the foreground, not mixable; an `AVAudioEngine` input tap converted to
/// 16 kHz mono 16-bit LPCM and written buffer by buffer. An interruption stops
/// it for good: HoldFn never records again by itself (§3.2).
///
/// App only: the widget extension compiles Shared/ but never records.
@MainActor
final class Recorder {
    /// What the file holds (§7), and what the live preview is fed.
    nonisolated static let fileFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                                      channels: 1, interleaved: true)!
    nonisolated static let framesPerSecond: Int64 = 16_000
    /// Live Activities end after 8 hours, so HoldFn stops first (§5.3).
    nonisolated static let limitFrames: Int64 = 8 * 3600 * framesPerSecond

    /// Called on the main actor when an interruption stopped the recording:
    /// `.call` or `.otherApp`, and the frames written. The file is closed by then.
    var onInterruption: ((StopReason, Int64) -> Void)?

    private var engine = AVAudioEngine()
    private var sink: Sink?
    private var observers: [NSObjectProtocol] = []
    private let calls = CallWatcher()

    /// The Call Lab's option (C-4): `.playAndRecord` with `.mixWithOthers`
    /// instead of `.record`, which can't mix. Recordings never set it.
    var mixesWithOthers = false
    /// Why the last activation failed, nil when it worked: the Call Lab logs it.
    private(set) var activationError: (any Error)?

    var isRecording: Bool { sink != nil }
    /// A call that hasn't ended, as CXCallObserver sees it.
    var hasActiveCall: Bool { calls.hasActiveCall }
    var framesWritten: Int64 { sink?.frames ?? 0 }
    /// "iPhone Microphone", the current input's name.
    var inputName: String { AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "" }

    /// Activates the session and starts writing. `onBuffer` runs on the audio
    /// thread with each converted buffer and its level (0…1), in order.
    func start(writingTo url: URL, onBuffer: @escaping @Sendable (AVAudioPCMBuffer, Float) -> Void) throws {
        let session = AVAudioSession.sharedInstance()
        do {
            if mixesWithOthers {
                try session.setCategory(.playAndRecord, mode: .default, options: .mixWithOthers)
            } else {
                try session.setCategory(.record, mode: .default)
            }
            // Effective only with the banner call style (§3.2).
            try session.setPrefersNoInterruptionsFromSystemAlerts(true)
            try session.setActive(true)
            activationError = nil
            recorderLog.info("activate: ok, input \(self.inputName, privacy: .public)")
        } catch {
            activationError = error
            recorderLog.error("activate: \(Self.describe(error), privacy: .public); call active: \(self.hasActiveCall)")
            throw error
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: Self.fileFormat.settings,
                                       commonFormat: .pcmFormatInt16, interleaved: true)
            let sink = Sink(file: file, onBuffer: onBuffer)
            engine = AVAudioEngine()
            try Self.tap(engine, into: sink)
            engine.prepare()
            try engine.start()
            self.sink = sink
            recorderLog.info("engine: started, \(self.engine.inputNode.outputFormat(forBus: 0).description, privacy: .public)")
        } catch {
            recorderLog.error("engine: \(Self.describe(error), privacy: .public)")
            engine.inputNode.removeTap(onBus: 0)
            try? session.setActive(false)
            throw error
        }
        observe()
    }

    /// Stops, closes the file and deactivates the session. Returns the frames
    /// written. Idempotent.
    @discardableResult
    func stop() -> Int64 {
        guard let sink else { return 0 }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        let frames = sink.close()
        self.sink = nil
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            recorderLog.error("deactivate: \(Self.describe(error), privacy: .public)")
        }
        recorderLog.info("engine: stopped after \(frames / Self.framesPerSecond) s")
        return frames
    }

    // MARK: Interruptions, routes, calls

    private func observe() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        func on(_ name: Notification.Name, _ object: AnyObject? = session, _ handle: @escaping @Sendable (Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main, using: handle))
        }

        if #available(iOS 27.0, *) {
            // iOS 27's replacements for the interruption notification.
            on(AVAudioSession.didBecomeInactiveNotification) { [weak self] note in
                let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
                let bySystem = context?.source == .system
                let reason = context?.interruptionContext?.reason.rawValue
                recorderLog.info("session inactive: source=\(bySystem ? "system" : context == nil ? "-" : "app", privacy: .public) reason=\(reason.map(String.init) ?? "-", privacy: .public)")
                // stop() removes these observers before HoldFn's own deactivation,
                // so a missing context is the system's too.
                guard context?.source != .app else { return }
                MainActor.assumeIsolated { self?.interrupted() }
            }
            on(AVAudioSession.resumptionRecommendationNotification) { note in
                let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                recorderLog.info("resumption recommendation: \(context?.recommendation == .shouldResume ? "resume" : "don't resume", privacy: .public) (HoldFn doesn't)")
            }
        } else {
            on(AVAudioSession.interruptionNotification) { [weak self] note in
                let info = note.userInfo ?? [:]
                let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                let reason = info[AVAudioSessionInterruptionReasonKey] as? UInt
                let options = info[AVAudioSessionInterruptionOptionKey] as? UInt
                recorderLog.info("interruption \(type == .began ? "began" : "ended", privacy: .public) reason=\(reason.map(String.init) ?? "-", privacy: .public) options=\(options.map(String.init) ?? "-", privacy: .public)")
                guard type == .began else { return }
                MainActor.assumeIsolated { self?.interrupted() }
            }
        }
        on(AVAudioSession.routeChangeNotification) { note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let input = AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "none"
            recorderLog.info("route: reason=\(reason.map(String.init) ?? "-", privacy: .public) input=\(input, privacy: .public)")
        }
        on(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            recorderLog.error("media services were reset")
            MainActor.assumeIsolated { self?.interrupted() }
        }
        // A new input (a headset) reconfigures the engine and stops it. Not
        // an interruption: the same take carries on with the new input.
        on(.AVAudioEngineConfigurationChange, engine) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconfigure() }
        }
    }

    /// Stop, keep everything, tell the engine why. Never activates again.
    private func interrupted() {
        guard isRecording else { return }
        let reason: StopReason = hasActiveCall ? .call : .otherApp
        recorderLog.info("stopping: interrupted, reason \(reason.rawValue, privacy: .public)")
        onInterruption?(reason, stop())
    }

    private func reconfigure() {
        guard let sink else { return }
        recorderLog.info("engine: configuration changed, input \(self.inputName, privacy: .public)")
        engine.inputNode.removeTap(onBus: 0)
        do {
            try Self.tap(engine, into: sink)
            engine.prepare()
            try engine.start()
        } catch {
            recorderLog.error("engine: restart failed, \(Self.describe(error), privacy: .public)")
            interrupted()
        }
    }

    /// Nonisolated, so the tap's closure isn't main-actor isolated: it runs on
    /// the audio thread.
    private nonisolated static func tap(_ engine: AVAudioEngine, into sink: Sink) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, let resampler = Resampler(from: format) else {
            throw CocoaError(.featureUnsupported)
        }
        sink.use(resampler)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            sink.write(buffer)
        }
    }

    /// "insufficientPriority '!pri' 561017449", for the log.
    nonisolated static func describe(_ error: Error) -> String {
        "\(error.localizedDescription) \(code(error))"
    }

    /// "'!pri' 561017449": the code, with its four characters when it has them.
    nonisolated static func code(_ error: Error) -> String {
        let code = (error as NSError).code
        let bytes = withUnsafeBytes(of: UInt32(truncatingIfNeeded: code).bigEndian, Array.init)
        return bytes.allSatisfy { (32 ... 126).contains($0) } ? "'\(String(decoding: bytes, as: UTF8.self))' \(code)" : "\(code)"
    }
}

/// Converts any input format to `Recorder.fileFormat` (16 kHz mono Int16),
/// as a stream. The converter is handed exactly the frames it asks for, from
/// a FIFO: given a whole buffer, it keeps what it needs and silently drops
/// the rest (measured: about 0.6 % of the audio). Not thread-safe; each user
/// owns one.
final class Resampler {
    private let converter: AVAudioConverter
    /// Input not yet handed to the converter.
    private var fifo: AVAudioPCMBuffer

    init?(_ converter: AVAudioConverter) {
        guard let fifo = AVAudioPCMBuffer(pcmFormat: converter.inputFormat,
                                          frameCapacity: AVAudioFrameCount(converter.inputFormat.sampleRate))
        else { return nil }
        self.converter = converter
        self.fifo = fifo
    }

    convenience init?(from format: AVAudioFormat, to target: AVAudioFormat = Recorder.fileFormat) {
        guard let converter = AVAudioConverter(from: format, to: target) else { return nil }
        self.init(converter)
    }

    /// Everything the converter can make of the input so far.
    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard append(buffer) else { return nil }
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(fifo.frameLength) * ratio).rounded(.up)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        let source = Source(self)
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { packets, outStatus in
            guard let chunk = source.resampler.take(min(packets, source.resampler.fifo.frameLength)) else {
                outStatus.pointee = .noDataNow
                return nil
            }
            outStatus.pointee = .haveData
            return chunk
        }
        guard status != .error, error == nil else { return nil }
        return out
    }

    /// Appends to the FIFO, growing it when a buffer doesn't fit.
    private func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        let needed = fifo.frameLength + buffer.frameLength
        if needed > fifo.frameCapacity {
            guard let bigger = AVAudioPCMBuffer(pcmFormat: fifo.format, frameCapacity: needed * 2) else { return false }
            Self.copy(fifo, from: 0, count: fifo.frameLength, to: bigger, at: 0)
            bigger.frameLength = fifo.frameLength
            fifo = bigger
        }
        Self.copy(buffer, from: 0, count: buffer.frameLength, to: fifo, at: fifo.frameLength)
        fifo.frameLength = needed
        return true
    }

    /// The first `count` frames of the FIFO as a buffer of their own; nil when empty.
    private func take(_ count: AVAudioFrameCount) -> AVAudioPCMBuffer? {
        guard count > 0, let chunk = AVAudioPCMBuffer(pcmFormat: fifo.format, frameCapacity: count) else { return nil }
        Self.copy(fifo, from: 0, count: count, to: chunk, at: 0)
        chunk.frameLength = count
        let rest = fifo.frameLength - count
        Self.copy(fifo, from: count, count: rest, to: fifo, at: 0)
        fifo.frameLength = rest
        return chunk
    }

    /// Frames from one PCM buffer into another of the same format, any layout.
    private static func copy(_ source: AVAudioPCMBuffer, from start: AVAudioFrameCount, count: AVAudioFrameCount,
                             to target: AVAudioPCMBuffer, at offset: AVAudioFrameCount) {
        guard count > 0 else { return }
        let bytes = Int(source.format.streamDescription.pointee.mBytesPerFrame)
        let from = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let to = UnsafeMutableAudioBufferListPointer(target.mutableAudioBufferList)
        for i in 0 ..< min(from.count, to.count) {
            guard let src = from[i].mData, let dst = to[i].mData else { continue }
            memmove(dst + Int(offset) * bytes, src + Int(start) * bytes, Int(count) * bytes)
        }
    }

    /// The converter's input block runs synchronously inside `convert`.
    private struct Source: @unchecked Sendable {
        let resampler: Resampler
        init(_ resampler: Resampler) { self.resampler = resampler }
    }
}

/// The audio thread's side of a recording: converts, writes, measures. The
/// lock guards the file and the count between the tap and the main actor.
private final class Sink: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var written: Int64 = 0
    private let onBuffer: @Sendable (AVAudioPCMBuffer, Float) -> Void
    private var converter: Resampler?

    init(file: AVAudioFile, onBuffer: @escaping @Sendable (AVAudioPCMBuffer, Float) -> Void) {
        self.file = file
        self.onBuffer = onBuffer
    }

    var frames: Int64 { lock.withLock { written } }

    /// A new input format brings a new converter; the take goes on in the same file.
    func use(_ resampler: Resampler) { lock.withLock { converter = resampler } }

    func write(_ buffer: AVAudioPCMBuffer) {
        let converted: AVAudioPCMBuffer? = lock.withLock {
            guard let file, let out = converter?.convert(buffer), out.frameLength > 0 else { return nil }
            do {
                try file.write(from: out)
                written += Int64(out.frameLength)
                return out
            } catch {
                recorderLog.error("write failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        guard let converted else { return }
        onBuffer(converted, Self.level(converted))
    }

    /// Releasing the AVAudioFile closes it.
    func close() -> Int64 {
        lock.withLock {
            file = nil
            return written
        }
    }

    /// RMS in dBFS, −60…0 mapped to 0…1, for the level bars.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.int16ChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0 ..< Int(buffer.frameLength) {
            let s = Float(samples[i]) / 32768
            sum += s * s
        }
        let db = 10 * log10(max(sum / Float(buffer.frameLength), 1e-10))
        return min(1, max(0, (db + 60) / 60))
    }
}

/// CXCallObserver for the stop reason (§5.3) and the log: outgoing,
/// connected, on hold, ended, and the UUID's last 4 characters (§3.4).
private final class CallWatcher: NSObject, CXCallObserverDelegate, @unchecked Sendable {
    private let observer = CXCallObserver()

    override init() {
        super.init()
        observer.setDelegate(self, queue: nil)
    }

    var hasActiveCall: Bool { observer.calls.contains { !$0.hasEnded } }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        recorderLog.info("call …\(call.uuid.uuidString.suffix(4), privacy: .public) outgoing=\(call.isOutgoing) connected=\(call.hasConnected) onHold=\(call.isOnHold) ended=\(call.hasEnded)")
    }
}

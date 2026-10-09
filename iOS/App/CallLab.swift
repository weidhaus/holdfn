#if CALL_LAB
import AVFoundation
import CallKit
import SwiftUI
import UIKit

// The Call Lab (§3.4): compiled only into `scripts/ios-release.sh --lab`
// builds (CALL_LAB), for internal testers; Settings › About › Call Lab. It
// runs the two tests that can change a decision, C-4 (Meet in Safari) and
// C-6 (merge probe), with the recorder's own session code, and logs
// everything the app receives as JSON Lines, one event per line with a
// millisecond timestamp, beside the recording's CAF.

struct CallLabView: View {
    @State private var lab = CallLab()

    var body: some View {
        Form {
            Section {
                Picker("Case", selection: $lab.test) {
                    ForEach(CallLab.Test.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(lab.recording)
            } header: {
                Text("Case")
            } footer: {
                Text(lab.test.steps).foregroundStyle(Studio.textSecondary)
            }

            if lab.test == .meet {
                Section("Options") {
                    Toggle("Mix with others", isOn: $lab.mixWithOthers)
                        // The system's green, as Settings: no white knob on Ocean ink (§2).
                        .tint(.green)
                        .disabled(lab.recording)
                }
            }

            Section("Now") {
                LabeledContent("Session", value: lab.session)
                LabeledContent("Input", value: lab.input)
                LabeledContent("Level") { Text(lab.level).monospacedDigit() }
                LabeledContent("Calls", value: lab.calls)
                HStack(spacing: Studio.Space.m) {
                    Button { lab.record() } label: { Label("Record", systemImage: "record.circle") }
                        .disabled(lab.recording)
                    Button { lab.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                        .disabled(!lab.recording)
                }
                // Neutral, as every command: no Ocean fills (§2).
                .buttonStyle(.bordered)
                .tint(Studio.textPrimary)
            }

            Section {
                ForEach(lab.lines.suffix(300)) { line in
                    Text(line.text)
                        .font(.caption.monospaced())
                        .foregroundStyle(Studio.textPrimary)
                        .textSelection(.enabled)
                }
                ShareLink(items: lab.files) {
                    Label("Share Log and Audio", systemImage: "square.and.arrow.up")
                }
            } header: {
                Text("Log")
            } footer: {
                Text("Newest last. Shared as JSON Lines with the recording's CAF.").foregroundStyle(Studio.textSecondary)
            }
        }
        .navigationTitle("Call Lab")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { lab.close() }
    }
}

@MainActor @Observable
final class CallLab {
    enum Test: String, CaseIterable, Identifiable {
        case meet = "C-4 Meet in Safari"
        case merge = "C-6 Merge probe"

        var id: Self { self }

        /// §3.4's steps.
        var steps: String {
            switch self {
            case .meet:
                "Record; join a Meet call in Safari from a second device; talk 30 s on speaker; leave. Repeat with Mix with others on."
            case .merge:
                "Only while D4 is weighed. Call the second phone; Add Call; dial a third number; Merge; hang up."
            }
        }
    }

    struct Line: Identifiable {
        let id: Int
        let text: String
    }

    var test = Test.meet
    var mixWithOthers = false
    private(set) var recording = false
    /// "active", "inactive", or the last error, e.g. "'!pri' 561017449".
    private(set) var session = "inactive"
    private(set) var input = ""
    /// Per second, from the input tap.
    private(set) var level = "—"
    /// "1 · connected · not on hold", from CXCallObserver.
    private(set) var calls = "None"
    private(set) var lines: [Line] = []
    private(set) var audio: URL?
    let log: URL

    var files: [URL] { [log] + (audio.map { [$0] } ?? []) }

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let meter = Meter()
    @ObservationIgnored private let callObserver = CXCallObserver()
    @ObservationIgnored private var callDelegate: CallDelegate?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var handle: FileHandle?

    init() {
        folder = URL.cachesDirectory.appending(path: "Call Lab", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        log = folder.appending(path: "\(Self.stamp.string(from: .now)).jsonl")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        handle = try? FileHandle(forWritingTo: log)

        recorder.onInterruption = { [weak self] reason, frames in self?.ended("stopped by interruption, \(reason.rawValue)", frames) }
        let delegate = CallDelegate { [weak self] call in self?.callChanged(call) }
        callObserver.setDelegate(delegate, queue: nil)
        callDelegate = delegate
        observe()
        input = Self.currentInput
        updateCalls()
        write("lab", ["state": "opened", "input": input, "calls": calls])
    }

    // MARK: Record and Stop

    func record() {
        guard !recording else { return }
        let url = folder.appending(path: "\(Self.stamp.string(from: .now)).caf")
        let mixes = test == .meet && mixWithOthers
        recorder.mixesWithOthers = mixes
        let options = ["case": test.rawValue, "category": mixes ? "playAndRecord+mixWithOthers" : "record"]
        do {
            try recorder.start(writingTo: url) { [meter] buffer, _ in meter.add(buffer) }
        } catch {
            if let failed = recorder.activationError {
                write("activate", options.merging(["error": Recorder.describe(failed)]) { $1 })
            } else {
                write("activate", options.merging(["result": "ok"]) { $1 })
                write("engine", ["state": "failed", "error": Recorder.describe(error)])
            }
            session = Recorder.code(recorder.activationError ?? error)
            return
        }
        write("activate", options.merging(["result": "ok"]) { $1 })
        write("engine", ["state": "started", "input": recorder.inputName])
        audio = url
        recording = true
        session = "active"
        input = recorder.inputName
        _ = meter.take()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    func stop() {
        guard recording else { return }
        ended("stopped", recorder.stop())
    }

    /// The screen closed: stop and stop listening.
    func close() {
        stop()
        write("lab", ["state": "closed"])
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        try? handle?.close()
        handle = nil
    }

    private func ended(_ how: String, _ frames: Int64) {
        ticker?.cancel()
        ticker = nil
        tick()
        recording = false
        session = how == "stopped" ? "inactive" : how
        write("engine", ["state": how, "frames": "\(frames)"])
    }

    /// Every second while recording: RMS in dBFS and the frames received.
    private func tick() {
        let (frames, dbfs) = meter.take()
        level = dbfs.map { "\(Int($0.rounded())) dBFS".replacingOccurrences(of: "-", with: "−") } ?? "no frames"
        write("rms", ["dbfs": dbfs.map { String(format: "%.1f", $0) } ?? "-inf", "frames": "\(frames)"])
    }

    // MARK: What the app receives

    private func observe() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        func on(_ name: Notification.Name, _ object: AnyObject? = nil,
                _ fields: @escaping @Sendable (Notification) -> (String, [String: String])) {
            observers.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                let (event, values) = fields(note)
                MainActor.assumeIsolated { self?.received(event, values) }
            })
        }

        on(AVAudioSession.interruptionNotification, session) { note in
            let info = note.userInfo ?? [:]
            let type = (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let reason = (info[AVAudioSessionInterruptionReasonKey] as? UInt).flatMap(AVAudioSession.InterruptionReason.init)
            let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init)
            return ("interruption", [
                "type": type == .began ? "began" : type == .ended ? "ended" : "-",
                "reason": reason.map(Self.name) ?? "-",
                "options": options.map { "\($0.rawValue)" } ?? "-",
                "shouldResume": options.map { $0.contains(.shouldResume) ? "yes" : "no" } ?? "-",
            ])
        }
        if #available(iOS 27.0, *) {
            on(AVAudioSession.didBecomeInactiveNotification, session) { note in
                let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
                return ("inactive", [
                    "source": context.map { $0.source == .system ? "system" : "app" } ?? "-",
                    "reason": context?.interruptionContext.map { Self.name($0.reason) } ?? "-",
                ])
            }
            on(AVAudioSession.resumptionRecommendationNotification, session) { note in
                let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                return ("resumption", ["recommendation": context.map { $0.recommendation == .shouldResume ? "resume" : "don't resume" } ?? "-"])
            }
        }
        on(AVAudioSession.routeChangeNotification, session) { note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            return ("route", ["reason": reason.map(Self.name) ?? "-", "input": Self.currentInput])
        }
        on(AVAudioSession.mediaServicesWereResetNotification, session) { _ in ("mediaServicesReset", [:]) }
        on(.AVAudioEngineConfigurationChange) { _ in ("engine", ["state": "configurationChange", "input": Self.currentInput]) }
        on(UIApplication.didEnterBackgroundNotification) { _ in ("app", ["state": "background"]) }
        on(UIApplication.willEnterForegroundNotification) { _ in ("app", ["state": "foreground"]) }
    }

    private func received(_ event: String, _ fields: [String: String]) {
        write(event, fields)
        if let now = fields["input"] { input = now }
    }

    private func callChanged(_ call: CallChange) {
        write("call", [
            "id": call.id,
            "outgoing": "\(call.outgoing)",
            "connected": "\(call.connected)",
            "onHold": "\(call.onHold)",
            "ended": "\(call.ended)",
        ])
        updateCalls()
    }

    private func updateCalls() {
        let live = callObserver.calls.filter { !$0.hasEnded }
        calls = live.isEmpty ? "None" : "\(live.count) · " + live.map {
            "\($0.hasConnected ? "connected" : $0.isOutgoing ? "dialling" : "ringing") · \($0.isOnHold ? "on hold" : "not on hold")"
        }.joined(separator: "; ")
    }

    // MARK: The log

    /// One JSON line with a millisecond timestamp, and the same on screen.
    private func write(_ event: String, _ fields: [String: String] = [:]) {
        let now = Date.now
        var object = fields
        object["t"] = now.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        object["event"] = event
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) {
            try? handle?.write(contentsOf: data + Data("\n".utf8))
        }
        let detail = fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        lines.append(Line(id: lines.count, text: "\(Self.clock.string(from: now))  \(event)  \(detail)"))
    }

    nonisolated private static var currentInput: String {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "none"
    }

    nonisolated private static func name(_ reason: AVAudioSession.InterruptionReason) -> String {
        switch reason {
        case .default: "default"
        case .builtInMicMuted: "builtInMicMuted"
        case .routeDisconnected: "routeDisconnected"
        default: "\(reason.rawValue)"
        }
    }

    nonisolated private static func name(_ reason: AVAudioSession.RouteChangeReason) -> String {
        switch reason {
        case .newDeviceAvailable: "newDeviceAvailable"
        case .oldDeviceUnavailable: "oldDeviceUnavailable"
        case .categoryChange: "categoryChange"
        case .override: "override"
        case .wakeFromSleep: "wakeFromSleep"
        case .noSuitableRouteForCategory: "noSuitableRouteForCategory"
        case .routeConfigurationChange: "routeConfigurationChange"
        default: "\(reason.rawValue)"
        }
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd-HHmmss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}

/// The audio thread's RMS, summed until the next second's `take`.
private final class Meter: @unchecked Sendable {
    private let lock = NSLock()
    private var frames = 0
    private var squares: Double = 0

    func add(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.int16ChannelData?[0] else { return }
        var sum: Double = 0
        for i in 0 ..< Int(buffer.frameLength) {
            let s = Double(samples[i]) / 32768
            sum += s * s
        }
        lock.withLock {
            frames += Int(buffer.frameLength)
            squares += sum
        }
    }

    /// Frames since the last call, and their RMS in dBFS (nil without frames).
    func take() -> (Int, Double?) {
        lock.withLock {
            defer { frames = 0; squares = 0 }
            return (frames, frames > 0 ? 10 * log10(max(squares / Double(frames), 1e-12)) : nil)
        }
    }
}

/// What CXCallObserver said about one call.
private struct CallChange: Sendable {
    let id: String
    let outgoing, connected, onHold, ended: Bool
}

/// CXCallObserver's delegate, on the main queue.
private final class CallDelegate: NSObject, CXCallObserverDelegate {
    let changed: @MainActor @Sendable (CallChange) -> Void

    init(_ changed: @escaping @MainActor @Sendable (CallChange) -> Void) {
        self.changed = changed
    }

    func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let change = CallChange(id: String(call.uuid.uuidString.suffix(4)), outgoing: call.isOutgoing,
                                connected: call.hasConnected, onHold: call.isOnHold, ended: call.hasEnded)
        let changed = changed
        MainActor.assumeIsolated { changed(change) }
    }
}
#endif

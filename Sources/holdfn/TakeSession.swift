import AVFoundation
import AppKit
import Foundation

/// One dictation take, from the key going down to the transcript landing in the
/// frontmost app.
///
/// Lifted out of `Run.runMain`, which carried the whole pipeline inline as a set
/// of closures over shared locals. This is the part of startup with real
/// branching in it — the empty-capture diagnosis, the dead-device warning, the
/// transcribe-and-inject tail — and it owns state that outlives a single take,
/// which is what made it awkward to read in place.
///
/// `@MainActor` states what was already true: each of those closures was formed
/// inside `runMain` and so inherited its isolation. The `assumeIsolated` hops
/// they used to carry were therefore no-ops, and are gone. The hops that cross a
/// turn boundary rather than just an isolation one — the `Task`s below — are
/// kept, because when they run is load-bearing.
@MainActor
final class TakeSession {
    /// What a take is allowed to do. Resolved once at startup, so no take
    /// re-reads a flag or the licence; the settings in `Live` are re-read
    /// from the config file at each take.
    struct Options {
        let pro: Bool
        let wantPreview: Bool
        let phraseText: String
        let wantStopPhrase: Bool
        let keepFillers: Bool
        let dumpWav: Bool
        let logTranscripts: Bool
        let useClipboard: Bool
        let useRecall: Bool
    }

    private let capture: AudioCapture
    private let transcribers: TranscriberHolder
    private let menuBar: MenuBarController
    private let overlay: RecordingOverlay?
    /// Shows the live words when Live preview is on, and is what hears the
    /// stop phrase — so it runs for either.
    private let preview = StreamingPreview()
    private var previewRunning = false
    private var vocabulary = VocabularyFile()
    private let options: Options

    /// What the launch settings were, and what the file alone said then: the
    /// difference is what command-line flags set. See `Live.resolve`.
    private let launchLive: Live
    private let fileAtLaunch: Live
    /// This take's settings, resolved when its key went down.
    private var live: Live
    /// Where the text would have gone when the key went down.
    private var focus: FocusTarget?
    /// The push-to-talk key, as the pill names it.
    private var key = "Fn"
    private weak var monitor: HotkeyMonitor?

    /// When the current press began, on the uptime clock — sleep and clock
    /// changes must not count as time the key was held. The held duration is
    /// what separates "too quick a tap for the mic to spin up" from "the device
    /// delivered nothing".
    private var pressBegan: TimeInterval = 0

    /// Consecutive failed takes, reset by the first one that produces text. A
    /// device that is present but delivering nothing — a docked DECT headset, a
    /// muted interface — passes every permission check and lets takes run for
    /// as long as you can hold the key. Tracking it per streak is what lets the
    /// person be told once, loudly, instead of watching nothing appear.
    private var failureStreak = 0

    /// The hands-free hint has been shown this run. Once is a lesson; every
    /// long take would be nagging.
    private var taughtHandsFree = false

    /// Shorter than this is an accidental tap — the push-to-talk key is also a
    /// typing modifier — and no reason to post anything.
    nonisolated static let shortestReportable: Double = 0.75

    /// Which take the menu bar and overlay belong to. A transcription outlives
    /// its take — hold the key again while the last one is still transcribing —
    /// so a completion may only put them back to idle if no take has begun
    /// since. Nonisolated, so `selftest` can drive it.
    struct Generation {
        private(set) var current = 0
        mutating func advance() { current += 1 }
        func isCurrent(_ take: Int) -> Bool { take == current }
    }

    private var generation = Generation()
    private let health: Health

    init(
        capture: AudioCapture,
        transcribers: TranscriberHolder,
        menuBar: MenuBarController,
        overlay: RecordingOverlay?,
        options: Options,
        health: Health
    ) {
        self.capture = capture
        self.transcribers = transcribers
        self.menuBar = menuBar
        self.overlay = overlay
        self.options = options
        self.health = health
        fileAtLaunch = Live.fromFile(pro: options.pro)
        // The overlay has no flag to pin besides --no-overlay, which leaves it
        // nil: it follows the file.
        launchLive = Live(
            preview: options.wantPreview, keepFillers: options.keepFillers,
            stopPhrase: options.wantStopPhrase ? options.phraseText : nil,
            clipboard: options.useClipboard, overlay: fileAtLaunch.overlay)
        live = launchLive
        if options.pro { refreshVocabulary() }
        // Off means no transcript on disk — including the one an earlier run
        // left, which Copy Last Transcript would otherwise still hand out.
        if !options.useRecall { try? TranscriptRecall.clear() }
    }

    /// The settings that may change between takes, re-read from the config
    /// file each time the key goes down, so the hub's switches apply to the
    /// next take instead of the next launch.
    struct Live: Equatable {
        var preview: Bool
        var keepFillers: Bool
        /// nil when there is no spoken stop.
        var stopPhrase: String?
        /// Also leave each typed transcript on the clipboard. A take that
        /// could not be typed is copied either way.
        var clipboard: Bool
        var overlay: Bool

        /// The file alone, by the rules `run` applies at launch.
        static func fromFile(pro: Bool) -> Live {
            return Live(
                preview: pro && (Config.bool("preview") ?? true),
                keepFillers: !pro || (Config.bool("keep_fillers") ?? false),
                // The same rule `run` applies at launch, or a phrase read
                // differently here would look like a flag and stay pinned.
                stopPhrase: pro ? Config.stopPhrase() : nil,
                clipboard: Config.bool("clipboard") ?? false,
                overlay: Config.bool("overlay") ?? true)
        }

        /// Each setting follows the file — unless a command-line flag set it,
        /// which shows at launch as a value the file alone would not have
        /// given. A flag is a decision for the whole run.
        static func resolve(launch: Live, fileAtLaunch: Live, fileNow: Live) -> Live {
            func pick<T: Equatable>(_ key: KeyPath<Live, T>) -> T {
                launch[keyPath: key] != fileAtLaunch[keyPath: key] ? launch[keyPath: key] : fileNow[keyPath: key]
            }
            return Live(
                preview: pick(\.preview), keepFillers: pick(\.keepFillers), stopPhrase: pick(\.stopPhrase),
                clipboard: pick(\.clipboard), overlay: pick(\.overlay))
        }
    }

    /// The key went down: open the mic, and on Pro start the live preview —
    /// which is also what listens for the spoken stop phrase.
    func begin(monitor: HotkeyMonitor) {
        do {
            pressBegan = ProcessInfo.processInfo.systemUptime
            self.monitor = monitor
            live = Live.resolve(launch: launchLive, fileAtLaunch: fileAtLaunch, fileNow: .fromFile(pro: options.pro))
            try capture.start()
            generation.advance()
            focus = FocusTarget.current()
            key = Self.keyName(monitor.hotkey)
            FileHandle.standardError.write(Data("● recording\n".utf8))
            present(.recording(key: key))
            menuBar.setRecording(true)
            watchLiveness(take: generation.current)
            teachHandsFree(take: generation.current)
            if options.pro { refreshVocabulary() }
            if live.preview { startPreview() }
        } catch {
            FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
            takeFailed(.captureFailed("\(error)"), device: capture.deviceName)
        }
    }

    /// The take locked open (sticky hold): the pill says so, and names the
    /// stop phrase. With Live preview off the preview starts now, because it
    /// is what hears that phrase — turning the words off must not quietly
    /// turn spoken stopping off with them.
    func enterHandsFree() {
        guard capture.isRecording else { return }
        present(.handsFree(key: key, stopPhrase: live.stopPhrase))
        if live.stopPhrase != nil { startPreview() }
    }

    private func startPreview() {
        guard !previewRunning else { return }
        previewRunning = true
        let take = generation.current
        let phrase = live.stopPhrase.flatMap(StopPhrase.init)
        // Bound out of `self` first: the snapshot closure is `@Sendable`, so
        // it must not close over this (main-actor, non-Sendable) session.
        let capture = self.capture
        preview.start(
            snapshot: { capture.snapshot() }, transcriber: transcribers.current
        ) { [weak self] text in
            guard let self, generation.isCurrent(take) else { return }
            if live.preview { overlay?.pushLiveText(polish(text)) }
            guard let phrase, phrase.matchesTail(of: text) else { return }
            // Deferred to a later main-actor turn on purpose: finishing a
            // take stops the preview, and this is the preview calling us.
            Task { @MainActor in
                guard let monitor = self.monitor, monitor.isLocked else { return }
                FileHandle.standardError.write(Data("stop phrase heard — finishing take\n".utf8))
                monitor.endLock()
                self.finish()
            }
        }
    }

    private func refreshVocabulary() {
        guard vocabulary.refresh() else { return }
        let count = vocabulary.corrector?.count ?? 0
        FileHandle.standardError.write(Data(
            "vocabulary: \(count) term(s) from \(VocabularyCorrector.resolvedURL.path)\n".utf8))
    }

    /// The pill, when it is switched on; VoiceOver and the take's stage
    /// either way. A last word goes on its own after `lingers`.
    private func present(_ state: RecordingOverlay.State) {
        if live.overlay, let overlay {
            if let seconds = state.lingers { overlay.flash(state, for: seconds) } else { overlay.show(state) }
        }
        if let spoken = state.spoken { RecordingOverlay.announce(spoken) }
        if let stage = state.stage { post(stage) }
    }

    /// For the welcome window's Try It step. Every take that reaches
    /// listening ends in exactly one of typed, copied or failed — a take
    /// that ends quietly, with no pill to say so, ends in failed.
    private func post(_ stage: TakeStage) {
        NotificationCenter.default.post(name: .takeStageChanged, object: nil, userInfo: ["stage": stage.rawValue])
    }

    /// A take that ends with nothing to say: the pill goes quietly.
    private func endQuietly() {
        overlay?.hide()
        post(.failed)
    }

    /// After this long holding the key, the pill says the take can be
    /// locked open, once a run.
    nonisolated static let teachAfter: Double = 6

    /// The hint, or nil when there is nothing to teach: no latch (sticky
    /// hold off, or not Pro or trial), already locked, or already taught.
    nonisolated static func handsFreeHint(latch: LatchKey?, locked: Bool, taught: Bool) -> String? {
        guard let latch, !locked, !taught else { return nil }
        return "tap \(latch.label) to go hands-free"
    }

    private func teachHandsFree(take: Int) {
        guard !taughtHandsFree, monitor?.latch != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.teachAfter), clock: .suspending)
            guard let self, generation.isCurrent(take), capture.isRecording, live.overlay, let overlay,
                let hint = Self.handsFreeHint(
                    latch: monitor?.latch, locked: monitor?.isLocked ?? true, taught: taughtHandsFree)
            else { return }
            taughtHandsFree = true
            overlay.showHint(hint)
        }
    }

    /// "fn" → "Fn", "right-option" → "Right Option": the key as the menu
    /// names it, so the pill and the menu never disagree.
    nonisolated static func keyName(_ hotkey: Hotkey) -> String {
        hotkey.label
    }

    /// Two looks at the take while the key is still held. At 0.6 s a mic that
    /// has sent nothing gets one reopen; at 1.5 s one that still has not, or
    /// has sent only exact zeros, is named in the pill — while there is still
    /// time to let go and fix it, rather than after the whole thing was spoken.
    /// Not in the seconds after wake, when the HAL is still settling. On the
    /// suspending clock, so a lid closed mid-take does not count.
    private func watchLiveness(take: Int) {
        for (delay, last) in [(0.6, false), (1.5, true)] {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay), clock: .suspending)
                self?.checkLiveness(take: take, last: last)
            }
        }
    }

    private func checkLiveness(take: Int, last: Bool) {
        guard generation.isCurrent(take), capture.isRecording, !capture.inWakeGrace else { return }
        let liveness = AudioCapture.liveness(capture.takeSignal)
        guard last else {
            if liveness == .noBuffers { capture.reopenForLiveness() }
            return
        }
        guard liveness != .ok || capture.takeProblem != nil else { return }
        let device = capture.deviceName
        logStamped("  ⚠ \(device) is sending no signal 1.5s into the take (\(liveness))")
        overlay?.showWarning("No signal from \(device)")
    }

    /// Single exit path for a take, shared by the fn edge and the spoken stop
    /// phrase.
    func finish() {
        preview.stop()
        previewRunning = false
        guard capture.isRecording else { return }
        let samples = capture.stop()
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        let rms = computeRMS(samples)
        let signal = capture.takeSignal
        FileHandle.standardError.write(Data(
            String(format: "○ captured %.2fs · rms %.3f · peak %.3f\n", seconds, rms, signal.peak).utf8
        ))
        dumpIfRequested(samples)
        let held = ProcessInfo.processInfo.systemUptime - pressBegan
        let outcome = Self.classify(signal: signal, seconds: seconds, held: held)
        let device = capture.deviceName
        let standIn = capture.noteTake(outcome.verdict)
        switch outcome {
        case .tap:
            FileHandle.standardError.write(Data("  a short hold with nothing said — not a take, nothing to report\n".utf8))
            // Zeros are no reason to keep the unit warm for the next take.
            if AudioCapture.liveness(signal) != .ok { capture.shutdown() }
            endQuietly()
            menuBar.setRecording(false)
        case .failed(let failure):
            menuBar.setRecording(false)
            // A unit that delivered zeros is not worth keeping warm for the
            // next take: reopen it fresh.
            capture.shutdown()
            takeFailed(failure, device: device, standIn: standIn)
        case .transcribe(let realAudio):
            // First run downloads the model, which can take minutes: say so,
            // rather than "Transcribing" for all of them.
            present(transcribers.current.isReady ? .transcribing : .waitingForModel)
            menuBar.setTranscribing()
            // Audio arrived, but the input fell over part-way and could not be
            // brought back: transcribe what there is, and say what happened.
            if let problem = capture.takeProblem { takeFailed(.unstable(problem), device: device, inPill: false) }
            transcribe(samples, seconds: seconds, realAudio: realAudio, device: device)
        }
    }

    /// Why a take produced no text, for the person rather than the log.
    enum TakeFailure: Equatable {
        /// The device delivered nothing at all.
        case noBuffers
        /// It delivered buffers of exact 0.0: no device noise floor does that.
        case noSignal
        /// Real signal, but below the noise floor of a working microphone.
        case silence(peak: Float)
        /// The input kept reconfiguring, or would not reopen after it did.
        case unstable(String)
        case nothingRecognised(seconds: Double)
        /// The error, for the log only.
        case transcriptionFailed(String)
        /// The error, for the log only.
        case captureFailed(String)
    }

    enum Outcome: Equatable {
        /// A hold too short to be a take that carried nothing: an accidental
        /// tap, or a "never mind". Hidden quietly, never reported.
        case tap
        case failed(TakeFailure)
        /// Worth transcribing. `realAudio` is whether it carried signal above
        /// the noise floor — only then is an empty transcript news.
        case transcribe(realAudio: Bool)

        /// What the take says about the device it ran on.
        var verdict: AudioCapture.TakeVerdict {
            switch self {
            case .failed(.noBuffers), .failed(.noSignal): return .dead
            case .transcribe(realAudio: true): return .worked
            default: return .inconclusive
            }
        }
    }

    /// Under this, a hold that carried nothing is a tap or a change of mind,
    /// not a failed take. The push-to-talk key is also a typing modifier, and
    /// pressing it, thinking better of it and letting go is ordinary use: it
    /// used to raise an urgent "heard nothing" alert.
    nonisolated static let shortestHold: Double = 1.0

    /// Pure, so `selftest` can drive it.
    nonisolated static func classify(
        signal: AudioCapture.TakeSignal, seconds: Double, held: Double
    ) -> Outcome {
        let liveness = AudioCapture.liveness(signal)
        let level = MicLevel.of(peak: signal.peak)
        if held < shortestHold, liveness != .ok || level == .silent { return .tap }
        switch liveness {
        case .noBuffers: return .failed(.noBuffers)
        case .noSignal: return .failed(.noSignal)
        case .ok: break
        }
        if seconds >= shortestReportable, level == .silent {
            return .failed(.silence(peak: signal.peak))
        }
        return .transcribe(realAudio: level != .silent)
    }

    /// What to tell the person. Always about the device, never "you were
    /// silent": a person who spoke into a dead mic knows they spoke. No error
    /// text and no measurements — those are in the log.
    nonisolated static func message(
        for failure: TakeFailure, device: String, micGranted: Bool, standIn: String? = nil
    ) -> (title: String, body: String) {
        let next = standIn.map { " The next take uses \($0)." } ?? ""
        let permission =
            "Microphone access is off for HoldFn — System Settings → Privacy & Security → Microphone."
        switch failure {
        case .noBuffers:
            return ("HoldFn heard nothing",
                (micGranted ? "\(device) is sending no audio. Check that it is connected and switched on." : permission) + next)
        case .noSignal:
            return ("HoldFn heard nothing",
                (micGranted
                    ? "\(device) is sending no signal — a headset that is off, asleep or muted behind its dongle, or a muted input."
                    : permission) + next)
        case .silence:
            return ("HoldFn heard only silence",
                "\(device) picked up nothing but silence. Is the microphone on and unmuted?")
        case .unstable:
            return ("HoldFn lost the microphone",
                "\(device) dropped out during the take. What it heard before that is still typed; say the rest again.")
        case .nothingRecognised:
            return ("HoldFn caught no words",
                "There was sound from \(device), but nothing recognisable. Speak closer, or check the input level.")
        case .transcriptionFailed:
            return ("HoldFn couldn’t transcribe that take",
                "The speech model stopped with an error. Try again; if it keeps happening, choose another model in the HoldFn menu.")
        case .captureFailed:
            return ("HoldFn couldn’t open the microphone",
                "\(device) would not start. Check that it is connected, or choose another microphone in the HoldFn menu.")
        }
    }

    /// The pill's one line for a failed take: what happened, and that nothing
    /// was typed.
    nonisolated static func pillLine(for failure: TakeFailure, device: String, micGranted: Bool) -> String {
        switch failure {
        case .noBuffers where !micGranted, .noSignal where !micGranted: return "Microphone access is off · nothing typed"
        case .noBuffers: return "No audio from \(device) · nothing typed"
        case .noSignal: return "No signal from \(device) · nothing typed"
        case .silence: return "Only silence from \(device) · nothing typed"
        case .unstable: return "\(device) dropped out"
        case .nothingRecognised: return "No words recognised · nothing typed"
        case .transcriptionFailed: return "Couldn’t transcribe · nothing typed"
        case .captureFailed: return "Couldn’t open \(device) · nothing typed"
        }
    }

    /// The one way a failed take reaches the person: logged, in the pill for
    /// a moment, named in the menu, and alerted through `Health`, whose policy
    /// decides when. `inPill` is false when a newer take owns the pill.
    private func takeFailed(
        _ failure: TakeFailure, device: String, standIn: AudioDevices.Device? = nil, inPill: Bool = true
    ) {
        failureStreak += 1
        // Re-read every time: a missing grant delivers zeros, not an error, so
        // the permission is a suspect for every silent take.
        let granted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let message = Self.message(for: failure, device: device, micGranted: granted, standIn: standIn?.name)
        logStamped("  ✗ \(failure) — \(message.title): \(message.body)")
        switch failure {
        case .noBuffers, .noSignal, .silence: menuBar.setMicSilence(device)
        default: break
        }
        if inPill { present(.failed(Self.pillLine(for: failure, device: device, micGranted: granted))) }
        // Health alerts once per streak and keeps it in the menu until a take
        // works. A stand-in device is news even mid-streak, so it has its own.
        if Self.reportsToHealth(failure, streak: failureStreak) {
            health.report("take.failed", message.title, title: message.title, detail: message.body)
        }
        if failureStreak > 1, let standIn {
            health.report("take.standIn", "Next take uses \(standIn.name)", title: message.title, detail: message.body)
        }
    }

    /// Whether a failed take goes to Health — the menu, a notification, the
    /// phone — now. `streak` counts the failed takes in a row, this one
    /// included. A silent or wordless take is most often a "never mind" held
    /// a moment too long, so alone it is only the pill's news; a second in a
    /// row is not chance. A device that delivered nothing, or would not open,
    /// is news at once. Pure, so `selftest` can drive it.
    nonisolated static func reportsToHealth(_ failure: TakeFailure, streak: Int) -> Bool {
        switch failure {
        case .silence, .nothingRecognised: return streak >= 2
        case .noBuffers, .noSignal, .captureFailed, .unstable, .transcriptionFailed: return true
        }
    }

    /// `--dump-wav`, for inspecting what the microphone actually delivered.
    private func dumpIfRequested(_ samples: [Float]) {
        guard options.dumpWav, !samples.isEmpty else { return }
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/holdfn", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("last-capture.wav").path
        do {
            try WAVWriter.write(samples: samples, sampleRate: 16_000, to: path)
            FileHandle.standardError.write(Data("  wrote \(path)\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("  wav write failed: \(error)\n".utf8))
        }
    }

    /// Transcribe, then put the text where the take began.
    private func transcribe(_ samples: [Float], seconds: Double, realAudio: Bool, device: String) {
        let take = generation.current
        let reportable = realAudio && seconds >= Self.shortestReportable
        // This take's, not whatever a take begun meanwhile set.
        let focus = self.focus
        let live = self.live
        Task {
            let started = Date()
            do {
                let raw = try await transcribers.current.transcribe(samples)
                var draft = raw
                if let phrase = live.stopPhrase.flatMap(StopPhrase.init) { draft = phrase.strip(from: draft) }
                let text = polish(draft, keepFillers: live.keepFillers)
                let elapsed = Date().timeIntervalSince(started)
                FileHandle.standardError.write(Data(
                    options.logTranscripts
                        ? String(format: "→ %.2fs · %@\n", elapsed, text).utf8
                        : String(format: "→ %.2fs · %d chars\n", elapsed, text.count).utf8
                ))
                let current = generation.isCurrent(take)
                // The model heard nothing in real audio. Checked on the raw
                // output: a take that was only the stop phrase, or only
                // fillers, did produce words.
                if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if reportable {
                        takeFailed(.nothingRecognised(seconds: seconds), device: device, inPill: current)
                    } else if current {
                        endQuietly()
                    }
                    if current { menuBar.setRecording(false) }
                    return
                }
                if options.useRecall { TranscriptRecall.save(text) }
                failureStreak = 0
                health.clear("take.failed", resolved: "dictation is working again")
                health.clear("take.standIn")
                let delivery = text.isEmpty ? .typed : deliver(text, focus: focus, keepCopy: live.clipboard)
                if !text.isEmpty { LastTake.outcome = delivery.outcome }
                guard generation.isCurrent(take) else { return }
                menuBar.setRecording(false)
                if let pill = delivery.pill {
                    present(pill)
                } else {
                    overlay?.hide()
                    // Words heard, but none left to type — only the stop
                    // phrase, or only fillers: Try It must not say "Typed".
                    post(text.isEmpty ? .failed : .typed)
                }
            } catch {
                FileHandle.standardError.write(Data("transcription failed: \(error)\n".utf8))
                let current = generation.isCurrent(take)
                if reportable {
                    takeFailed(.transcriptionFailed("\(error)"), device: device, inPill: current)
                } else if current {
                    endQuietly()
                }
                if current { menuBar.setRecording(false) }
            }
        }
    }

    /// Where a transcript went. Never "inserted": a posted key event has no
    /// receipt, so `typed` only means nothing stopped it here.
    enum Delivery: Equatable {
        case typed
        /// Secure input is on, so typing would be silently dropped.
        case blocked(holder: String, copied: Bool)
        /// Focus is no longer where the take began.
        case focusMoved(copied: Bool)
        /// The key events could not be posted.
        case failed(copied: Bool)
        /// Accessibility says no text field has focus: keystrokes there
        /// could fire single-key shortcuts instead of becoming text.
        case notEditable(copied: Bool)

        /// What the pill says, if anything. "⌘V" only when the copy landed.
        var pill: RecordingOverlay.State? {
            switch self {
            case .typed: return nil
            case .notEditable(let copied):
                return copied ? .ready("Transcript ready · ⌘V") : .failed("No text field · nothing typed")
            case .blocked(let holder, let copied):
                return copied
                    ? .ready("\(holder) is blocking typing · copied, ⌘V")
                    : .failed("\(holder) is blocking typing · nothing typed")
            case .focusMoved(let copied):
                return copied ? .ready("Transcript ready · ⌘V") : .failed("Focus moved · nothing typed")
            case .failed(let copied):
                return copied ? .ready("Copied · ⌘V") : .failed("Couldn’t type · nothing typed")
            }
        }

        /// For the menu's last-take row. A failed copy still says where the
        /// take went: the transcript is in Copy Last Transcript either way.
        var outcome: TakeOutcome {
            switch self {
            case .typed: return .typed
            case .blocked(let holder, _): return .copiedBlocked(app: holder)
            case .focusMoved: return .copiedFocusMoved
            case .failed: return .copiedFailed
            case .notEditable: return .copiedNotEditable
            }
        }
    }

    /// Whether to type at all, given where focus was when the key went down
    /// and where it is now. Pure, so `selftest` can drive it.
    nonisolated static func shouldType(from start: FocusTarget?, to end: FocusTarget?) -> Bool {
        !FocusTarget.moved(from: start, to: end)
    }

    /// Type the transcript where the take began — or, when that cannot work,
    /// put it on the clipboard, whatever the clipboard setting, because the
    /// alternative is losing it. The clipboard is otherwise left alone unless
    /// the person asked for a copy of each transcript.
    private func deliver(_ text: String, focus: FocusTarget?, keepCopy: Bool) -> Delivery {
        if let holder = SecureInput.holderName() {
            let copied = TranscriptRecall.copy(text, recovery: true)
            logStamped("  secure input is on (\(holder)) — nothing typed; "
                + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
            health.report(
                "take.secureInput", "\(holder) is blocking typing",
                title: "\(holder) is blocking HoldFn’s typing",
                detail: copied
                    ? "Nothing was typed. The transcript is on the clipboard: press ⌘V."
                    : "Nothing was typed. Copy the last transcript from the HoldFn menu.")
            return .blocked(holder: holder, copied: copied)
        }
        health.clear("take.secureInput")
        let now = FocusTarget.current()
        guard Self.shouldType(from: focus, to: now) else {
            let copied = TranscriptRecall.copy(text, recovery: true)
            logStamped("  focus moved since the key went down — not typed; "
                + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
            return .focusMoved(copied: copied)
        }
        // Chromium drops characters typed this fast, and ⌘V cannot fire a
        // shortcut, so there it pastes — without asking Accessibility, whose
        // tree Chromium only builds once a screen reader asks for it.
        if let now, TextInjector.insertion(for: now.pid, keepCopy: keepCopy) == .paste {
            guard TextInjector.paste(text, keepCopy: keepCopy) else {
                let copied = TranscriptRecall.copy(text, recovery: true)
                logStamped("  pasting failed — " + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
                return .failed(copied: copied)
            }
            return .typed
        }
        if FocusTarget.focusedEditability() == .notEditable {
            let copied = TranscriptRecall.copy(text, recovery: true)
            logStamped("  no text field has focus — not typed; "
                + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
            return .notEditable(copied: copied)
        }
        let typed = TextInjector.inject(text) && !SecureInput.isActive
        switch TranscriptRecall.clipboardUse(typed: typed, keepCopy: keepCopy) {
        case .none:
            return .typed
        case .keep:
            TranscriptRecall.copyToClipboard(text)
            return .typed
        case .recover:
            let copied = TranscriptRecall.copy(text, recovery: true)
            logStamped("  typing failed — " + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
            return .failed(copied: copied)
        }
    }

    /// Free keeps the fillers, because removing them is the Pro half; the
    /// vocabulary pass only exists on Pro at all.
    private func polish(_ raw: String, keepFillers: Bool? = nil) -> String {
        var text = keepFillers ?? live.keepFillers ? raw : TextCleaner.removeFillers(raw)
        if options.pro, let vocabulary = vocabulary.corrector { text = vocabulary.correct(text) }
        return text
    }
}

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
    /// re-reads a flag; the settings in `Live` are re-read from the config
    /// file at each take, and Pro from the run (`takesPro`).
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
    private var snippets = SnippetFile()
    private var tones = ToneFile()
    /// The app's tone for this take (`Tones`), found as its key went down.
    private var tone: Tone?
    private let options: Options
    /// Rephrase's part of each take (`Rephrase/`).
    private let rephraser = Rephraser()
    private let translator = Translator()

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

    /// Takes whose key has gone up and whose text has not yet landed or been
    /// copied: transcribing, or waiting their turn.
    private var landing = 0
    /// The newest take's landing. Each take lands after the one before it.
    private var lastLanding: Task<Void, Never>?
    /// The current take has posted a stage, so it owes Try It an ending.
    private var posted = false
    /// Takes up to this one were cut short by the Mac locking or sleeping
    /// (`interrupt`): they land on the clipboard, never as keystrokes.
    private var interruptedThrough = 0
    /// The window the last typed take went into, read again once that typing
    /// had shown in its title, and the newest take begun by then. A take
    /// still waiting from before compares against this title, not the one
    /// its key went down to (`baseline`).
    private var landedIn: (target: FocusTarget, through: Int)?
    /// The newest take that has started listening (`listening(take:)`).
    private var listened = 0
    /// The current take is locked open — by the latch, by Sticky Keys, or
    /// from the menu, where the hotkey monitor may know nothing of it.
    private var handsFree = false
    /// The last take typed, for the space in front of the next where
    /// Accessibility cannot read the caret (`typedBefore`).
    private var lastTyped: Typed?
    /// The current take opened the mic rather than finding it warm.
    private var openedMic = false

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
            clipboard: options.useClipboard, overlay: fileAtLaunch.overlay, recall: options.useRecall)
        live = launchLive
        refreshVocabulary()
        overlay?.micOpen = { [capture] in capture.isRecording }
        // Off means no transcript on disk — including the one an earlier run
        // left, which Copy Last Transcript would otherwise still hand out.
        if !options.useRecall { try? TranscriptRecall.clear() }
        // The last run's `--dump-wav` capture: kept for that run only.
        try? FileManager.default.removeItem(at: Self.dumpURL)
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [rephraser, translator] _ in
            MainActor.assumeIsolated {
                rephraser.quitting()
                translator.quitting()
                LocalTranslator.shared.unload()
            }
        }
    }

    /// Pro for a take: as the run started, or since turned on for it — a key
    /// activated, or a licence found good again, mid-run
    /// (`LicenceStore.turnOnProForThisRun`). Read as each take starts, so it
    /// applies from the next one with no restart. Never off mid-run.
    static func takesPro(launchedWith pro: Bool) -> Bool { pro || Relaunch.runsPro }

    private var pro: Bool { Self.takesPro(launchedWith: options.pro) }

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
        /// Keep the last transcript for `holdfn last` and Copy Last
        /// Transcript (`TranscriptRecall`).
        var recall = true
        /// Respell American spellings the British way (`BritishSpelling`).
        var british = false

        /// The file alone, by the rules `run` applies at launch.
        static func fromFile(pro: Bool) -> Live {
            return Live(
                preview: pro && (Config.bool("preview") ?? true),
                keepFillers: !pro || (Config.bool("keep_fillers") ?? false),
                // The same rule `run` applies at launch, or a phrase read
                // differently here would look like a flag and stay pinned.
                stopPhrase: pro ? Config.stopPhrase() : nil,
                clipboard: Config.bool("clipboard") ?? false,
                overlay: Config.bool("overlay") ?? true,
                recall: Config.bool("transcript_recall") ?? true,
                british: Config.britishSpelling())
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
                clipboard: pick(\.clipboard), overlay: pick(\.overlay), recall: pick(\.recall),
                british: pick(\.british))
        }
    }

    /// The key went down: open the mic, and on Pro start the live preview —
    /// which is also what listens for the spoken stop phrase.
    func begin(monitor: HotkeyMonitor) {
        do {
            pressBegan = ProcessInfo.processInfo.systemUptime
            self.monitor = monitor
            live = Live.resolve(launch: launchLive, fileAtLaunch: fileAtLaunch, fileNow: .fromFile(pro: pro))
            // Hands-free is gated where the latch is set, at launch and on a
            // settings change (`Run.apply`); Pro turned on since then sets it
            // here, before the second key can be tapped. Not under a take
            // locked from the menu: a new latch lets go of a locked take.
            if pro, !options.pro, !monitor.isLocked { monitor.latch = Config.latch(for: monitor.hotkey) }
            // An earlier take's rewrite has lost the pill to this one, and
            // with it Esc, which belongs to whatever is in front again.
            EscapeKey.stop()
            openedMic = try capture.start()
            generation.advance()
            handsFree = false
            focus = FocusTarget.current()
            key = Self.keyName(monitor.active)
            posted = false
            if pro { tones.refresh() }
            tone = pro ? Tones.current(focus, in: tones.tones) : nil
            rephraser.begin(
                pro: pro, hotkey: monitor.active, latch: monitor.latch, tone: tone,
                app: focus.flatMap { NSRunningApplication(processIdentifier: $0.pid) })
            translator.begin(
                pro: pro, tone: tone, hotkey: monitor.active, latch: monitor.latch, taken: rephraser.modifiers)
            FileHandle.standardError.write(Data("● recording\n".utf8))
            showListening(take: generation.current)
            watchLiveness(take: generation.current)
            teachHandsFree(take: generation.current)
            refreshVocabulary()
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
    ///
    /// It can come straight after `begin`, before the pill's delay — Start
    /// Dictation in the menu, Sticky Keys — and then the menu bar has not
    /// said it is listening yet, and listening starts here.
    func enterHandsFree() {
        guard capture.isRecording else { return }
        handsFree = true
        if !posted {
            menuBar.setRecording(true)
            menuBar.setHandsFree()
        }
        posted = true
        present(.handsFree(key: key, stopPhrase: live.stopPhrase))
        if live.stopPhrase != nil { startPreview() }
        listening(take: generation.current)
    }

    /// How long the key is held before the pill — and the menu bar's
    /// listening glyph — appear. A key combination made with the push-to-talk
    /// key is over by then (`abandon`), so it flashes nothing; a take is
    /// still seen to start at once.
    nonisolated static let pillDelay: Double = 0.12

    private func showListening(take: Int) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.pillDelay))
            guard let self, generation.isCurrent(take), capture.isRecording, !posted else { return }
            present(.recording(key: key))
            menuBar.setRecording(true)
            listening(take: take)
        }
    }

    /// The take is listening — after the pill's delay, or locked open at
    /// once — and this runs once for it. A borrowed Bluetooth headset that
    /// has sent nothing yet is still switching to its microphone: until it
    /// does, the pill says "Connecting", and once the switch is over with
    /// still nothing, that there is no signal. Then the start cue, for
    /// VoiceOver on headphones.
    private func listening(take: Int) {
        guard listened != take else { return }
        listened = take
        guard capture.headsetSettling, !capture.takeSignal.signalSeen else {
            StartCue.play()
            return
        }
        overlay?.showConnecting(capture.deviceName)
        Task { [weak self] in
            while let self, generation.isCurrent(take), capture.isRecording, capture.headsetSettling,
                !capture.takeSignal.signalSeen
            {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard let self, generation.isCurrent(take), capture.isRecording else { return }
            overlay?.showConnecting(nil)
            if capture.takeSignal.signalSeen { StartCue.play() } else { checkLiveness(take: take, last: true) }
        }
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
            rephraser.heard(text)
            if live.preview { overlay?.pushLiveText(polish(text)) }
            guard let phrase, phrase.matchesTail(of: text) else { return }
            // Deferred to a later main-actor turn on purpose: finishing a
            // take stops the preview, and this is the preview calling us.
            Task { @MainActor in
                guard self.generation.isCurrent(take), self.capture.isRecording, self.handsFree else { return }
                FileHandle.standardError.write(Data("stop phrase heard — finishing take\n".utf8))
                self.monitor?.endLock()
                self.finish()
            }
        }
    }

    /// A modifier went up or down (`HotkeyMonitor.onFlags`): held during a
    /// take, it asks for that take to be rephrased, or translated.
    func flagsChanged(_ flags: CGEventFlags) {
        guard capture.isRecording else { return }
        rephraser.flagsChanged(flags)
        translator.flagsChanged(flags)
    }

    /// A Rephrase, Command or Translate key began this take
    /// (`HotkeyMonitor.onIntent`).
    func intent(_ intent: HotkeyMonitor.Intent) {
        guard capture.isRecording else { return }
        rephraser.ask(intent)
        translator.ask(intent)
    }

    private func refreshVocabulary() {
        if snippets.refresh() {
            FileHandle.standardError.write(Data("snippets: \(snippets.snippets.count)\n".utf8))
        }
        guard vocabulary.refresh() else { return }
        let count = vocabulary.corrector?.count ?? 0
        FileHandle.standardError.write(Data(
            "vocabulary: \(count) term(s) from \(VocabularyCorrector.resolvedURL.path)\n".utf8))
    }

    /// The pill, when it is switched on; VoiceOver and the take's stage
    /// either way. A last word goes on its own after `lingers`.
    private func present(_ state: RecordingOverlay.State) {
        if let overlay, Self.showsInPill(state, pillOn: live.overlay) {
            if let seconds = state.lingers { overlay.flash(state, for: seconds) } else { overlay.show(state) }
        }
        if let spoken = state.spoken { RecordingOverlay.announce(spoken) }
        if let stage = state.stage { post(stage) }
    }

    /// For the welcome window's Try It step. Every take that reaches
    /// listening ends in exactly one of typed, copied or failed — a take
    /// that ends quietly, with no pill to say so, ends in failed.
    private func post(_ stage: TakeStage) {
        posted = true
        NotificationCenter.default.post(name: .takeStageChanged, object: nil, userInfo: ["stage": stage.rawValue])
    }

    /// A take that ends with nothing to say: the pill goes quietly, and
    /// Try It hears the end of a take it saw begin.
    private func endQuietly() {
        overlay?.hide()
        if posted { post(.failed) }
    }

    /// The pill switched off still shows a last word that lingers — a take
    /// not typed, a notice: they are rare, and without it nothing says the
    /// text is not where it was dictated. Pure, so `selftest` can drive it.
    nonisolated static func showsInPill(_ state: RecordingOverlay.State, pillOn: Bool) -> Bool {
        pillOn || state.lingers != nil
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
                    latch: monitor?.latch, locked: handsFree || monitor?.isLocked ?? true, taught: taughtHandsFree)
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
    /// Not in the seconds after wake, when the HAL is still settling, nor
    /// while a Bluetooth headset is still switching to its microphone. On
    /// the suspending clock, so a lid closed mid-take does not count.
    private func watchLiveness(take: Int) {
        for (delay, last) in [(0.6, false), (1.5, true)] {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay), clock: .suspending)
                self?.checkLiveness(take: take, last: last)
            }
        }
    }

    private func checkLiveness(take: Int, last: Bool) {
        guard generation.isCurrent(take), capture.isRecording, !capture.inWakeGrace, !capture.headsetSettling
        else { return }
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
        // Before `stop`, which gives a borrowed headset's default back.
        let settling = capture.headsetSettling
        let samples = capture.stop()
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        let rms = computeRMS(samples)
        let signal = capture.takeSignal
        FileHandle.standardError.write(Data(
            String(format: "○ captured %.2fs · rms %.3f · peak %.3f\n", seconds, rms, signal.peak).utf8
        ))
        dumpIfRequested(samples)
        let held = ProcessInfo.processInfo.systemUptime - pressBegan
        let outcome = Self.classify(signal: signal, seconds: seconds, held: held, settling: settling)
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
            // The model first: placing the pill asks Accessibility where the
            // caret is, which a slow app can hold up for half a second.
            transcribe(samples, seconds: seconds, realAudio: realAudio, device: device)
            // First run downloads the model, which can take minutes: say so,
            // rather than "Transcribing" for all of them.
            presentTranscribing()
            // Audio arrived, but the input fell over part-way and could not be
            // brought back: transcribe what there is, and say what happened.
            if let problem = capture.takeProblem { takeFailed(.unstable(problem), device: device, inPill: false) }
        }
    }

    private func presentTranscribing() {
        if transcribers.current.isReady {
            present(.transcribing)
        } else {
            present(.waitingForModel)
            followDownload(take: generation.current)
        }
        menuBar.setTranscribing()
    }

    /// While a take waits for its model, the pill says how much of it has
    /// arrived — when that is known. Every half second, until the model is
    /// ready or the take has moved on.
    private func followDownload(take: Int) {
        guard live.overlay, let overlay, let model = ModelRegistry.find(transcribers.modelID) else { return }
        Task { [weak self] in
            while let self, generation.isCurrent(take), landing > 0, !transcribers.current.isReady,
                overlay.state == .waitingForModel
            {
                overlay.showProgress(model.downloadedFraction)
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }

    /// Ends a take nobody meant: a key combination pressed while the hotkey
    /// was held. Stops capture, closes the mic if the take opened it
    /// (`closesMic`), discards the audio, hides the pill, and reports
    /// nothing to Health — it says nothing about the microphone.
    func abandon() {
        preview.stop()
        previewRunning = false
        guard capture.isRecording else { return }
        _ = capture.stop()
        if Self.closesMic(
            afterAbandon: openedMic, alwaysOn: capture.alwaysOn,
            borrowing: capture.isBorrowing, monitoring: capture.isMonitoring)
        {
            capture.shutdown()
        }
        FileHandle.standardError.write(Data("  a key combination with the key held — not a take, discarded\n".utf8))
        overlay?.hide()
        menuBar.setRecording(false)
        if posted { post(.failed) }
    }

    /// A shortcut made with the key — Right-⌘ is a typing modifier too —
    /// opened a cold mic for nothing: closed at once, not kept warm, and its
    /// recording indicator lit, for the idle wait. A mic an earlier take
    /// left warm stays warm, and an always-on one stays on. So does one a
    /// borrowed headset holds — `stop()` started its hold, and closing at
    /// once would switch the default input on every shortcut of a burst —
    /// and one the Mic Check's meter is reading. Pure, so `selftest` can
    /// drive it.
    nonisolated static func closesMic(
        afterAbandon openedByTake: Bool, alwaysOn: Bool, borrowing: Bool = false, monitoring: Bool = false
    ) -> Bool {
        openedByTake && !alwaysOn && !borrowing && !monitoring
    }

    /// Ends a take because the Mac is going to sleep, locking the screen or
    /// switching user. Stops capture now; whatever was said is transcribed
    /// and put on the clipboard with a notice, never typed — the window it
    /// was meant for is not in front of anyone. So are takes already
    /// transcribing or waiting their turn, and one being rewritten, as
    /// spoken and at once: its rewrite is cancelled. A take too short or
    /// too quiet to transcribe ends quietly: the Mac cut it short, so it
    /// says nothing about the microphone. Updates and Uninstall end a take
    /// this way too (`Updater.interruptTake`).
    ///
    /// The shell calls it at every sleep, lock and session switch, and again
    /// on wake: with no take in flight it does nothing, and a second call
    /// does nothing more. The shell resets the hotkey monitor after it.
    /// `cutoff` is when the Mac went away, on the uptime clock: a take begun
    /// after it — once the Mac was back — is not the absence's to end.
    func interrupt(startedBefore cutoff: TimeInterval) {
        guard takeBegan < cutoff else { return }
        interruptedThrough = generation.current
        // A long timeout would otherwise outlast an update's wait for the
        // take, and Uninstall's.
        rephraser.cancel()
        translator.cancel()
        guard capture.isRecording else { return }
        preview.stop()
        previewRunning = false
        let samples = capture.stop()
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        let held = ProcessInfo.processInfo.systemUptime - pressBegan
        logStamped(String(format: "○ interrupted at %.2fs — the Mac is locking or going to sleep", seconds))
        guard case .transcribe(let realAudio) = Self.classify(signal: capture.takeSignal, seconds: seconds, held: held)
        else {
            endQuietly()
            menuBar.setRecording(false)
            return
        }
        transcribe(samples, seconds: seconds, realAudio: realAudio, device: capture.deviceName)
        presentTranscribing()
    }

    /// When the newest take's key went down, on the uptime clock; 0 before
    /// the first.
    var takeBegan: TimeInterval { pressBegan }

    /// From the key going down until the take's text has landed or been
    /// copied — and a paste's clipboard put back. The shell holds a Sparkle
    /// relaunch while this is true.
    var isBusy: Bool {
        capture.isRecording || landing > 0 || TranscriptRecall.ledger.pending != nil
    }

    /// Why a take produced no text, for the person rather than the log.
    enum TakeFailure: Equatable {
        /// The device delivered nothing at all.
        case noBuffers
        /// It delivered buffers of exact 0.0: no device noise floor does that.
        case noSignal
        /// Nothing yet, from a Bluetooth headset still switching to its
        /// microphone (`AudioCapture.headsetSwitch`): no verdict on it.
        case connecting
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

    /// `settling` when the take ended inside a borrowed headset's switch to
    /// its microphone: nothing or zeros then are the switch, not a dead
    /// device — no stand-in for the next take, and no alert. Pure, so
    /// `selftest` can drive it.
    nonisolated static func classify(
        signal: AudioCapture.TakeSignal, seconds: Double, held: Double, settling: Bool = false
    ) -> Outcome {
        let liveness = AudioCapture.liveness(signal)
        let level = MicLevel.of(peak: signal.peak)
        if held < shortestHold, liveness != .ok || level == .silent { return .tap }
        if settling, liveness != .ok { return .failed(.connecting) }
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
            "Microphone access is off for HoldFn: System Settings › Privacy & Security › Microphone."
        switch failure {
        case .noBuffers:
            return ("HoldFn heard nothing",
                (micGranted ? "\(device) is sending no audio. Check that it is connected and switched on." : permission) + next)
        case .noSignal:
            return ("HoldFn heard nothing",
                (micGranted
                    ? "\(device) is sending no signal — a headset that is off, asleep or muted behind its dongle, or a muted input."
                    : permission) + next)
        case .connecting:
            return ("HoldFn heard nothing yet",
                "\(device) was still switching to its microphone. Hold the key a moment longer before you speak.")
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
                "The speech model stopped with an error. Try again; if it keeps happening, choose another model in Settings › Model.")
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
        case .connecting: return "\(device) is still connecting · nothing typed"
        case .silence: return "Only silence from \(device) · nothing typed"
        case .unstable: return "\(device) dropped out"
        case .nothingRecognised: return "No words recognised · nothing typed"
        case .transcriptionFailed: return "Couldn’t transcribe · nothing typed"
        case .captureFailed: return "Couldn’t open \(device) · nothing typed"
        }
    }

    /// The one way a failed take reaches the person: logged, in the pill for
    /// a moment, named in the menu, and alerted through `Health`, whose policy
    /// decides when. `inPill` is false when the pill is busy with the take's
    /// own transcription; `earlier` when a newer take owns it, and then the
    /// pill says so once that take is done.
    private func takeFailed(
        _ failure: TakeFailure, device: String, standIn: AudioDevices.Device? = nil, inPill: Bool = true,
        earlier: Bool = false
    ) {
        // A headset still connecting says nothing about it, so it is no
        // step towards an alert either.
        if failure != .connecting { failureStreak += 1 }
        // Re-read every time: a missing grant delivers zeros, not an error, so
        // the permission is a suspect for every silent take.
        let granted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let message = Self.message(for: failure, device: device, micGranted: granted, standIn: standIn?.name)
        logStamped("  ✗ \(failure) — \(message.title): \(message.body)")
        switch failure {
        case .noBuffers, .noSignal, .silence: menuBar.setMicSilence(device)
        default: break
        }
        let line = Self.pillLine(for: failure, device: device, micGranted: granted)
        if earlier {
            overlay?.showWhenFree { .failed("Earlier take: \(line)") }
        } else if inPill {
            present(.failed(line))
        }
        // Health alerts once per streak and keeps it in the menu until a take
        // works. A stand-in device is news even mid-streak, so it has its own.
        if Self.reportsToHealth(failure, streak: failureStreak) {
            health.report("take.failed", message.title, title: message.title, detail: message.body)
        }
        if failureStreak > 1, let standIn {
            health.report("take.standIn", "Next take uses \(standIn.name)", title: message.title, detail: message.body)
        }
    }

    /// Whether a failed take goes to Health — the menu and a notification —
    /// now. `streak` counts the failed takes in a row, this one included. A
    /// silent or wordless take is most often a "never mind" held
    /// a moment too long, so alone it is only the pill's news; a second in a
    /// row is not chance. A device that delivered nothing, or would not open,
    /// is news at once. Pure, so `selftest` can drive it.
    nonisolated static func reportsToHealth(_ failure: TakeFailure, streak: Int) -> Bool {
        switch failure {
        case .connecting: return false
        case .silence, .nothingRecognised: return streak >= 2
        case .noBuffers, .noSignal, .captureFailed, .unstable, .transcriptionFailed: return true
        }
    }

    /// The error log gets a take's length; its words go only to
    /// `log_transcripts`' own owner-only file, and only when asked for.
    private func logLanded(_ text: String, took: Double) {
        FileHandle.standardError.write(Data(String(format: "→ %.2fs · %d chars\n", took, text.count).utf8))
        if options.logTranscripts { TranscriptLog.append(text, took: took) }
    }

    /// `--dump-wav`'s file: the last take's audio, 0600, deleted at the next
    /// launch.
    nonisolated static let dumpURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/holdfn/last-capture.wav")

    /// `--dump-wav`, for inspecting what the microphone actually delivered.
    private func dumpIfRequested(_ samples: [Float]) {
        guard options.dumpWav, !samples.isEmpty else { return }
        do {
            try PrivateFile.write(WAVWriter.data(samples: samples, sampleRate: 16_000), to: Self.dumpURL)
            FileHandle.standardError.write(Data("  wrote \(Self.dumpURL.path)\n".utf8))
        } catch {
            FileHandle.standardError.write(Data("  wav write failed: \(error)\n".utf8))
        }
    }

    /// Transcribe, then put the text where the take began — in take order,
    /// one take at a time: transcriptions can finish out of order, and two
    /// takes typed at once interleave.
    private func transcribe(_ samples: [Float], seconds: Double, realAudio: Bool, device: String) {
        let take = generation.current
        let reportable = realAudio && seconds >= Self.shortestReportable
        // This take's, not whatever a take begun meanwhile set.
        let focus = self.focus
        let live = self.live
        let rephrase = rephraser.request()
        let translate = translator.take()
        let tone = self.tone
        let transcriber = transcribers.current
        landing += 1
        lastLanding = Self.inTurn(after: lastLanding) { () -> Heard in
            let started = Date()
            do {
                let heard = try await OMLXFallback.transcribe(samples, with: transcriber)
                return Heard(
                    text: .success(heard.value), took: Date().timeIntervalSince(started), usedParakeet: heard.usedParakeet)
            } catch {
                return Heard(text: .failure(error), took: Date().timeIntervalSince(started))
            }
        } land: { [weak self] heard in
            guard let self else { return }
            defer { landing -= 1 }
            // A command take: what was said is an instruction, not text.
            if let rephrase, let command = rephrase.command, case .success(let said) = heard.text {
                await landCommand(
                    said, take: take, focus: focus, live: live, request: rephrase, command: command,
                    usedParakeet: heard.usedParakeet)
                return
            }
            await land(
                heard, take: take, reportable: reportable, seconds: seconds, device: device, focus: focus, live: live,
                rephrase: rephrase, tone: tone, translate: translate)
        }
    }

    /// What the model made of a take, and how long it took.
    struct Heard: Sendable {
        let text: Result<String, Error>
        let took: TimeInterval
        /// oMLX failed and Parakeet stood in (`OMLXFallback`).
        var usedParakeet = false
    }

    /// `work` starts at once, off the main thread — not once the main
    /// thread is next free; `land` gets its result only once `earlier` has
    /// landed. Takes land in the order they were spoken, one at a time,
    /// however long each one's transcription took.
    static func inTurn<T: Sendable>(
        after earlier: Task<Void, Never>?, _ work: @escaping @Sendable () async -> T,
        land: @escaping (T) async -> Void
    ) -> Task<Void, Never> {
        // Above the preview's utility passes, as the main thread's task was.
        let result = Task.detached(priority: .userInitiated) { await work() }
        return Task {
            let value = await result.value
            await earlier?.value
            await land(value)
        }
    }

    private func land(
        _ heard: Heard, take: Int, reportable: Bool, seconds: Double, device: String, focus: FocusTarget?, live: Live,
        rephrase: RephraseRequest?, tone: Tone? = nil, translate: TranslateRequest? = nil
    ) async {
        let raw: String
        switch heard.text {
        case .success(let text):
            raw = text
        case .failure(let error):
            FileHandle.standardError.write(Data("transcription failed: \(error)\n".utf8))
            let current = generation.isCurrent(take)
            if reportable {
                takeFailed(.transcriptionFailed("\(error)"), device: device, earlier: !current)
            } else if current {
                endQuietly()
            }
            if current { menuBar.setRecording(false) }
            return
        }
        let prepared = Self.prepare(raw, stopPhrase: live.stopPhrase, rephrase: rephrase) {
            polish($0, keepFillers: live.keepFillers)
        }
        var text = prepared.text
        logLanded(prepared.spoken, took: heard.took)
        // The model heard nothing in real audio. Checked on the raw output:
        // a take that was only the stop phrase, or only fillers, did produce
        // words.
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let current = generation.isCurrent(take)
            if reportable {
                takeFailed(.nothingRecognised(seconds: seconds), device: device, earlier: !current)
            } else if current {
                endQuietly()
            }
            if current { menuBar.setRecording(false) }
            return
        }
        // As spoken, a trigger and all: what the take asked for is not
        // what was said.
        if live.recall { TranscriptRecall.save(prepared.spoken) }
        failureStreak = 0
        health.clear("take.failed", resolved: "dictation is working again")
        health.clear("take.standIn")
        var delivery = Delivery.typed
        // A paste tip this take owes, once its own pill has had its say.
        defer { showOwedTip() }
        let rewrite = await rephrased(text, style: prepared.style, request: rephrase, take: take)
        // Only the model's text may keep line breaks; a take as spoken is
        // typed as dictation always was.
        let rewritten = rewrite.text != text ? prepared.style : nil
        text = rewrite.text
        // Written in another language, once rephrased: the model translates
        // what would have been typed.
        let translation = await translated(text, request: translate, take: take)
        text = translation.text
        // The model's own spellings, once Rephrase or Translate wrote it.
        text = british(text, unless: prepared.text)
        // The tone's capitals and full stop, with no model, on any take.
        if let tone { text = tone.format(text) }
        if !text.isEmpty {
            if take > interruptedThrough { await keyReleased() }
            // Asked again after the wait: the Mac may have locked during it.
            if take <= interruptedThrough {
                delivery = .interrupted(copied: TranscriptRecall.copy(text, recovery: true))
                tellInterrupted(copied: delivery.copied, recall: live.recall)
            } else {
                delivery = deliver(text, focus: baseline(focus, take: take), keepCopy: live.clipboard, rewrite: rewritten)
            }
            LastTake.outcome = delivery.outcome
        }
        let landed = delivery
        let fallback = translation.fallback ?? rewrite.fallback
        let usedParakeet = heard.usedParakeet && !text.isEmpty
        let aside = Self.aside(fallback, usedParakeet: usedParakeet)
        defer { sayTyped(Self.landedNote(fallback, usedParakeet: usedParakeet), delivery: landed, take: take) }
        // Typed while a newer take waits its turn: what the typing did to the
        // window's title — "— Edited", a terminal naming its job — is no move
        // for that take. Read once the title has had time to show it.
        if delivery == .typed, !text.isEmpty, !generation.isCurrent(take), let focus {
            try? await Task.sleep(for: .seconds(Self.titleSettle))
            if let now = FocusTarget.current(), FocusTarget.sameWindow(focus, now) {
                landedIn = (now, generation.current)
            }
        }
        guard generation.isCurrent(take) else {
            // A newer take has the pill: this one's word comes once it is done.
            sayEarlier(delivery, aside: aside)
            return
        }
        menuBar.setRecording(false)
        if let pill = Self.lastWord(delivery: delivery, aside: aside) {
            present(pill)
        } else {
            // A failure or a copy is read out by its pill; a typed take has
            // none. The mic is closed: no newer take has begun. Before the
            // pill goes, so a word waiting for it is said after this one.
            if !text.isEmpty { RecordingOverlay.announce("Typed") }
            overlay?.hide()
            // Words heard, but none left to type — only the stop phrase, or
            // only fillers: Try It must not say "Typed".
            post(text.isEmpty ? .failed : .typed)
        }
    }

    /// How long a window's title is given to show what typing into it
    /// changed before it becomes the waiting takes' baseline.
    /// ponytail: a fixed wait; a tab switched inside it is taken as the
    /// typing's doing. Shorter, or a title read per keystroke, if seen.
    nonisolated static let titleSettle: Double = 0.25

    /// The take's focus, with the title the last typed take left in the
    /// same window — when that landing came after this take began.
    private func baseline(_ focus: FocusTarget?, take: Int) -> FocusTarget? {
        guard let landedIn, landedIn.through >= take, let focus else { return focus }
        return FocusTarget.rebased(focus, on: landedIn.target)
    }

    private func sayEarlier(_ delivery: Delivery, aside: String?) {
        guard delivery.reason != nil else { return }
        let copiedAt = TranscriptRecall.board.changeCount
        overlay?.showWhenFree {
            Self.earlierLine(delivery, stillOnClipboard: TranscriptRecall.board.changeCount == copiedAt)?.adding(aside)
        }
    }

    /// An earlier take's outcome, said once the newer take that held the pill
    /// is done: what happened, and "⌘V" only while the clipboard still holds
    /// it. nil for a typed take. Pure, so `selftest` can drive it.
    nonisolated static func earlierLine(_ delivery: Delivery, stillOnClipboard: Bool) -> RecordingOverlay.State? {
        guard let reason = delivery.reason else { return nil }
        return delivery.copied && stillOnClipboard
            ? .ready("Earlier take: \(reason) · copied, ⌘V")
            : .failed("Earlier take: \(reason) · nothing typed")
    }

    /// The Mac locked or slept mid-take: the pill is behind the lock screen,
    /// so a notification — which waits there — says where the text went.
    private func tellInterrupted(copied: Bool, recall: Bool) {
        let menu = "Copy Last Transcript in the HoldFn menu has it"
        let body = copied
            ? "It is on the clipboard for two minutes once you are back: press ⌘V where it belongs." + (recall ? " After that, \(menu)." : "")
            : recall ? "\(menu)." : "It could not be kept."
        notifyUser(
            title: "HoldFn didn’t type your last take",
            body: "The Mac locked, went to sleep or HoldFn restarted to update while you were dictating. " + body)
    }

    /// A take does not land while the push-to-talk key is down — for a newer
    /// take, or for a key combination that just ended one (`abandon`):
    /// keystrokes posted then arrive in the middle of the next sentence,
    /// with the key's modifier held. A key down with no take running gives
    /// up after `stuckKey`, so a stuck modifier cannot hold text back.
    private func keyReleased() async {
        var wait = KeyWait(now: ProcessInfo.processInfo.systemUptime)
        while let monitor,
            wait.holdsBack(
                keyDown: CGEventSource.flagsState(.hidSystemState).contains(monitor.active.flag),
                sticky: monitor.sticky, recording: capture.isRecording, now: ProcessInfo.processInfo.systemUptime)
        {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    nonisolated static let stuckKey: Double = 5

    /// One take's wait for the key to come up. The give-up clock runs only
    /// while no take is recording: a newer take held for a minute and then
    /// dropped as a key combination must not leave this one typing into
    /// the middle of it. None at all with Sticky Keys on, which keeps the
    /// key down after a tap — or locked, for good — whichever way the take
    /// ended: HoldFn's keystrokes carry no modifier of their own
    /// (`TextInjector`), and a key Sticky Keys holds is no hand on it.
    /// Pure, so `selftest` can drive it.
    struct KeyWait {
        private var since: Double
        init(now: Double) { since = now }

        mutating func holdsBack(keyDown: Bool, sticky: Bool = false, recording: Bool, now: Double) -> Bool {
            if recording { since = now }
            return keyDown && !sticky && (recording || now - since < TakeSession.stuckKey)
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
        /// HoldFn may not post key events: Accessibility is off for it, and
        /// every keystroke would vanish without an error.
        case noAccess(copied: Bool)
        /// The Mac locked or went to sleep mid-take (`interrupt`).
        case interrupted(copied: Bool)

        /// Why it was not typed, as the pill says it; nil when it was.
        var reason: String? {
            switch self {
            case .typed: return nil
            case .blocked(let holder, _): return "\(holder) is blocking typing"
            case .focusMoved: return "Focus moved"
            case .failed: return "Couldn’t type"
            case .notEditable: return "No text field"
            case .noAccess: return "Accessibility is off for HoldFn"
            case .interrupted: return "Take interrupted"
            }
        }

        var copied: Bool {
            switch self {
            case .typed: return false
            case .blocked(_, let copied), .focusMoved(let copied), .failed(let copied), .notEditable(let copied),
                .noAccess(let copied), .interrupted(let copied):
                return copied
            }
        }

        /// What the pill says, if anything: why, and "⌘V" only when the copy
        /// landed.
        var pill: RecordingOverlay.State? {
            guard let reason else { return nil }
            return copied ? .ready("\(reason) · copied, ⌘V") : .failed("\(reason) · nothing typed")
        }

        /// For the menu's last-take row. A failed copy still says where the
        /// take went: the transcript is in Copy Last Transcript either way.
        var outcome: TakeOutcome {
            switch self {
            case .typed: return .typed
            case .blocked(let holder, _): return .copiedBlocked(app: holder)
            case .focusMoved: return .copiedFocusMoved
            case .failed, .noAccess, .interrupted: return .copiedFailed
            case .notEditable: return .copiedNotEditable
            }
        }
    }

    /// Whether `text` goes in with its line breaks: only a rewrite's — an
    /// email's layout — and never into a terminal or code editor, where a
    /// line break is a command. Dictation is as it always was. Pure, so
    /// `selftest` can drive it.
    nonisolated static func keepsLines(_ text: String, rewritten: Bool, code: Bool) -> Bool {
        rewritten && !code && text.contains(where: \.isNewline)
    }

    /// The tip after a rewrite pasted over a clipboard that could not be put
    /// back (`TextInjector.Insertion.replace`).
    nonisolated static func replacedNote(_ style: RephraseStyle) -> String {
        "\(style.title) · pasted, clipboard replaced"
    }

    /// Whether to type at all, given where focus was when the key went down
    /// and where it is now. Pure, so `selftest` can drive it.
    nonisolated static func shouldType(from start: FocusTarget?, to end: FocusTarget?) -> Bool {
        !FocusTarget.moved(from: start, to: end)
    }

    /// What stops the text being typed, checked in this order.
    enum Obstacle: Equatable {
        case noAccess, secureInput(holder: String), focusMoved, notEditable

        func delivery(copied: Bool) -> Delivery {
            switch self {
            case .noAccess: return .noAccess(copied: copied)
            case .secureInput(let holder): return .blocked(holder: holder, copied: copied)
            case .focusMoved: return .focusMoved(copied: copied)
            case .notEditable: return .notEditable(copied: copied)
            }
        }

        var log: String {
            switch self {
            case .noAccess: return "Accessibility is off for HoldFn, so no key event can be posted"
            case .secureInput(let holder): return "secure input is on (\(holder))"
            case .focusMoved: return "focus moved since the key went down"
            case .notEditable: return "no text field has focus"
            }
        }
    }

    /// Pure, so `selftest` can drive it. `canPost` comes first: without it
    /// nothing is typed or pasted, and Accessibility answers nothing else.
    nonisolated static func obstacle(
        canPost: Bool, secureHolder: String?, moved: Bool, editability: FocusTarget.Editability
    ) -> Obstacle? {
        if !canPost { return .noAccess }
        if let secureHolder { return .secureInput(holder: secureHolder) }
        if moved { return .focusMoved }
        return editability == .notEditable ? .notEditable : nil
    }

    /// Brackets and quotes that open: the take follows them without a space.
    nonisolated static let opening: Set<Character> = ["(", "[", "{", "<", "“", "‘", "«", "‹", "„", "‚", "¿", "¡"]
    /// What a take runs straight on from: a path, a handle, a tag, a word
    /// with a hyphen, and the CJK marks, which take no space after them.
    nonisolated static let joining: Set<Character> = ["/", "-", "@", "_", "#", "~", "。", "、", "，", "！", "？", "：", "；"]

    /// Terminals and code editors, lowercased — bundle ids compare without
    /// case — and every JetBrains IDE by its prefix. There the take goes in
    /// as spoken, with no space put in front: a prompt, a path or an
    /// identifier is not prose. Pure, so `selftest` can drive it.
    nonisolated static let codeApps: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.warp-stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
        "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.todesktop.230313mzl4w4u92",
        "dev.zed.zed", "dev.zed.zed-preview", "com.apple.dt.xcode", "com.google.android.studio",
    ]

    nonisolated static func writesCode(bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return codeApps.contains(id) || id.hasPrefix("com.jetbrains.")
    }

    /// The take, with a space in front where it would otherwise run into the
    /// text before the caret: "…Thursday." and "Let’s" make "…Thursday. Let’s".
    /// `before` is up to two characters before the caret: "" at the start of
    /// the text, nil when Accessibility cannot tell — and then, as before, no
    /// space. Casing is left alone: German nouns are capitalised. Pure, so
    /// `selftest` can drive it.
    nonisolated static func spaced(_ text: String, after before: String?) -> String {
        guard let first = text.first, first.isLetter || first.isNumber,
            let before, let last = before.last, !last.isWhitespace, !opening.contains(last), !joining.contains(last)
        else { return text }
        // A straight quote opens where it starts a word.
        if last == "\"" || last == "'", before.dropLast().last.map({ $0.isWhitespace || opening.contains($0) }) ?? true {
            return text
        }
        return " " + text
    }

    /// Type the transcript where the take began — or, when that cannot work,
    /// put it on the clipboard, whatever the clipboard setting, because the
    /// alternative is losing it. The clipboard is otherwise left alone unless
    /// the person asked for a copy of each transcript.
    /// `rewrite`: the style that rewrote `text`, nil for a take as spoken.
    /// `replacing`: the text replaces a selection (Command Mode), so no
    /// space goes in front of it.
    private func deliver(
        _ text: String, focus: FocusTarget?, keepCopy: Bool, rewrite: RephraseStyle? = nil, replacing: Bool = false
    ) -> Delivery {
        let holder = SecureInput.holderName()
        if holder == nil { health.clear("take.secureInput") }
        let now = FocusTarget.current()
        let code = Self.writesCode(bundleID: now.flatMap { NSRunningApplication(processIdentifier: $0.pid) }?.bundleIdentifier)
        let lines = Self.keepsLines(text, rewritten: rewrite != nil, code: code)
        // Chromium drops characters typed this fast, and ⌘V cannot fire a
        // shortcut, so there it pastes — without asking Accessibility whether
        // a text field has focus: Chromium only builds its tree once a screen
        // reader asks for it. Any other app pasting a rewrite is asked.
        let insertion = now.map { TextInjector.insertion(for: $0.pid, keepCopy: keepCopy, lines: lines) } ?? .type
        let pastes = insertion != .type
        let asks = !pastes || !(now.map { TextInjector.dropsTyping($0.pid) } ?? false)
        let canPost = CGPreflightPostEventAccess()
        let moved = !Self.shouldType(from: focus, to: now)
        let editability = canPost && holder == nil && !moved && asks ? FocusTarget.focusedEditability() : .unknown
        if let obstacle = Self.obstacle(canPost: canPost, secureHolder: holder, moved: moved, editability: editability) {
            let copied = TranscriptRecall.copy(text, recovery: true)
            logStamped("  \(obstacle.log) — nothing typed; "
                + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
            if case .secureInput(let holder) = obstacle {
                health.report(
                    "take.secureInput", "\(holder) is blocking typing",
                    title: "\(holder) is blocking HoldFn’s typing",
                    detail: copied
                        ? "Nothing was typed. The transcript is on the clipboard: press ⌘V."
                        : "Nothing was typed. Copy the last transcript from the HoldFn menu.")
            }
            return obstacle.delivery(copied: copied)
        }
        // Read before this take's own typing, never after it: the session
        // may count a posted key a moment late, HoldFn counts its own at once.
        let inputs = Self.othersInputs()
        let before = code ? nil : FocusTarget.textBeforeCaret() ?? Self.typedBefore(
            lastTyped, now: now, at: ProcessInfo.processInfo.systemUptime, inputs: inputs)
        let typing = code || replacing ? text : Self.spaced(text, after: before)
        if pastes {
            // The space is typed and only the words pasted: no copy of the
            // transcript, kept or put back, ever starts with it.
            if typing != text { TextInjector.inject(" ") }
            guard TextInjector.paste(text, keepCopy: keepCopy, lines: lines, replaces: insertion == .replace) else {
                let copied = TranscriptRecall.copy(text, recovery: true)
                logStamped("  pasting failed — " + (copied ? "the transcript is on the clipboard" : "copying it failed too"))
                return .failed(copied: copied)
            }
            if insertion == .replace, let rewrite {
                logStamped("  pasted with its line breaks; the clipboard could not be put back, and holds it now")
                overlay?.showWhenFree { .tip(Self.replacedNote(rewrite)) }
            }
            remember(typing, in: now, inputs: inputs)
            return .typed
        }
        let typed = TextInjector.inject(typing) && !SecureInput.isActive
        if typed { remember(typing, in: now, inputs: inputs) }
        if typed, let now { offerPasteTip(pid: now.pid) }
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

    // MARK: - The space after a take Accessibility cannot see

    /// A typed take: where it went, its last two characters, and when — on
    /// the uptime clock — with the keys and clicks not HoldFn's counted
    /// just before it was typed (`othersInputs`).
    struct Typed {
        let target: FocusTarget
        let tail: String
        let at: TimeInterval
        let inputs: UInt32
    }

    /// How long a typed take still says what is before the caret.
    nonisolated static let typedRecently: Double = 120

    /// What is before the caret where Accessibility cannot say — Chromium
    /// and Electron build their tree only for a screen reader — as far as
    /// the last typed take tells: its own last characters, when it went
    /// into this window under the same title, under `typedRecently` ago,
    /// with no key pressed or click made since. A sent message, a click
    /// elsewhere or an arrow key is a caret moved; nil then, and no space,
    /// as before. Pure, so `selftest` can drive it.
    nonisolated static func typedBefore(_ last: Typed?, now: FocusTarget?, at: TimeInterval, inputs: UInt32) -> String? {
        guard let last, let now, at - last.at < typedRecently, inputs == last.inputs,
            FocusTarget.sameWindow(last.target, now), !FocusTarget.moved(from: last.target, to: now)
        else { return nil }
        return last.tail
    }

    private func remember(_ typing: String, in target: FocusTarget?, inputs: UInt32) {
        lastTyped = target.map {
            Typed(target: $0, tail: String(typing.suffix(2)), at: ProcessInfo.processInfo.systemUptime, inputs: inputs)
        }
    }

    /// Keys pressed and clicks made so far by anyone but HoldFn: counted
    /// in the session, where Voice Control, Switch Control and the
    /// Accessibility Keyboard post theirs — "press return" said to Voice
    /// Control never touches the hardware — less the key-downs HoldFn
    /// posted typing. The push-to-talk and latch keys are modifiers, and
    /// do not count.
    /// ponytail: a 🌐 set to do something posts a keyDown with each Fn
    /// take, and there no take is spaced this way — as before. A keyDown
    /// tap that skips the hotkey's keycodes if that is ever seen.
    private static func othersInputs() -> UInt32 {
        let session = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown].reduce(0) {
            $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1)
        }
        return othersInputs(session: session, own: TextInjector.posted)
    }

    /// The session's count less HoldFn's own, wrapping as both counters
    /// do: what is left moves only for someone else's key or click. Pure,
    /// so `selftest` can drive it.
    nonisolated static func othersInputs(session: UInt32, own: UInt32) -> UInt32 {
        session &- own
    }

    // MARK: - The paste tip

    nonisolated static let pasteTipShown = "holdfn.tip.pasteShown"
    /// The paste tip `deliver` found owed, shown once the take's own pill
    /// has had its say (`showOwedTip`).
    private var owedTip: String?

    /// Once ever: the first take typed key by key into a Chromium or Electron
    /// app — which can drop characters typed this fast — because pasting was
    /// not open to HoldFn there. Pure, so `selftest` can drive it.
    nonisolated static func showsPasteTip(
        insertion: TextInjector.Insertion, dropsTyping: Bool, typed: Bool, shown: Bool
    ) -> Bool {
        insertion == .type && dropsTyping && typed && !shown
    }

    nonisolated static func pasteTip(app: String) -> String {
        "\(app) may drop typed letters · to paste instead, see Settings › Dictation"
    }

    /// Only reached on the keystroke path, so the insertion was typing.
    private func offerPasteTip(pid: pid_t) {
        guard Self.showsPasteTip(
            insertion: .type, dropsTyping: TextInjector.dropsTyping(pid), typed: true,
            shown: UserDefaults.standard.bool(forKey: Self.pasteTipShown))
        else { return }
        owedTip = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "This app"
    }

    /// After the take's own pill, never before it: with the pill switched
    /// off, a tip shown from `deliver` was hidden at once by the take's end,
    /// and counted as shown. Counted only when it is.
    private func showOwedTip() {
        guard let app = owedTip else { return }
        owedTip = nil
        overlay?.showWhenFree {
            let defaults = UserDefaults.standard
            guard let tip = Self.pasteTipNow(app: app, shown: defaults.bool(forKey: Self.pasteTipShown)) else { return nil }
            defaults.set(true, forKey: Self.pasteTipShown)
            logStamped("  typed into \(app) key by key: showing the paste tip, once")
            return tip
        }
    }

    /// The tip at the moment the pill can show it — which is when it counts
    /// as shown — or nil when it already has been: two takes can each owe it
    /// before either is shown. Pure, so `selftest` can drive it.
    nonisolated static func pasteTipNow(app: String, shown: Bool) -> RecordingOverlay.State? {
        shown ? nil : .tip(pasteTip(app: app))
    }

    /// Free keeps the fillers, because removing them is the Pro half, and
    /// expands no snippets; the vocabulary and British spelling run on both.
    /// Snippets last, so neither respells what a snippet typed.
    private func polish(_ raw: String, keepFillers: Bool? = nil) -> String {
        var text = keepFillers ?? live.keepFillers ? raw : TextCleaner.removeFillers(raw)
        if let vocabulary = vocabulary.corrector { text = vocabulary.correct(text) }
        text = british(text)
        if pro { text = Snippets.expand(text, with: snippets.snippets) }
        return text
    }

    /// British spelling, when it is on, for anything about to be typed —
    /// again after a model wrote it — leaving the Vocabulary's spellings and
    /// the snippets' text as they are. Nothing when `text` is still
    /// `unless`, the take as polish already left it.
    private func british(_ text: String, unless done: String? = nil) -> String {
        guard live.british, text != done else { return text }
        let keeping = (vocabulary.corrector?.spellings ?? []) + (pro ? snippets.snippets.map(\.text) : [])
        return BritishSpelling.forTake(text, keeping: keeping)
    }

    // MARK: - Rephrase

    /// A take that asked to be rephrased, rewritten before it is typed —
    /// never after — while the pill says so; or the take as spoken, and the
    /// note saying why, when no rewrite can be had. The take as spoken is
    /// in the recall either way. Not for a take the Mac locked on.
    private func rephrased(
        _ text: String, style: RephraseStyle?, request: RephraseRequest?, take: Int
    ) async -> (text: String, fallback: RephraseFallback?) {
        guard let style, let request, !text.isEmpty, take > interruptedThrough else { return (text, nil) }
        // Esc only while this take's pill is up to say so: not with the pill
        // off, not once a newer take has it (`begin`), and not offered when
        // another app holds Esc.
        if generation.isCurrent(take) {
            let escape = overlay != nil && live.overlay && EscapeKey.watch { [rephraser] in rephraser.cancel() }
            present(.rephrasing(style.working, escape: escape))
        }
        defer { EscapeKey.stop() }
        return await rephraser.rewrite(text, style: style, request: request)
    }

    /// A take written in another language (`Translator`), while the pill
    /// says so, as `rephrased` is; or as it was, and why. Not for a take
    /// the Mac locked on.
    private func translated(
        _ text: String, request: TranslateRequest?, take: Int
    ) async -> (text: String, fallback: RephraseFallback?) {
        guard let request, !text.isEmpty, take > interruptedThrough else { return (text, nil) }
        if generation.isCurrent(take) {
            let escape = overlay != nil && live.overlay && EscapeKey.watch { [translator] in translator.cancel() }
            present(.rephrasing(Translator.working(request.target), escape: escape))
        }
        defer { EscapeKey.stop() }
        return await translator.translate(text, request: request, vocabulary: vocabulary.corrector?.spellings ?? [])
    }

    /// A typed take's note, once its own pill has had its say, as the paste
    /// tip is: shown with the pill switched off too, and never hidden by the
    /// take's end. A take that was not typed has it in its own pill
    /// (`lastWord`), after the reason.
    private func sayTyped(_ note: String?, delivery: Delivery, take: Int) {
        if !Self.pasteTipMayFollow(delivery, note: note) { owedTip = nil }
        guard delivery == .typed, let note else { return }
        let earlier = !generation.isCurrent(take)
        overlay?.showWhenFree { .tip(Self.typedLine(note, earlier: earlier)) }
    }

    /// A typed take's note as the pill says it: under a newer take, whose it
    /// is comes first, as in `earlierLine`.
    nonisolated static func typedLine(_ note: String, earlier: Bool) -> String {
        (earlier ? "Earlier take: " : "") + note
    }

    /// The paste tip would replace a note or the reason nothing was typed.
    /// It is not counted as shown, so a later take owes it again. Pure, so
    /// `selftest` can drive it.
    nonisolated static func pasteTipMayFollow(_ delivery: Delivery, note: String?) -> Bool {
        delivery == .typed && note == nil
    }

    /// What else to say of a take: why it was not rewritten, and that
    /// Parakeet stood in. Pure, so `selftest` can drive it.
    nonisolated static func aside(_ fallback: RephraseFallback?, usedParakeet: Bool) -> String? {
        guard usedParakeet else { return fallback?.reason }
        return fallback.map { $0.reason + " · used Parakeet" } ?? "oMLX unavailable, used Parakeet"
    }

    /// The same, for a typed take, with where the text went first.
    nonisolated static func landedNote(_ fallback: RephraseFallback?, usedParakeet: Bool) -> String? {
        aside(fallback, usedParakeet: usedParakeet).map { (fallback == nil ? "Typed · " : "Typed as spoken · ") + $0 }
    }

    /// The pill a take ends with: a command's own `note`, or why nothing was
    /// typed, then `aside`. nil for a typed take. Pure, so `selftest` can
    /// drive it.
    nonisolated static func lastWord(
        _ note: RecordingOverlay.State? = nil, delivery: Delivery, aside: String?
    ) -> RecordingOverlay.State? {
        (note ?? delivery.pill)?.adding(aside)
    }
}

// MARK: - Command Mode

extension TakeSession {
    /// A command take, landed: what was said is the instruction — the stop
    /// phrase off, fillers out, the vocabulary and snippets in — run on the
    /// selection read as the modifier was held (`Rephraser.run`). The result
    /// replaces the selection, or is typed at the cursor when there was
    /// none; a result the check holds back, or one for an app whose
    /// selection could not be read, goes to the clipboard instead, so text
    /// HoldFn did not see is never overwritten.
    fileprivate func landCommand(
        _ raw: String, take: Int, focus: FocusTarget?, live: Live, request: RephraseRequest, command: CommandRequest,
        usedParakeet: Bool
    ) async {
        let aside = Self.aside(nil, usedParakeet: usedParakeet)
        let typedNote = Self.landedNote(nil, usedParakeet: usedParakeet)
        var said = raw
        if let phrase = live.stopPhrase.flatMap(StopPhrase.init) { said = phrase.strip(from: said) }
        said = polish(said, keepFillers: live.keepFillers)
        let again = said.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).isEmpty
        if generation.isCurrent(take), !again || rephraser.lastInstruction != nil {
            let escape = overlay != nil && live.overlay && EscapeKey.watch { [rephraser] in rephraser.cancel() }
            present(.rephrasing(Self.commandWorking(again ? rephraser.lastInstruction ?? "" : said, again: again), escape: escape))
        }
        let outcome = await rephraser.run(said, request: request, command: command)
        EscapeKey.stop()
        var delivery = Delivery.typed
        var note: RecordingOverlay.State?
        switch outcome {
        case .nothingSaid:
            if generation.isCurrent(take) {
                present(.failed("Say what to change while you hold the key"))
                menuBar.setRecording(false)
            }
            return
        case .failed(let why):
            note = .failed("Command: \(why) · nothing changed")
        case .fellBack(let fallback):
            note = .failed("Command: \(fallback.reason) · nothing changed")
        case .held(let result, let why):
            let copied = TranscriptRecall.copy(result, recovery: true)
            note = copied ? .ready("Not replaced: \(why) · result copied, ⌘V") : .failed("Not replaced: \(why)")
        case .done(let written, _):
            let result = british(written)
            if command.source == .unreadable {
                let copied = TranscriptRecall.copy(result, recovery: true)
                note = copied
                    ? .ready("Can’t see the selection in \(command.app) · result copied, ⌘V")
                    : .failed("Can’t see the selection in \(command.app)")
                break
            }
            if take > interruptedThrough { await keyReleased() }
            if take <= interruptedThrough {
                delivery = .interrupted(copied: TranscriptRecall.copy(result, recovery: true))
            } else {
                delivery = deliver(
                    result, focus: baseline(focus, take: take), keepCopy: live.clipboard, rewrite: .rephrase,
                    replacing: command.source.text != nil)
            }
            LastTake.outcome = delivery.outcome
        }
        guard generation.isCurrent(take) else {
            if let note {
                overlay?.showWhenFree { note.adding(aside) }
            } else {
                sayEarlier(delivery, aside: aside)
                sayTyped(typedNote, delivery: delivery, take: take)
            }
            return
        }
        menuBar.setRecording(false)
        if let pill = Self.lastWord(note, delivery: delivery, aside: aside) {
            present(pill)
        } else {
            RecordingOverlay.announce(command.source.text != nil ? "Replaced" : "Typed")
            overlay?.hide()
            post(.typed)
            sayTyped(typedNote, delivery: delivery, take: take)
        }
    }

    /// The pill while a command runs: what was asked, cut to fit. Pure.
    nonisolated static func commandWorking(_ said: String, again: Bool) -> String {
        let trimmed = said.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let shown = trimmed.count > 40 ? String(trimmed.prefix(39)) + "…" : trimmed
        return (again ? "Again: " : "") + "“\(shown)”…"
    }
}

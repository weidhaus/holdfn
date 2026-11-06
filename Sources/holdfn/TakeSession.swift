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
    /// re-reads a flag, the config file or the licence.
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
    private let preview: StreamingPreview?
    private let phrase: StopPhrase?
    private let vocabulary: VocabularyCorrector?
    private let options: Options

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
        preview = options.wantPreview ? StreamingPreview() : nil
        phrase = options.wantStopPhrase ? StopPhrase(options.phraseText) : nil
        vocabulary = options.pro ? VocabularyCorrector() : nil
        if let vocabulary {
            FileHandle.standardError.write(Data(
                "vocabulary: \(vocabulary.count) term(s) from \(VocabularyCorrector.resolvedURL.path)\n"
                    .utf8
            ))
        }
    }

    /// The key went down: open the mic, and on Pro start the live preview —
    /// which is also what listens for the spoken stop phrase.
    func begin(monitor: HotkeyMonitor) {
        do {
            pressBegan = ProcessInfo.processInfo.systemUptime
            try capture.start()
            generation.advance()
            FileHandle.standardError.write(Data("● recording\n".utf8))
            overlay?.show(.recording(key: Self.keyName(monitor.hotkey)))
            menuBar.setRecording(true)
            watchLiveness(take: generation.current)
            // Bound out of `self` first: the snapshot closure is `@Sendable`, so
            // it must not close over this (main-actor, non-Sendable) session.
            let capture = self.capture
            preview?.start(
                snapshot: { capture.snapshot() }, transcriber: transcribers.current
            ) { [self] text in
                overlay?.pushLiveText(polish(text))
                guard let phrase, phrase.matchesTail(of: text) else { return }
                // Deferred to a later main-actor turn on purpose: finishing a
                // take stops the preview, and this is the preview calling us.
                Task { @MainActor in
                    guard monitor.isLocked else { return }
                    FileHandle.standardError.write(Data("stop phrase heard — finishing take\n".utf8))
                    monitor.endLock()
                    finish()
                }
            }
        } catch {
            FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
            takeFailed(.captureFailed("\(error)"), device: capture.deviceName)
        }
    }

    /// "fn" → "Fn", "right-option" → "Right Option".
    nonisolated static func keyName(_ hotkey: Hotkey) -> String {
        hotkey.name.split(separator: "-").map(\.capitalized).joined(separator: " ")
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
        overlay?.showWarning("\(device) is sending no signal")
    }

    /// Single exit path for a take, shared by the fn edge and the spoken stop
    /// phrase.
    func finish() {
        preview?.stop()
        guard capture.isRecording else { return }
        let samples = capture.stop()
        overlay?.show(.transcribing)
        menuBar.setTranscribing()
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
            FileHandle.standardError.write(Data(
                "  no audio arrived — the mic needs a moment to spin up, so a quick tap captures nothing. Hold the key while you speak.\n"
                    .utf8))
            overlay?.hide()
            menuBar.setRecording(false)
        case .failed(let failure):
            overlay?.hide()
            menuBar.setRecording(false)
            // A unit that delivered zeros is not worth keeping warm for the
            // next take: reopen it fresh.
            capture.shutdown()
            takeFailed(failure, device: device, standIn: standIn)
        case .transcribe(let realAudio):
            // Audio arrived, but the input fell over part-way and could not be
            // brought back: transcribe what there is, and say what happened.
            if let problem = capture.takeProblem { takeFailed(.unstable(problem), device: device) }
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
        case transcriptionFailed(String)
        case captureFailed(String)
    }

    enum Outcome: Equatable {
        /// Too quick for the mic to have spun up: a tap, not a take.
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

    /// Pure, so `selftest` can drive it.
    nonisolated static func classify(
        signal: AudioCapture.TakeSignal, seconds: Double, held: Double
    ) -> Outcome {
        switch AudioCapture.liveness(signal) {
        case .noBuffers: return held < 1.0 ? .tap : .failed(.noBuffers)
        case .noSignal: return .failed(.noSignal)
        case .ok: break
        }
        let level = MicLevel.of(peak: signal.peak)
        if seconds >= shortestReportable, level == .silent {
            return .failed(.silence(peak: signal.peak))
        }
        return .transcribe(realAudio: level != .silent)
    }

    /// What to tell the person. Always about the device, never "you were
    /// silent": a person who spoke into a dead mic knows they spoke.
    nonisolated static func message(
        for failure: TakeFailure, device: String, micGranted: Bool, standIn: String? = nil
    ) -> (title: String, body: String) {
        let next = standIn.map { " The next take uses \($0)." } ?? ""
        let permission =
            "Microphone access is off for holdfn — System Settings → Privacy & Security → Microphone."
        switch failure {
        case .noBuffers:
            return ("holdfn heard nothing",
                (micGranted ? "\(device) is sending no audio. Check that it is connected and switched on." : permission) + next)
        case .noSignal:
            return ("holdfn heard nothing",
                (micGranted
                    ? "\(device) is sending no signal — a headset that is off, asleep or muted behind its dongle, or a muted input."
                    : permission) + next)
        case .silence(let peak):
            return ("holdfn heard nothing",
                String(format: "%@ picked up only silence (peak %.3f). Is the microphone on and unmuted?", device, peak))
        case .unstable(let why):
            return ("holdfn lost the microphone", "\(why). Try the take again.")
        case .nothingRecognised(let seconds):
            return ("holdfn caught no words",
                String(format: "%.1fs of audio from %@ held nothing recognisable. Speak closer, or check the input level.", seconds, device))
        case .transcriptionFailed(let error):
            return ("Transcription failed", error)
        case .captureFailed(let error):
            return ("holdfn could not open the microphone", "\(device): \(error)")
        }
    }

    /// The one way a failed take reaches the person: logged, named in the menu,
    /// posted once per streak. A stand-in device is news even mid-streak.
    /// Deliberately small — it is where a health hook goes.
    private func takeFailed(_ failure: TakeFailure, device: String, standIn: AudioDevices.Device? = nil) {
        failureStreak += 1
        // Re-read every time: a missing grant delivers zeros, not an error, so
        // the permission is a suspect for every silent take.
        let granted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let message = Self.message(for: failure, device: device, micGranted: granted, standIn: standIn?.name)
        logStamped("  ✗ \(message.title) — \(message.body)")
        switch failure {
        case .noBuffers, .noSignal, .silence: menuBar.setMicSilence(device)
        default: break
        }
        // Health alerts once per streak and keeps it in the menu until a take
        // works; a stand-in device is news even mid-streak.
        health.report("take.failed", message.title, title: message.title, detail: message.body)
        if failureStreak > 1, standIn != nil { alertUser(title: message.title, body: message.body) }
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

    /// Transcribe, then put the text where this run was asked to put it.
    private func transcribe(_ samples: [Float], seconds: Double, realAudio: Bool, device: String) {
        let take = generation.current
        let reportable = realAudio && seconds >= Self.shortestReportable
        Task {
            let started = Date()
            do {
                let raw = try await transcribers.current.transcribe(samples)
                var draft = raw
                if let phrase { draft = phrase.strip(from: draft) }
                let text = polish(draft)
                let elapsed = Date().timeIntervalSince(started)
                FileHandle.standardError.write(Data(
                    options.logTranscripts
                        ? String(format: "→ %.2fs · %@\n", elapsed, text).utf8
                        : String(format: "→ %.2fs · %d chars\n", elapsed, text.count).utf8
                ))
                // The model heard nothing in real audio. Checked on the raw
                // output: a take that was only the stop phrase, or only
                // fillers, did produce words.
                if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await MainActor.run {
                        if reportable { takeFailed(.nothingRecognised(seconds: seconds), device: device) }
                        guard generation.isCurrent(take) else { return }
                        overlay?.hide()
                        menuBar.setRecording(false)
                    }
                    return
                }
                if options.useRecall { TranscriptRecall.save(text) }
                await MainActor.run {
                    failureStreak = 0
                    health.clear("take.failed", resolved: "dictation is working again")
                    // Clipboard first — injection is the step that can silently
                    // drop the text, so the fallback has to be in place before
                    // we attempt it.
                    if options.useClipboard { TranscriptRecall.copyToClipboard(text) }
                    if let holder = SecureInput.holderName() {
                        FileHandle.standardError.write(Data(
                            "  secure input is active (\(holder)) — injection will be dropped. The transcript is on the clipboard.\n"
                                .utf8))
                    }
                    TextInjector.inject(text)
                    guard generation.isCurrent(take) else { return }
                    overlay?.hide()
                    menuBar.setRecording(false)
                }
            } catch {
                FileHandle.standardError.write(Data("transcription failed: \(error)\n".utf8))
                await MainActor.run {
                    if reportable {
                        takeFailed(.transcriptionFailed(error.localizedDescription), device: device)
                    }
                    guard generation.isCurrent(take) else { return }
                    overlay?.hide()
                    menuBar.setRecording(false)
                }
            }
        }
    }

    /// Free keeps the fillers, because removing them is the Pro half; the
    /// vocabulary pass only exists on Pro at all.
    private func polish(_ raw: String) -> String {
        var text = options.keepFillers ? raw : TextCleaner.removeFillers(raw)
        if let vocabulary { text = vocabulary.correct(text) }
        return text
    }
}

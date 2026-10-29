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

    /// When the current press began. The held duration is what separates "too
    /// quick a tap for the mic to spin up" from "the device delivered nothing".
    private var pressBegan = Date()

    /// Consecutive silent takes, reset by the first good one. A device that is
    /// present but delivering nothing — a docked DECT headset, a muted
    /// interface — passes every permission check and lets takes run for as long
    /// as you can hold the key. Tracking it per streak is what lets the person
    /// be told once, loudly, instead of watching nothing appear.
    private var silentStreak = 0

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

    init(
        capture: AudioCapture,
        transcribers: TranscriberHolder,
        menuBar: MenuBarController,
        overlay: RecordingOverlay?,
        options: Options
    ) {
        self.capture = capture
        self.transcribers = transcribers
        self.menuBar = menuBar
        self.overlay = overlay
        self.options = options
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
            pressBegan = Date()
            try capture.start()
            generation.advance()
            FileHandle.standardError.write(Data("● recording\n".utf8))
            overlay?.show(.recording)
            menuBar.setRecording(true)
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
        }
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
        FileHandle.standardError.write(Data(
            String(format: "○ captured %.2fs · rms %.3f\n", seconds, rms).utf8
        ))
        dumpIfRequested(samples)
        guard hasUsableAudio(samples, seconds: seconds) else { return }
        silentStreak = 0
        transcribe(samples)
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

    /// Whether the take produced audio worth transcribing — and when it did
    /// not, why, in the place the reason can actually be seen.
    private func hasUsableAudio(_ samples: [Float], seconds: Double) -> Bool {
        let deviceName = capture.activeDevice?.name ?? "the system default input"
        let held = Date().timeIntervalSince(pressBegan)
        if samples.isEmpty {
            let authorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            let why =
                !authorized
                ? "microphone access is not granted to holdfn. System Settings → Privacy & Security → Microphone."
                : held < 1.0
                    ? "the mic needs ~200ms to spin up, so a quick tap captures nothing. Hold the key while you speak."
                    : String(
                        format: "%@ produced no audio for %.0fs. Check that the microphone is on and not muted.",
                        deviceName, held)
            FileHandle.standardError.write(Data("  no audio arrived — \(why)\n".utf8))
            // A held key with zero frames is the dead-device signature, not
            // user error — surface it beyond stderr.
            if authorized, held >= 1.0 {
                warnSilence(deviceName)
                return false
            }
            overlay?.hide()
            menuBar.setRecording(false)
            return false
        }
        // Frames arrived, but of nothing: transcribing a second-plus of pure
        // silence yields an empty injection and no clue why. Name the device
        // instead, and close the engine so a wedged warm graph is rebuilt on
        // the next take rather than reused for another 30s of zeros.
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        if seconds >= 0.75, case .silent = MicLevel.of(peak: peak) {
            FileHandle.standardError.write(Data(
                String(
                    format: "  ⚠ %@ heard only silence (peak %.3f) — nothing to transcribe\n",
                    deviceName, peak
                ).utf8))
            capture.shutdown()
            warnSilence(deviceName)
            return false
        }
        return true
    }

    /// A take that captured nothing usable, reported once per streak.
    private func warnSilence(_ device: String) {
        silentStreak += 1
        overlay?.hide()
        menuBar.setRecording(false)
        menuBar.setMicSilence(device)
        guard silentStreak == 1 else { return }
        DispatchQueue.global(qos: .utility).async {
            _ = Notifications.postBlocking(
                title: "holdfn heard nothing",
                body: "\(device) delivered silence. Is the microphone on and unmuted?")
        }
    }

    /// Transcribe, then put the text where this run was asked to put it.
    private func transcribe(_ samples: [Float]) {
        let take = generation.current
        Task {
            let started = Date()
            do {
                var draft = try await transcribers.current.transcribe(samples)
                if let phrase { draft = phrase.strip(from: draft) }
                let text = polish(draft)
                let elapsed = Date().timeIntervalSince(started)
                FileHandle.standardError.write(Data(
                    options.logTranscripts
                        ? String(format: "→ %.2fs · %@\n", elapsed, text).utf8
                        : String(format: "→ %.2fs · %d chars\n", elapsed, text.count).utf8
                ))
                if options.useRecall { TranscriptRecall.save(text) }
                await MainActor.run {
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

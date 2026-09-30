import AVFoundation
import IOKit.hid
import AppKit
import ArgumentParser
import Foundation

@main
struct HoldFn: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "holdfn",
        abstract: "Minimal macOS dictation daemon. Hold Fn, speak, release. Fn+Shift locks the mic open; tap Fn to finish.",
        subcommands: [Run.self, Setup.self, Doctor.self, Models.self, Devices.self, Last.self, ConfigCommand.self, Install.self, BundleCommand.self, Transcribe.self, OverlayTest.self, SelfTest.self],
        defaultSubcommand: Run.self
    )

    /// Before any subcommand, because every one of them reads settings, the
    /// licence or the vocabulary out of a directory the rebrand renamed.
    static func main() {
        Rebrand.migrateStateDirectories()
        main(nil)
    }
}

struct Run: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract: "Run the daemon (default)."
    )

    @Flag(name: .long, help: "Skip permission checks at startup.")
    var skipDoctor: Bool = false

    @Flag(name: .long, help: "Print every keyboard event the tap sees (debug).")
    var debugHotkey: Bool = false

    @Flag(name: .long, help: "Write each capture to ~/Library/Caches/holdfn/last-capture.wav for inspection.")
    var dumpWav: Bool = false

    @Flag(name: .long, help: "Disable the on-screen recording overlay.")
    var noOverlay: Bool = false

    @Flag(name: .long, help: "Disable the live transcript preview in the overlay.")
    var noPreview: Bool = false

    @Option(name: .long, help: "Spoken phrase that finishes a hands-free take.")
    var stopPhrase: String?

    @Flag(name: .long, help: "Disable the spoken stop phrase.")
    var noStopPhrase: Bool = false

    @Flag(name: .long, help: "Keep filler words (um, uh) instead of stripping them.")
    var keepFillers: Bool = false

    @Flag(name: .long, help: "Log each transcript to stderr. Off by default — under the LaunchAgent stderr is a file on disk, and transcripts are the most sensitive thing holdfn touches.")
    var logTranscripts: Bool = false

    @Option(name: .long, help: "Model id to use. Defaults to the recommended model.")
    var model: String?

    @Option(name: .long, help: "Push-to-talk key. One of: \(Hotkey.names).")
    var hotkey: String?

    @Option(name: .long, help: "Microphone to record from — name or uid. Defaults to the system input. See `holdfn devices`.")
    var inputDevice: String?

    @Option(name: .long, help: "Seconds to keep the mic open after a take, so the next one starts instantly. 0 closes it immediately.")
    var micIdle: Double?

    @Flag(name: .long, help: "Keep the mic open the whole session — snappiest, but the macOS recording indicator stays lit while holdfn runs.")
    var micAlwaysOn: Bool = false

    @Flag(name: .long, help: "Don't copy transcripts to the clipboard.")
    var noClipboard: Bool = false

    @Flag(name: .long, help: "Don't keep the last transcript on disk for `holdfn last`.")
    var noRecall: Bool = false

    func run() throws {
        // Synchronous entry on purpose — see RunBlocking.swift. assumeIsolated
        // promotes the fact that ArgumentParser called us on the main thread
        // into the type system, so the AppKit setup below is cleanly isolated
        // without ever entering a Task.
        // The trial begins because the app opened — no account, no email, no
        // sign-up. Idempotent, so this is also what puts the keychain record
        // back after a delete-and-reinstall.
        Trial.startIfNeeded()
        try MainActor.assumeIsolated { try runMain() }
    }


    /// Another copy of this same app, already running.
    ///
    /// Launch Services only lists processes started from the bundle, so a
    /// terminal-run binary neither counts nor is counted — which is what makes
    /// this safe to check on every start.
    static func otherRunningInstance() -> pid_t? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .map(\.processIdentifier)
            .first { $0 != getpid() }
    }

    @MainActor
    private func runMain() throws {
        // Resolution order for every setting: flag > config file > default.
        // A recorded key has no name, so the flag names one and the settings
        // file carries the keycode itself.
        let flagKey = hotkey.flatMap { name -> Hotkey? in
            guard let found = Hotkey.named(name) else { return nil }
            return found
        }
        let unknownFlagName = hotkey != nil && flagKey == nil
        let modelID = model ?? Config.string("model")
        let idleSeconds = micIdle ?? Config.double("mic_idle") ?? 30
        let alwaysOn = micAlwaysOn || (Config.bool("mic_always_on") ?? false)
        let wantOverlay = !noOverlay && (Config.bool("overlay") ?? true)
        // Ask Polar whether the stored licence is still good, if it has been
        // a week. Detached and unawaited: the answer lands in the keychain
        // and is read on the next launch or the next time the licence pane
        // opens, so nothing on the way to a working microphone waits on a
        // network that may not be there.
        LicenceStore.refreshInBackground()
        // Pro, resolved once here rather than at each use, so there is one
        // place to read to know what this run is allowed to do. The settings
        // themselves are left alone — a licence arriving later must find the
        // choices the user already made, not defaults. A revocation that
        // arrives mid-run therefore applies from the next launch: taking
        // dictation apart underneath somebody would be worse than a day's
        // grace we already give thirty of.
        let pro = LicenceStore.allowsPro
        let wantPreview = pro && !noPreview && (Config.bool("preview") ?? true)
        // Free keeps the fillers, because removing them is the Pro half.
        // Inverted deliberately: `keepFillers` is the opt-out, so unlicensed
        // has to force it true rather than leave it at its default.
        let keepFillers = !pro || self.keepFillers || (Config.bool("keep_fillers") ?? false)
        let logTranscripts = self.logTranscripts || (Config.bool("log_transcripts") ?? false)
        let useClipboard = !noClipboard && (Config.bool("clipboard") ?? true)
        let useRecall = !noRecall && (Config.bool("transcript_recall") ?? true)
        let phraseText = stopPhrase ?? Config.string("stop_phrase") ?? "over and out"
        let wantStopPhrase = pro && !noStopPhrase && !phraseText.isEmpty

        if unknownFlagName, let name = hotkey {
            FileHandle.standardError.write(Data("unknown hotkey: \(name)\n".utf8))
            FileHandle.standardError.write(Data(
                "choose one of: \(Hotkey.names) — or record any key in HoldFn ▸ Dictation\n".utf8))
            throw ExitCode(1)
        }
        let key = flagKey ?? Config.hotkey() ?? Hotkey.default

        let deviceUID = try Self.resolveDeviceUID(flag: inputDevice)

        // One menu bar, one hotkey tap. Launching a second copy beside the
        // LaunchAgent one puts two icons up and registers two event taps for
        // the same key.
        if let running = Self.otherRunningInstance() {
            FileHandle.standardError.write(Data(
                "holdfn is already running (pid \(running)) — leaving it alone\n".utf8))
            throw ExitCode(0)
        }

        if !skipDoctor {
            let checks = DoctorReport.run(hotkey: key, deviceUID: deviceUID)
            if !DoctorReport.allOK(checks) {
                // Report and carry on. Exiting here is what made a Finder
                // launch look like a failed install: holdfn is LSUIElement, so
                // a fresh Mac with no grants produced no icon, no window and
                // no error — while the menu bar built below can state the
                // reason, deep-link to the right pane and retry once granted.
                // Permissions are handled there; this is only an early notice.
                FileHandle.standardError.write(Data("startup checks reported problems:\n".utf8))
                DoctorReport.print(checks)
                // print() goes to stdout, which is block-buffered into the agent's
                // out.log — the report would sit unflushed and never be seen.
                fflush(stdout)
                FileHandle.standardError.write(Data(
                    "\nstarting anyway — the menu bar shows what is missing\n".utf8))
            }
        }

        let chosenModel = try Self.resolveModel(modelID)

        let transcriber = TranscriberFactory.make(for: chosenModel)
        let transcribers = TranscriberHolder(transcriber, modelID: chosenModel.id)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Needed before anything can post: without a delegate in place a banner
        // is accepted and silently never shown.
        Notifications.prepare()
        // Checks the feed on its own schedule; Sparkle asks permission before
        // the first one, so nothing reaches the network unannounced.
        Updater.shared.start()

        // Sticky hold is a Pro feature, and this is where the gate lands: a
        // nil latch makes `.locked` unreachable in the state machine, rather
        // than being checked at each of the places that could reach it.
        let monitor = HotkeyMonitor(
            hotkey: key, latch: LicenceStore.allowsPro ? Config.latch(for: key) : nil,
            debug: debugHotkey)
        let capture = AudioCapture()
        capture.debug = debugHotkey
        capture.preferredDeviceUID = deviceUID
        capture.idleSeconds = idleSeconds
        capture.alwaysOn = alwaysOn
        do {
            try capture.warmUp()
        } catch {
            // Not fatal: every take reopens the device anyway, and a denied
            // microphone is reported in the menu bar further down. Exiting
            // would take the whole menu bar with it.
            FileHandle.standardError.write(Data("could not open the microphone: \(error)\n".utf8))
        }
        let dumpWav = self.dumpWav
        let overlay: RecordingOverlay? = wantOverlay ? RecordingOverlay() : nil
        if let overlay {
            capture.onLevel = { level in overlay.pushLevel(level) }
        }
        let menuBar = MenuBarController(
            settings: .init(
                hotkey: key, deviceUID: deviceUID, idleSeconds: idleSeconds, alwaysOn: alwaysOn,
                modelID: chosenModel.id))

        // First run downloads ~460 MB. Warm on a background task so the menu
        // bar is already up while it happens — blocking here meant a fresh Mac
        // showed no icon at all for several minutes and looked like a failed
        // install. The transcriber is an actor that warms on demand, so a take
        // started during the download waits for it rather than failing.
        // A found update is announced in two places on purpose: the menu item
        // persists until it is installed, the notification is the one moment
        // the user is likely to notice it.
        Updater.shared.onUpdateFound = { [weak menuBar] version in
            menuBar?.setUpdateAvailable(version)
            notifyUser(
                title: "holdfn \(version) is available",
                body: "Choose “Update to \(version)” from the holdfn menu to install it.")
        }

        let warmingID = chosenModel.id
        menuBar.setModelLoading(chosenModel.displayName)
        Task.detached { [weak menuBar] in
            do {
                try await transcriber.warmUp()
                await MainActor.run { menuBar?.setModel(warmingID) }
            } catch {
                FileHandle.standardError.write(Data(
                    "model \(warmingID) failed to load: \(error.localizedDescription)\n".utf8))
                await MainActor.run { menuBar?.setModel(warmingID, failed: true) }
            }
        }

        // Loading a model can take minutes on first use, so warm the new one on
        // a background task and only swap once it is ready — the current model
        // keeps serving takes until then.
        // Recording a key needs the tap that is already running, and it is
        // this one. The window asks; the monitor answers with whatever is
        // pressed next.
        menuBar.onRecordHotkey = { [weak monitor] done in
            monitor?.onCapture = { key in
                MainActor.assumeIsolated { done(key) }
            }
        }

        menuBar.onModelChange = { [weak menuBar] model in
            Task.detached {
                let replacement = TranscriberFactory.make(for: model)
                do {
                    try await replacement.warmUp()
                    transcribers.swap(to: replacement, modelID: model.id)
                    await MainActor.run { menuBar?.setModel(model.id) }
                } catch {
                    FileHandle.standardError.write(Data(
                        "model \(model.id) failed to load: \(error.localizedDescription)\n".utf8))
                    await MainActor.run {
                        menuBar?.setModel(transcribers.modelID, failed: true)
                    }
                }
            }
        }

        // Menu changes apply live. The hotkey swap is just a property; the mic
        // ones close the current device so the next take reopens the new one.
        menuBar.onApply = { [weak monitor, weak capture] updated in
            monitor?.hotkey = updated.hotkey
            // After the hotkey, because the latch depends on which key it is.
            monitor?.latch = LicenceStore.allowsPro
                ? Config.latch(for: updated.hotkey) : nil
            guard let capture else { return }
            let deviceChanged = capture.preferredDeviceUID != updated.deviceUID
            let wasAlwaysOn = capture.alwaysOn
            capture.preferredDeviceUID = updated.deviceUID
            capture.idleSeconds = updated.idleSeconds
            capture.alwaysOn = updated.alwaysOn

            // Close the mic only when it must be reopened differently, or when
            // always-on was switched off — otherwise there is no pending idle
            // timer and it would stay open forever.
            if deviceChanged || (wasAlwaysOn && !updated.alwaysOn) {
                capture.shutdown()
            }
            if updated.alwaysOn {
                try? capture.warmUp()
            }
        }
        let preview: StreamingPreview? = wantPreview ? StreamingPreview() : nil
        let phrase: StopPhrase? = wantStopPhrase ? StopPhrase(phraseText) : nil
        let vocabulary = pro ? VocabularyCorrector() : nil
        if let vocabulary {
            FileHandle.standardError.write(Data(
                "vocabulary: \(vocabulary.count) term(s) from \(VocabularyCorrector.resolvedURL.path)\n"
                    .utf8
            ))
        }
        let polish: (String) -> String = { raw in
            var text = keepFillers ? raw : TextCleaner.removeFillers(raw)
            if let vocabulary { text = vocabulary.correct(text) }
            return text
        }

        // A device that is present but delivering nothing — a docked DECT
        // headset, a muted interface — passes every permission check and lets
        // takes run for as long as you can hold the key. Track it per streak so
        // the person is told once, loudly, instead of watching nothing appear.
        var pressBegan = Date()
        var silentStreak = 0
        func warnSilence(_ device: String) {
            silentStreak += 1
            MainActor.assumeIsolated {
                overlay?.hide()
                menuBar.setRecording(false)
                menuBar.setMicSilence(device)
            }
            guard silentStreak == 1 else { return }
            DispatchQueue.global(qos: .utility).async {
                _ = Notifications.postBlocking(
                    title: "holdfn heard nothing",
                    body: "\(device) delivered silence. Is the microphone on and unmuted?")
            }
        }

        // Single exit path for a take, shared by the fn edge and the spoken
        // stop phrase. Runs on the main thread.
        func finishTake() {
            preview?.stop()
            guard capture.isRecording else { return }
            let samples = capture.stop()
            MainActor.assumeIsolated {
                overlay?.show(.transcribing)
                menuBar.setTranscribing()
            }
            let seconds = Double(samples.count) / AudioCapture.targetSampleRate
            let rms = computeRMS(samples)
            FileHandle.standardError.write(Data(
                String(format: "○ captured %.2fs · rms %.3f\n", seconds, rms).utf8
            ))
            if dumpWav, !samples.isEmpty {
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
                    return
                }
            }
            guard !samples.isEmpty else {
                MainActor.assumeIsolated {
                    overlay?.hide()
                    menuBar.setRecording(false)
                }
                return
            }
            // Frames arrived, but of nothing: transcribing a second-plus of
            // pure silence yields an empty injection and no clue why. Name the
            // device instead. (MicLevel's floor already tolerates idle hiss.)
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            if seconds >= 0.75, case .silent = MicLevel.of(peak: peak) {
                FileHandle.standardError.write(Data(
                    String(
                        format: "  ⚠ %@ heard only silence (peak %.3f) — nothing to transcribe\n",
                        deviceName, peak
                    ).utf8))
                warnSilence(deviceName)
                return
            }
            silentStreak = 0
            Task {
                let started = Date()
                do {
                    var draft = try await transcribers.current.transcribe(samples)
                    if let phrase { draft = phrase.strip(from: draft) }
                    let text = polish(draft)
                    let elapsed = Date().timeIntervalSince(started)
                    FileHandle.standardError.write(Data(
                        logTranscripts
                            ? String(format: "→ %.2fs · %@\n", elapsed, text).utf8
                            : String(format: "→ %.2fs · %d chars\n", elapsed, text.count).utf8
                    ))
                    if useRecall { TranscriptRecall.save(text) }
                    await MainActor.run {
                        // Clipboard first — injection is the step that can
                        // silently drop the text, so the fallback has to be in
                        // place before we attempt it.
                        if useClipboard { TranscriptRecall.copyToClipboard(text) }
                        if let holder = SecureInput.holderName() {
                            FileHandle.standardError.write(Data(
                                "  secure input is active (\(holder)) — injection will be dropped. The transcript is on the clipboard.\n"
                                    .utf8))
                        }
                        TextInjector.inject(text)
                        overlay?.hide()
                        menuBar.setRecording(false)
                    }
                } catch {
                    FileHandle.standardError.write(Data("transcription failed: \(error)\n".utf8))
                    await MainActor.run {
                        overlay?.hide()
                        menuBar.setRecording(false)
                    }
                }
            }
        }

        // Wrapped so it can be retried: granting Input Monitoring from the menu
        // should actually bring the hotkey up, not just clear a warning label.
        func startHotkey() -> Bool {
            do {
                try monitor.start { event in
                    switch event {
                    case .pressed:
                        do {
                            pressBegan = Date()
                            try capture.start()
                            FileHandle.standardError.write(Data("● recording\n".utf8))
                            MainActor.assumeIsolated {
                                overlay?.show(.recording)
                                menuBar.setRecording(true)
                            }
                            preview?.start(snapshot: { capture.snapshot() }, transcriber: transcribers.current) { text in
                                overlay?.pushLiveText(polish(text))
                                guard let phrase, phrase.matchesTail(of: text) else { return }
                                // The lock state is main-thread-owned; this closure
                                // runs on the preview's detached task, so read and
                                // clear it over there rather than racing it here.
                                Task { @MainActor in
                                    guard monitor.isLocked else { return }
                                    FileHandle.standardError.write(Data("stop phrase heard — finishing take\n".utf8))
                                    monitor.endLock()
                                    finishTake()
                                }
                            }
                        } catch {
                            FileHandle.standardError.write(Data("capture failed: \(error)\n".utf8))
                        }
                    case .released:
                        finishTake()
                    }
                }
                return true
            } catch {
                FileHandle.standardError.write(Data(
                    "failed to register hotkey tap: \(error)\n".utf8))
                return false
            }
        }

        // Stay up rather than exiting. As a LaunchAgent the only evidence of an
        // exit is a log file nobody reads — the icon simply never appears and
        // holdfn looks broken. Keeping the menu bar alive puts the reason
        // where it can be seen, and lets the retry below actually fix it.
        if startHotkey() {
            menuBar.clearBlocked()
        } else {
            FileHandle.standardError.write(Data(
                "run `holdfn setup` to configure permissions.\n".utf8))
            let missing: MenuBarController.Blocked =
                IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
                ? .accessibility : .inputMonitoring
            menuBar.setBlocked(missing)
        }

        Self.requestMicrophoneIfNeeded(menuBar: menuBar)

        menuBar.onRecheck = {
            guard startHotkey() else { return false }
            FileHandle.standardError.write(Data(
                "permission granted — hotkey is live\n".utf8))
            return true
        }

        // Every way out, not just ^C.
        //
        // Opening the mic can point the system default input at holdfn's
        // device, and only `capture.shutdown()` puts it back. ^C was the one
        // exit that ran it: the menu's Quit and the hub's both go through
        // `NSApp.terminate`, and `launchctl kickstart -k` — which is what
        // every restart uses — sends SIGTERM to a process that was not
        // listening for it. So quitting while the mic was open left the
        // machine's microphone selection on holdfn's pick, for good. That is a
        // system-wide setting other apps read; leaking it is not ours to do.
        let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigint.setEventHandler {
            FileHandle.standardError.write(Data("\nshutting down\n".utf8))
            monitor.stop()
            capture.shutdown()
            NSApp.terminate(nil)
        }
        sigint.resume()
        signal(SIGINT, SIG_IGN)

        let sigterm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigterm.setEventHandler {
            FileHandle.standardError.write(Data("\nshutting down\n".utf8))
            monitor.stop()
            capture.shutdown()
            NSApp.terminate(nil)
        }
        sigterm.resume()
        signal(SIGTERM, SIG_IGN)

        // And the path neither signal covers: Quit from the menu or the hub.
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            // Only the capture: the event tap dies with the process, and the
            // monitor is not Sendable. The mic is the one that leaves
            // something behind.
            capture.shutdown()
        }

        let micPolicy =
            alwaysOn
            ? "mic: always on"
            : (idleSeconds > 0
                ? String(format: "mic: opens on demand, closes after %.0fs idle", idleSeconds)
                : "mic: opens only during a take")
        FileHandle.standardError.write(Data(
            "listening on \(key.name) hold · \(deviceUID.flatMap { AudioDevices.find($0)?.name } ?? "default mic") · \(micPolicy) · model: \(chosenModel.id) · ^C to quit\n"
                .utf8))
        app.run()
    }

    /// Which microphone to prefer, or nil for the system input.
    ///
    /// The two cases fail differently on purpose: a name typed just now that
    /// matches nothing is a mistake worth stopping for, while one remembered
    /// from a previous session is kept even when it resolves to nothing — a
    /// Bluetooth headset that is off, or a USB mic unplugged, must not stop
    /// holdfn starting, and the preference is used again when it reappears.
    private static func resolveDeviceUID(flag: String?) throws -> String? {
        guard let typed = flag else {
            guard let remembered = Config.string("input_device") else { return nil }
            return AudioDevices.find(remembered)?.uid ?? remembered
        }
        guard let found = AudioDevices.find(typed) else {
            FileHandle.standardError.write(Data("unknown input device: \(typed)\n".utf8))
            FileHandle.standardError.write(Data("run `holdfn devices` to see options.\n".utf8))
            throw ExitCode(1)
        }
        return found.uid
    }

    /// The model this run transcribes with: the one named, or the recommended
    /// default. A name that matches nothing stops the run — there is no
    /// sensible fallback from "the model you asked for does not exist".
    private static func resolveModel(_ id: String?) throws -> TranscriptionModel {
        guard let id else {
            guard let recommended = ModelRegistry.recommended() else {
                FileHandle.standardError.write(Data("no models registered\n".utf8))
                throw ExitCode(1)
            }
            return recommended
        }
        guard let found = ModelRegistry.find(id) else {
            FileHandle.standardError.write(Data("unknown model: \(id)\n".utf8))
            FileHandle.standardError.write(Data("run `holdfn models list` to see options.\n".utf8))
            throw ExitCode(1)
        }
        return found
    }

    /// The daemon runs with --skip-doctor, so nothing before this ever looked
    /// at the microphone. A denied grant does not fail: the engine starts, the
    /// overlay appears, and every take captures zero buffers — holdfn looks
    /// like it is listening and records silence. Ask as holdfn.app, which is
    /// the identity that needs the grant.
    @MainActor
    private static func requestMicrophoneIfNeeded(menuBar: MenuBarController) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            break
        case .notDetermined:
            // Fire and forget: the prompt is the point, and a take before the
            // answer arrives simply captures nothing, as it does today.
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                if !granted {
                    FileHandle.standardError.write(Data(
                        "microphone refused — every take will capture silence\n".utf8))
                }
            }
        default:
            FileHandle.standardError.write(Data(
                "microphone not granted — every take will capture silence\n".utf8))
            menuBar.setBlocked(.microphone)
        }
    }
}

struct ConfigCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "config",
        abstract: "Show the effective settings and where each one came from."
    )

    func run() throws {
        let file = Config.load()
        print("config: \(Config.path.path)\(file == nil ? "  (not present)" : "")")
        print()

        func row(_ key: String, _ value: String, _ fromFile: Bool) {
            print("  \(key.padding(toLength: 18, withPad: " ", startingAt: 0)) \(value.padding(toLength: 26, withPad: " ", startingAt: 0)) \(fromFile ? "config" : "default")")
        }
        print("  \("setting".padding(toLength: 18, withPad: " ", startingAt: 0)) \("value".padding(toLength: 26, withPad: " ", startingAt: 0)) source")
        row("hotkey", Config.string("hotkey") ?? Hotkey.default.name, Config.string("hotkey") != nil)
        row("model", Config.string("model") ?? "recommended", Config.string("model") != nil)
        let dev = Config.string("input_device")
        row("input_device", dev.flatMap { AudioDevices.find($0)?.name } ?? dev ?? "system default", dev != nil)
        row("mic_idle", "\(Config.double("mic_idle") ?? 30)s", Config.double("mic_idle") != nil)
        row("mic_always_on", "\(Config.bool("mic_always_on") ?? false)", Config.bool("mic_always_on") != nil)
        row("overlay", "\(Config.bool("overlay") ?? true)", Config.bool("overlay") != nil)
        row("preview", "\(Config.bool("preview") ?? true)", Config.bool("preview") != nil)
        row("stop_phrase", Config.string("stop_phrase") ?? "over and out", Config.string("stop_phrase") != nil)
        row("keep_fillers", "\(Config.bool("keep_fillers") ?? false)", Config.bool("keep_fillers") != nil)
        row("log_transcripts", "\(Config.bool("log_transcripts") ?? false)", Config.bool("log_transcripts") != nil)
        row("clipboard", "\(Config.bool("clipboard") ?? true)", Config.bool("clipboard") != nil)
        row("transcript_recall", "\(Config.bool("transcript_recall") ?? true)", Config.bool("transcript_recall") != nil)
        print()
        print("Command-line flags override both. Edit the file, then restart the daemon.")
    }
}

struct Last: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "last",
        abstract: "Print the most recent transcript (recover one that went to the wrong window)."
    )

    @Flag(name: .long, help: "Copy it to the clipboard instead of printing.")
    var copy: Bool = false

    @Flag(name: .long, help: "Delete the stored transcript.")
    var clear: Bool = false

    func run() throws {
        if clear {
            try TranscriptRecall.clear()
            print("cleared")
            return
        }
        guard let text = TranscriptRecall.load() else {
            FileHandle.standardError.write(Data("no transcript stored yet\n".utf8))
            throw ExitCode(1)
        }
        if copy {
            MainActor.assumeIsolated { TranscriptRecall.copyToClipboard(text) }
            FileHandle.standardError.write(Data("copied \(text.count) chars\n".utf8))
        } else {
            print(text)
        }
    }
}

struct Devices: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "devices",
        abstract: "List microphone input devices."
    )

    func run() throws {
        let devices = AudioDevices.inputs()
        guard !devices.isEmpty else {
            print("no input devices found")
            return
        }
        let current = AudioDevices.defaultInput()
        for d in devices {
            print("\(d == current ? "*" : " ") \(d.name)")
            print("    uid: \(d.uid)")
        }
        print()
        print("* = system default. Pass any name or uid to --input-device.")
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Check microphone, accessibility, input monitoring, and hotkey configuration."
    )

    @Option(name: .long, help: "Hotkey to check for. Defaults to the configured one.")
    var hotkey: String?

    @Flag(name: .long, help: "Open the mic for a few seconds and show the level, to prove it hears you.")
    var mic: Bool = false

    @Option(name: .long, help: "Microphone to test — name or uid. Defaults to the configured or system input.")
    var inputDevice: String?

    func run() throws {
        if mic {
            try micCheck()
            return
        }
        // Same resolution order as `run` — otherwise doctor reports on a
        // hotkey you are not using and flags an fn mapping that is irrelevant.
        let name = hotkey ?? Config.string("hotkey") ?? Hotkey.default.name
        // Same resolution as `run`: the level probe should listen to the mic
        // holdfn would actually record from, not whatever the system default is.
        let device =
            inputDevice.map { AudioDevices.find($0)?.uid ?? $0 }
            ?? Config.string("input_device").map { AudioDevices.find($0)?.uid ?? $0 }
        let checks = DoctorReport.run(hotkey: Hotkey.named(name) ?? .default, deviceUID: device)
        DoctorReport.print(checks)
        if !DoctorReport.allOK(checks) {
            throw ExitCode(1)
        }
    }

    /// Answers "is the microphone actually hearing me" without needing a full
    /// dictation take — the question that is otherwise only answerable by
    /// speaking into the void and seeing whether text appears.
    private func micCheck() throws {
        final class Level: @unchecked Sendable {
            private let lock = NSLock()
            private var latest: Float = 0
            private var peak: Float = 0
            func push(_ v: Float) {
                lock.lock(); defer { lock.unlock() }
                latest = v
                peak = max(peak, v)
            }
            func read() -> (Float, Float) {
                lock.lock(); defer { lock.unlock() }
                return (latest, peak)
            }
        }

        let query = inputDevice ?? Config.string("input_device")
        var device: AudioDevices.Device?
        if let query {
            guard let found = AudioDevices.find(query) else {
                FileHandle.standardError.write(Data("unknown input device: \(query)\n".utf8))
                throw ExitCode(1)
            }
            device = found
        }

        // Without this, an undetermined permission makes engine.start() block
        // on a prompt with no explanation printed — the command just hangs.
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            print("✗ microphone access denied")
            print("  → System Settings → Privacy & Security → Microphone")
            throw ExitCode(1)
        case .notDetermined:
            print("macOS is about to ask for microphone access — approve the prompt to continue.")
            guard try runBlocking({ await AVCaptureDevice.requestAccess(for: .audio) }) else {
                print("✗ microphone access refused")
                throw ExitCode(1)
            }
        default:
            break
        }

        let capture = AudioCapture()
        capture.preferredDeviceUID = device?.uid
        capture.idleSeconds = 0
        // The format actually opened is the whole answer when a device is
        // enumerable but silent, so a diagnostic that hides it is no use.
        capture.debug = true
        let level = Level()
        capture.onLevel = { level.push($0) }

        // Whose microphone this actually is.
        //
        // macOS attributes capture to the process that asked, so a binary run
        // from a terminal records under the terminal's grant — and an ungranted
        // capture returns zeroed buffers rather than an error. The verdict
        // below then reads "silence — is the input muted?", which is a
        // confident wrong answer about hardware that is working perfectly.
        // The same trap `holdfn setup` exists to explain, and the one this
        // command walked into.
        let onBehalfOf = Responsible.appName()
        if let onBehalfOf, onBehalfOf != "holdfn" {
            print("note: recording as \(onBehalfOf), not as holdfn.app — macOS grants the")
            print("      microphone to whoever asked. A silent result here can mean")
            print("      \(onBehalfOf) lacks the grant, not that the device is muted.\n")
        }
        print("listening on \(device?.name ?? "the system default") for 4s — say something\n")
        try capture.start()
        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.1)
            let (latest, peak) = level.read()
            let bars = Int((min(latest, 0.5) / 0.5) * 40)
            let meter = String(repeating: "█", count: bars)
                + String(repeating: "·", count: 40 - bars)
            FileHandle.standardError.write(
                Data("\r  \(meter)  peak \(String(format: "%.3f", peak))".utf8))
        }
        let samples = capture.stop()
        capture.shutdown()
        FileHandle.standardError.write(Data("\n\n".utf8))

        let (_, peak) = level.read()
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        print(String(format: "captured %.2fs, peak level %.3f", seconds, peak))
        if samples.isEmpty {
            print("✗ no audio at all — the device produced no buffers")
            print("  → check Privacy & Security → Microphone, and `holdfn devices`")
            throw ExitCode(1)
        }
        switch MicLevel.of(peak: peak) {
        case .silent:
            print("✗ silence — buffers arrived but carried no signal")
            if let onBehalfOf, onBehalfOf != "holdfn" {
                print("  → most likely \(onBehalfOf) has no microphone grant: System Settings →")
                print("    Privacy & Security → Microphone. This says nothing about holdfn.app,")
                print("    which holds its own and is what the background agent records with.")
            }
            print("  → is the input muted, or is this the wrong device? `holdfn devices`")
            throw ExitCode(1)
        case .tooQuiet:
            print("! very quiet — if you were speaking normally, this is too low to transcribe")
            print("  → System Settings → Sound → Input: raise the input volume for this device")
            print("  → or try a closer microphone: `holdfn devices`")
            throw ExitCode(1)
        case .fine:
            print("✓ the microphone is working")
        }
    }
}

struct Models: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Manage transcription models.",
        subcommands: [List.self, Download.self]
    )

    struct List: ParsableCommand {
        func run() throws {
            for m in ModelRegistry.shared {
                let star = m.recommended ? "★" : " "
                let id = m.id.padding(toLength: 26, withPad: " ", startingAt: 0)
                let langs = "[\(m.languages.joined(separator: ","))]"
                    .padding(toLength: 9, withPad: " ", startingAt: 0)
                let size = String(format: "%5d MB", m.sizeMB)
                print("\(star) \(id) \(size)  \(langs)  \(m.displayName)")
            }
        }
    }

    struct Download: ParsableCommand {
        @Argument(help: "Model id to download.") var id: String

        func run() throws {
            guard let m = ModelRegistry.find(id) else {
                print("unknown model: \(id)")
                throw ExitCode(1)
            }
            let t = TranscriberFactory.make(for: m)
            try runBlocking { try await t.warmUp() }
        }
    }
}
